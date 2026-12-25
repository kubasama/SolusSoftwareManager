/*
 * Plan resolution and execution through the real helper script.
 *   test-plan <fixture-root> <helper-path> <fake-pisi-dir>
 * Execution runs twice, with --pretend and against the fake eopkg in tests/fake-pisi.
 */
using SolSM;

int failures = 0;

[CCode (cname = "flock", cheader_filename = "sys/file.h")]
extern int hold (int fd, int op);

void check (bool ok, string what) {
    print ("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) failures++;
}

class RecordingSink : Object, ProgressSink {
    public GenericArray<string> logs = new GenericArray<string> ();
    public GenericArray<Phase?> phases = new GenericArray<Phase?> ();
    public double max_fraction = -1;
    public double last_fraction = -1;
    public bool fraction_went_backwards_within_phase = false;
    public void set_phase (Phase p) { phases.add (p); last_fraction = -1; }
    public void set_progress (double f) {
        if (f >= 0 && last_fraction >= 0 && f + 1e-9 < last_fraction) fraction_went_backwards_within_phase = true;
        last_fraction = f;
        max_fraction = double.max (max_fraction, f);
    }
    public void set_current_item (string? s) {}
    public void log_line (string l) { logs.add (l); }
    public bool has_log (string needle) {
        foreach (var l in logs) if (needle in l) return true;
        return false;
    }
}

string names (GenericArray<Package> ps) {
    string[] n = {};
    foreach (var p in ps) n += p.name;
    // sort for stable comparison
    for (int i = 0; i < n.length; i++)
        for (int j = i + 1; j < n.length; j++)
            if (strcmp (n[j], n[i]) < 0) { var t = n[i]; n[i] = n[j]; n[j] = t; }
    return string.joinv (",", n);
}

PackageAction act (ActionKind k, string n) {
    return new PackageAction (k, new PackageRef ("eopkg", n));
}

async void run_tests (string root, string helper, string fake) {
    var be = new Eopkg.EopkgBackend (root);
    be.add_origin_provider (new ThirdParty.Recipes (Path.build_filename (root, "3rd-party")));
    be.set_catalog_enabled ("3rd-party", true);   // Third Party on: its updates count
    try { yield be.load (); } catch (Error e) { check (false, "load: " + e.message); return; }

    print ("plan\n");
    try {
        var p = yield be.plan ({ act (ActionKind.UPGRADE, "firefox") });
        check (names (p.to_upgrade) == "filler-pkg-2,firefox",
               "upgrade firefox pulls filler-pkg-2 (releaseFrom=2): " + names (p.to_upgrade));
        check (names (p.to_remove) == "oldlib", "and the removal of the retired package: " + names (p.to_remove));
        check (p.unneeded.length == 0, "no leftovers offered with an update, whose new packages may need them: " + names (p.unneeded));
        check (names (p.to_install) == "base-extra,oldlib-ng", "its new name and the missing base package: " + names (p.to_install));
        check (p.download_size == 96639202 + 1000 + 500, ("download size %" + uint64.FORMAT).printf (p.download_size));
        check (!p.needs_reboot, "no reboot");

        p = yield be.plan ({ act (ActionKind.INSTALL, "newapp") });
        check (names (p.to_install) == "base-extra,newapp,newlib", "install newapp adds newlib: " + names (p.to_install));
        check (p.to_remove.length == 0, "installing removes nothing");
        check (p.disk_delta > 0, "disk grows");

        p = yield be.plan ({ act (ActionKind.REMOVE, "libchain") });
        check (names (p.to_remove) == "appchain,libchain", "remove libchain takes appchain: " + names (p.to_remove));
        check (p.disk_delta < 0, "disk shrinks");

        p = yield be.plan ({ act (ActionKind.UPGRADE, "linux-current") });
        check (p.needs_reboot, "kernel upgrade needs reboot");

        p = yield be.plan ({ act (ActionKind.UPGRADE, "nvidia-glx-driver") });
        check (p.needs_reboot, "systemRestart in the index needs reboot");

        // Third Party: always an ordinary update; python-eopkg comes along when eopkg.py is missing.
        be.build_tool = "/nonexistent/eopkg.py";
        var ups = yield be.list_updates ();
        Package? chrome = null;
        foreach (var u in ups) if (u.name == "google-chrome-stable") chrome = u;
        check (chrome != null && chrome.update_group == "3rd-party" && chrome.size_unknown, "3rd-party update in its group");
        p = yield be.plan ({ act (ActionKind.UPGRADE, "google-chrome-stable") });
        check (names (p.to_upgrade) == "google-chrome-stable" && p.download_size_unknown,
               "3rd-party update is planned: " + names (p.to_upgrade));
        check (names (p.to_install) == "base-extra,python-eopkg", "python-eopkg installed to build it, with what eopkg adds: " + names (p.to_install));
        var tool = Path.build_filename (Environment.get_tmp_dir (), "sol-sm-eopkg-py-%d".printf (Posix.getpid ()));
        FileUtils.set_contents (tool, "");
        be.build_tool = tool;
        p = yield be.plan ({ act (ActionKind.UPGRADE, "google-chrome-stable") });
        check (p.to_install.length == 0, "with eopkg.py nothing extra");
        FileUtils.remove (tool);
        be.build_tool = "/nonexistent/eopkg.py";

        // Removing leaves dependencies nothing else needs: offered, not removed.
        p = yield be.plan ({ act (ActionKind.REMOVE, "game") });
        check (names (p.to_remove) == "game" && names (p.unneeded) == "game-data", "game-data unneeded: " + names (p.unneeded));
        check (p.unneeded[0].is_auto_installed, "was pulled in as a dependency (ticked)");
        p = yield be.plan ({ act (ActionKind.REMOVE, "game"), act (ActionKind.REMOVE, "game-data") });
        check (p.unneeded.length == 0 && names (p.to_remove) == "game,game-data", "both chosen: nothing left to offer");
        p = yield be.plan ({ act (ActionKind.REMOVE, "appchain") });
        check (names (p.unneeded) == "libchain" && !p.unneeded[0].is_auto_installed,
               "user-installed dependency offered too, unticked");
        p = yield be.plan ({ act (ActionKind.REMOVE, "firefox") });
        check (p.unneeded.length == 0, "shared dependencies are never offered: " + names (p.unneeded));

        // Third Party in Browse: only with the catalog switched on. Off: its updates go too.
        be.set_catalog_enabled ("3rd-party", false);
        var off_ups = yield be.list_updates ();
        bool chrome_listed = false;
        foreach (var u in off_ups) if (u.name == "google-chrome-stable") chrome_listed = true;
        check (!chrome_listed, "catalog off: no Third Party updates");
        check (be.update_groups ().length == 1, "catalog off: no Third Party group");
        var hits = yield be.search ("slack");
        check (hits.length == 0, "catalog off: recipes not in search");
        check (be.optional_catalogs ().length == 1 && be.optional_catalogs ()[0].id == "3rd-party", "one catalog");
        be.set_catalog_enabled ("3rd-party", true);
        hits = yield be.search ("slack");
        check (hits.length == 1 && hits[0].state == PackageState.AVAILABLE && hits[0].origin == "3rd-party"
               && hits[0].available_version == "4.47.69", "catalog on: installable recipe found");
        hits = yield be.search ("chrome");
        check (hits.length == 1 && hits[0].state == PackageState.UPDATABLE, "installed recipes not listed twice");
        var det = yield be.get_details (new PackageRef ("eopkg", "slack-desktop"));
        check (det.description == "slack-desktop description." && det.homepage == "https://example.com/slack-desktop",
               "recipe details");
        p = yield be.plan ({ act (ActionKind.INSTALL, "slack-desktop") });
        check (names (p.to_install) == "base-extra,newlib,python-eopkg,slack-desktop", "install builds it, with what building needs: " + names (p.to_install));
        be.set_catalog_enabled ("3rd-party", true);
        be.build_tool = null;

        // eopkg's blacklist: names, or components if no package to update has that name.
        var listed = Path.build_filename (root, "etc", "eopkg", "blacklist");
        DirUtils.create_with_parents (Path.get_dirname (listed), 0755);
        int all = (yield be.list_updates ()).length;
        foreach (var t in new string[] { "# firefox\n\n", "firefox\n", "fire*\n", "network.web\n", "nothing\n" }) {
            FileUtils.set_contents (listed, t);
            yield be.load ();
            var left = yield be.list_updates ();
            bool there = false;
            foreach (var u in left) there |= u.name == "firefox";
            bool off = t.has_prefix ("fire") || t.has_prefix ("network");
            check (there == !off && (off ? left.length < all : left.length == all),
                   "blacklist \"%s\": %u of %d updates".printf (t.strip (), left.length, all));
        }
        FileUtils.remove (listed);
        yield be.load ();

        try {
            yield be.add_source ("Solus", "https://example.org/eopkg-index.xml", new RecordingSink ());
            check (false, "a repository name that is taken");
        } catch (BackendError.FAILED e) { check ("Solus" in e.message, "a repository name that is taken"); }

        p = yield be.plan ({ act (ActionKind.UPGRADE, "my-budgie-tool") });
        check (p.is_empty () && p.warnings.length == 1, "local build: no upgrade, warns");

        try {
            yield be.plan ({ act (ActionKind.INSTALL, "does-not-exist") });
            check (false, "unknown package rejected");
        } catch (BackendError.NOT_FOUND e) {
            check (true, "unknown package rejected");
        }
    } catch (Error e) {
        check (false, "plan threw: " + e.message);
    }

    print ("package file\n");
    var dir = Path.build_filename (Environment.get_tmp_dir (), "sol-sm-eopkg-file-%d".printf (Posix.getpid ()));
    var file = Path.build_filename (dir, "hello-3.0-7-1-x86_64.eopkg");
    try {
        DirUtils.create_with_parents (dir, 0755);
        var meta = """<PISI><Package><Name>hello</Name><Summary xml:lang="en">Hello from a file</Summary>
            <RuntimeDependencies><Dependency>newlib</Dependency><Dependency>no-such-lib</Dependency></RuntimeDependencies>
            <History><Update release="7"><Date>2026-12-01</Date><Version>3.0</Version></Update></History>
            </Package></PISI>""";
        Process.spawn_sync (null, { "python3", "-I", "-c",
            "import sys, zipfile; zipfile.ZipFile(sys.argv[1], 'w').writestr('metadata.xml', sys.argv[2])", file, meta },
            null, SpawnFlags.SEARCH_PATH, null);
        var f = File.new_for_path (file);
        check (be.can_open (f, "application/octet-stream"), "opens .eopkg by name");
        check (!be.can_open (File.new_for_path ("/tmp/x.flatpak"), "application/vnd.flatpak"), "not other files");
        var pkg = yield be.open_file (f);
        check (pkg.name == "hello" && pkg.available_version == "3.0" && pkg.state == PackageState.AVAILABLE,
               "metadata read: %s %s".printf (pkg.name, pkg.available_version ?? ""));
        check (pkg.pkg_ref.id == "file:" + file && pkg.origin == Path.get_basename (file), "file ref and origin");
        var det = yield be.get_details (pkg.pkg_ref);
        check (det.package.summary == "Hello from a file", "details from the file");
        var p = yield be.plan ({ new PackageAction (ActionKind.INSTALL, pkg.pkg_ref) });
        check (names (p.to_install) == "base-extra,hello,newlib", "file, missing dependency, and what eopkg adds then: " + names (p.to_install));
        bool from_file = false, unavailable = false;
        foreach (var w in p.warnings) {
            from_file |= w.kind == WarningKind.FROM_FILE;
            unavailable |= w.kind == WarningKind.DEPENDENCY_UNAVAILABLE && w.arg (1) == "no-such-lib";
        }
        check (from_file && unavailable, "warns: from a file, dependency no repo has");
        // A file of a package that is installed.
        var ff = yield be.get_details (new PackageRef ("eopkg", "firefox"));
        var v = ff.package.installed_version;
        int rel = ff.package.installed_release;
        foreach (int step in new int[] { 1, 0, -1 }) {
            var other = Path.build_filename (dir, "firefox-%s-%d-1-x86_64.eopkg".printf (v, rel + step));
            var m = """<PISI><Package><Name>firefox</Name><Summary xml:lang="en">s</Summary><InstalledSize>5</InstalledSize>
                <History><Update release="%d"><Date>2026-12-01</Date><Version>%s</Version></Update></History>
                </Package></PISI>""".printf (rel + step, v);
            Process.spawn_sync (null, { "python3", "-I", "-c",
                "import sys, zipfile; z = zipfile.ZipFile(sys.argv[1], 'w'); z.writestr('metadata.xml', sys.argv[2]); z.writestr('files.xml', '<Files>another build</Files>')",
                other, m }, null, SpawnFlags.SEARCH_PATH, null);
            var fp = yield be.open_file (File.new_for_path (other));
            check (fp.state == PackageState.AVAILABLE && fp.installed_version == v && fp.installed_release == rel
                   && fp.available_release == rel + step, "file of an installed package, release %+d".printf (step));
            var fplan = yield be.plan ({ new PackageAction (ActionKind.INSTALL, fp.pkg_ref) });
            check (names (fplan.to_upgrade) == "firefox" && fplan.to_install.length == 0 && fplan.disk_delta < 0,
                   "shown as a change of it, with its size: %s %s".printf (names (fplan.to_upgrade), fplan.disk_delta.to_string ()));
            FileUtils.remove (other);
        }
        try {
            yield be.open_file (File.new_for_path ("/etc/hostname.eopkg"));
            check (false, "not a package rejected");
        } catch (Error e) { check (true, "not a package rejected"); }
    } catch (Error e) {
        check (false, "package file: " + e.message);
    }
    FileUtils.remove (file);
    DirUtils.remove (dir);

    Plan combined;
    try {
        combined = yield be.plan ({
            act (ActionKind.UPGRADE, "firefox"),
            act (ActionKind.UPGRADE, "google-chrome-stable"),
            act (ActionKind.REMOVE, "libchain")
        });
    } catch (Error e) { check (false, "combined plan: " + e.message); return; }

    print ("execute --pretend\n");
    Environment.set_variable ("SOL_SM_HELPER", helper, true);
    Environment.set_variable ("SOL_SM_PRETEND", "1", true);
    var sink = new RecordingSink ();
    try {
        yield be.execute (combined, sink);
        check (sink.has_log ("[pretend] pisi.api.upgrade(['firefox'])"),
               "upgrade only what was asked (eopkg pulls deps itself)");
        check (sink.has_log ("[pretend] pisi.api.remove(['libchain'])"), "remove");
        check (sink.has_log ("eopkg.py bi --ignore-safety") && sink.has_log ("google-chrome-stable/pspec.xml"),
               "3rd-party update built");
        check (!sink.has_log ("filler-pkg-2'"), "deps not passed explicitly");
    } catch (Error e) {
        check (false, "pretend execute: " + e.message);
        foreach (var l in sink.logs) print ("      %s\n", l);
    }

    var tool = Path.build_filename (Environment.get_tmp_dir (), "sol-sm-eopkg-py-%d".printf (Posix.getpid ()));
    try {
        FileUtils.set_contents (tool, "");
        be.build_tool = tool;
        yield be.load ();
        var p = yield be.plan ({ act (ActionKind.UPGRADE, "google-chrome-stable") });
        sink = new RecordingSink ();
        yield be.execute (p, sink);
        check (sink.has_log ("eopkg.py bi --ignore-safety https://raw.githubusercontent.com/getsolus/3rd-party/master/network/web/browser/google-chrome-stable/pspec.xml"),
               "buildable 3rd-party update goes to the helper with its recipe URL");
    } catch (Error e) {
        check (false, "3rd-party pretend: " + e.message);
        foreach (var l in sink.logs) print ("      %s\n", l);
    }
    FileUtils.remove (tool);
    be.build_tool = null;
    try { yield be.load (); } catch (Error e) {}
    Environment.unset_variable ("SOL_SM_PRETEND");

    print ("execute against fake eopkg\n");
    var log = Path.build_filename (Environment.get_tmp_dir (), "sol-sm-fake-pisi-%d.log".printf (Posix.getpid ()));
    FileUtils.remove (log);
    Environment.set_variable ("SOL_SM_HELPER_DIRECT", "1", true);
    Environment.set_variable ("SOL_SM_HELPER_TEST", "1", true);
    Environment.set_variable ("SOL_SM_UNFINISHED", root + "/unfinished", true);
    Environment.set_variable ("PYTHONPATH", fake, true);
    Environment.set_variable ("FAKE_PISI_LOG", log, true);
    sink = new RecordingSink ();
    try {
        var p = yield be.plan ({ act (ActionKind.UPGRADE, "firefox"), act (ActionKind.REMOVE, "libchain") });
        yield be.execute (p, sink);
        string calls;
        FileUtils.get_contents (log, out calls);
        check ("[\"remove\", [[\"libchain\"]]]" in calls && "[\"upgrade\", [[\"firefox\"]]]" in calls,
               "helper called pisi.api.remove + upgrade");
        bool saw_dl = false, saw_inst = false, saw_rm = false;
        foreach (var ph in sink.phases) {
            if (ph == Phase.DOWNLOADING) saw_dl = true;
            if (ph == Phase.INSTALLING) saw_inst = true;
            if (ph == Phase.REMOVING) saw_rm = true;
        }
        check (saw_dl && saw_inst && saw_rm, "phases: removing, downloading, installing");
        check (sink.max_fraction >= 1.0, "progress reaches 100%");
        check (!sink.fraction_went_backwards_within_phase, "progress never goes backwards within a phase");
        check (sink.has_log ("Updating databases..."), "eopkg messages arrive as log lines");
        check (sink.has_log ("stray print from eopkg internals"), "stderr noise kept as log, stream intact");
    } catch (Error e) {
        check (false, "fake execute: " + e.message);
        foreach (var l in sink.logs) print ("      %s\n", l);
    }

    if (fake.has_suffix ("fake-pisi")) {
        print ("verify\n");
        Environment.set_variable ("FAKE_PISI_BROKEN", "glibc,mesalib", true);
        MaintenanceTask? vt = null;
        foreach (var t in be.get_maintenance_tasks ()) if (t.id == "eopkg.verify") vt = t;
        try {
            sink = new RecordingSink ();
            yield vt.run (sink);
            check (vt.outcome () == "2 of 5 packages had missing or damaged files. Reinstalled: glibc. " +
                   "Couldn't reinstall: mesalib.", "verify outcome: " + (vt.outcome () ?? "null"));
            bool checking = false;
            foreach (var ph in sink.phases) checking |= ph == Phase.CHECKING;
            check (checking, "checking phase");
            var est = yield vt.estimate ();
            check (est.summary == vt.outcome (), "last result shown on the page");
        } catch (Error e) {
            check (false, "verify: " + e.message);
        }
        Environment.unset_variable ("FAKE_PISI_BROKEN");
    }

    print ("more than planned\n");
    try {
        var p = yield be.plan ({ act (ActionKind.UPGRADE, "firefox") });
        Environment.set_variable ("FAKE_PISI_CONFLICTS", "mesalib", true);
        Environment.set_variable ("FAKE_PISI_NEEDS", "surprise", true);
        FileUtils.remove (log);
        try {
            yield be.execute (p, new RecordingSink ());
            check (false, "eopkg wants more -> PLAN_CHANGED");
        } catch (BackendError.PLAN_CHANGED e) {
            check (!FileUtils.test (log, FileTest.EXISTS), "eopkg wants more -> PLAN_CHANGED, nothing ran");
        }
        check ("mesalib" in names (p.to_remove) && "surprise" in names (p.to_install), "the plan has it now");
        check (p.warnings[p.warnings.length - 1].kind == WarningKind.ALSO_NEEDED, "and says so");
        yield be.execute (p, new RecordingSink ());
        check (FileUtils.test (log, FileTest.EXISTS), "confirmed again: runs");
    } catch (Error e) {
        check (false, "more than planned: " + e.message);
    }
    Environment.unset_variable ("FAKE_PISI_CONFLICTS");
    Environment.unset_variable ("FAKE_PISI_NEEDS");
    Environment.set_variable ("FAKE_PISI_VERSION", "7.0.0", true);
    try {
        yield be.execute (yield be.plan ({ act (ActionKind.UPGRADE, "firefox") }), new RecordingSink ());
        check (false, "unknown eopkg -> UNSURE");
    } catch (BackendError.UNSURE e) {
        check ("7.0.0" in e.message, "unknown eopkg -> UNSURE");
    } catch (Error e) {
        check (false, "unknown eopkg: wrong error " + e.message);
    }
    Environment.unset_variable ("FAKE_PISI_VERSION");

    print ("notices\n");
    foreach (var v in new string[] { "6.0.4", "6.1.0", "7.0.0", "6.0.1" }) {
        Environment.set_variable ("FAKE_PISI_VERSION", v, true);
        var bars = yield be.notices ();
        check (bars.length == (v.has_prefix ("6.0") ? 0 : 1) && (bars.length == 0 || v in bars[0].text),
               "%s: %s".printf (v, bars.length > 0 ? bars[0].text : "no bar"));
        if (v == "7.0.0") {
            var quiet = new RecordingSink ();
            try {
                yield be.execute (yield be.plan ({ act (ActionKind.UPGRADE, "firefox") }), quiet);
                check (false, "refused");
            } catch (BackendError.UNSURE e) {
                check (quiet.logs.length == 0, "refused before a password would be asked for");
            } catch (Error e) { check (false, e.message); }
        }
    }
    Environment.unset_variable ("FAKE_PISI_VERSION");

    print ("lock\n");
    Environment.set_variable ("FAKE_PISI_LOCKED", "1", true);
    try {
        var p = yield be.plan ({ act (ActionKind.UPGRADE, "firefox") });
        yield be.execute (p, new RecordingSink ());
        check (false, "locked eopkg -> BackendError.LOCKED");
    } catch (BackendError.LOCKED e) {
        check (true, "locked eopkg -> BackendError.LOCKED (queue waits and retries)");
    } catch (Error e) {
        check (false, "locked: wrong error " + e.message);
    }
    Environment.unset_variable ("FAKE_PISI_LOCKED");
    // Known to be busy: not even asked for a password.
    int held = Posix.open (Path.build_filename (root, "var", "lock", "subsys", "pisi"), Posix.O_RDWR);
    check (held >= 0 && hold (held, 2) == 0, "lock taken");
    var untouched = new RecordingSink ();
    try {
        yield be.execute (yield be.plan ({ act (ActionKind.UPGRADE, "firefox") }), untouched);
        check (false, "busy eopkg");
    } catch (BackendError.LOCKED e) {
        check (!untouched.has_log ("$ "), "busy eopkg: the helper isn't started");
    } catch (Error e) { check (false, "busy eopkg: " + e.message); }
    Posix.close (held);
    FileUtils.remove (log);
}

int main (string[] args) {
    if (args.length < 4) {
        printerr ("usage: test-plan <fixture-root> <helper> <fake-pisi-dir>\n");
        return 2;
    }
    var loop = new MainLoop ();
    run_tests.begin (args[1], args[2], args[3], () => loop.quit ());
    loop.run ();
    print (failures == 0 ? "\nOK\n" : "\nFAILURES: %d\n".printf (failures));
    return failures == 0 ? 0 : 1;
}
