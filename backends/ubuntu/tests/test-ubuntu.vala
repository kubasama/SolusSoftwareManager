/*
 * The Ubuntu backend against a small made-up system (gen-fixture.py): an archive with all
 * four components and the security pocket, a PPA that ships a newer version of an archive
 * package, local packages and snap stubs. The helper only pretends: nothing is changed.
 *
 *   test-ubuntu FIXTURE_DIR gen-fixture.py ubuntu-sm-query ubuntu-sm-helper
 */
using SolusSM;
using SolusSM.Test;

class RecordingSink : Object, ProgressSink {
    public GenericArray<string> calls = new GenericArray<string> ();
    public void set_phase (Phase p) { calls.add ("phase " + p.to_string ()); }
    public void set_progress (double f) { }
    public void set_current_item (string? s) { }
    public void log_line (string l) { calls.add ("log " + l); }
}

Package? find (GenericArray<Package> l, string name) {
    foreach (var p in l) if (p.name == name) return p;
    return null;
}

bool warned (Plan plan, WarningKind kind, string arg1 = "") {
    foreach (var w in plan.warnings) {
        if (w.kind == kind && (arg1 == "" || w.arg (1) == arg1)) return true;
    }
    return false;
}

string fixture_dir;

async void run_tests (Ubuntu.UbuntuBackend b, MainLoop loop) {
    try {
        yield b.load ();
        check (b.id == "ubuntu" && b.source == SourceKind.SYSTEM, "it is the ubuntu backend and the system one");
        check (b.tool_name () == "apt" && b.repository_title () == "Ubuntu repository", "it names itself for the UI");
        check (!b.can_refresh_silently (), "refreshing asks, like everything else");

        // ---- installed ------------------------------------------------------------
        var installed = yield b.list_installed ();
        var basepkg = find (installed, "base-files-fx");
        check (basepkg != null && basepkg.state == PackageState.INSTALLED, "base-files-fx installed");
        check (basepkg != null && basepkg.origin == "main", "an archive package's badge is its component: " + (basepkg?.origin ?? "null"));
        check (basepkg != null && basepkg.origin_detail == "Ubuntu main", "tooltip: " + (basepkg?.origin_detail ?? "null"));
        var oldlib = find (installed, "old-lib");
        check (oldlib != null && oldlib.state == PackageState.UPDATABLE, "old-lib has an update");
        var local = find (installed, "local-tool");
        check (local != null && local.is_local && local.origin == ORIGIN_LOCAL, "a package in no source is local");
        var ess = find (installed, "essential-fx");
        check (ess != null && ess.removal_block == RemovalBlock.BASE_SYSTEM, "an Essential package can't be removed");
        check (find (installed, "universe-tool") == null, "not installed means not listed");

        // ---- updates --------------------------------------------------------------
        var updates = yield b.list_updates ();
        check (updates.length == 2, "two updates: " + names (updates));
        var secu = find (updates, "old-lib");
        check (secu != null && secu.is_security && secu.available_version == "1.1", "old-lib's update is a security update");
        check (secu != null && secu.origin == "main" && "security" in (secu.origin_detail ?? ""),
               "its tooltip says security: " + (secu?.origin_detail ?? "null"));
        var ppa_up = find (updates, "ppa-app");
        check (ppa_up != null && ppa_up.origin == "ppa:fixtureowner-fixtureppa", "a PPA update's badge is the PPA: " + (ppa_up?.origin ?? "null"));
        check (ppa_up != null && ppa_up.update_group == "ppa:fixtureowner-fixtureppa", "and it has its own group");
        bool group_found = false;
        foreach (var g in b.update_groups ()) if (g.id == "ppa:fixtureowner-fixtureppa") group_found = true;
        check (group_found, "update_groups() lists the PPA");

        // ---- search: each component and the PPA ----------------------------------------
        var r = yield b.search ("restricted-driver");
        check (r.length == 1 && r[0].origin == "restricted", "restricted: " + names (r));
        r = yield b.search ("multiverse-codec");
        check (r.length == 1 && r[0].origin == "multiverse", "multiverse");
        r = yield b.search ("universe-tool");
        check (r.length == 1 && r[0].origin.has_prefix ("ppa:"), "a PPA's newer version beats the archive's: " + (r.length > 0 ? r[0].origin : "none"));
        r = yield b.search ("fakebrowser");
        check (r.length == 1, "a snap stub's locale packages are left out: " + names (r));
        check (r.length == 1 && r[0].origin == "universe", "fakebrowser is universe");
        check (r.length == 1 && "Snap" in (r[0].origin_detail ?? ""), "and it says it only installs the Snap");
        r = yield b.search ("nothing-like-this-xyz");
        check (r.length == 0, "no results is not an error");

        // ---- details -------------------------------------------------------------------
        var d = yield b.get_details (new PackageRef ("ubuntu", "multiverse-codec"));
        bool comp = false;
        foreach (var f in d.facts) if (f.kind == FactKind.COMPONENT && f.value == "multiverse") comp = true;
        check (comp, "details name the component");
        d = yield b.get_details (new PackageRef ("ubuntu", "universe-tool"));
        check (d.depends.length == 1 && d.depends[0] == "base-files-fx", "details list the dependencies");

        // ---- plans and what the user is told --------------------------------------------
        var plan = yield b.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("ubuntu", "multiverse-codec")) });
        check (plan.to_install.length == 1 && plan.to_upgrade.length == 0, "installing one package: " + names (plan.to_install));
        // apt counts no download for a file: archive, so only the package's own size is known here.
        check (plan.to_install.length == 1 && plan.to_install[0].download_size == 2048, "download size comes from apt");
        check (warned (plan, WarningKind.RESTRICTED_SOURCE, "multiverse"), "multiverse is flagged");
        check (plan.needs_root, "it needs root");

        var p2 = yield b.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("ubuntu", "restricted-driver")) });
        check (warned (p2, WarningKind.RESTRICTED_SOURCE, "restricted"), "restricted is flagged");

        var p3 = yield b.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("ubuntu", "universe-tool")) });
        check (warned (p3, WarningKind.THIRD_PARTY_SOURCE), "a package from a PPA is flagged as not from Ubuntu");
        check (!warned (p3, WarningKind.RESTRICTED_SOURCE), "universe is not flagged");

        var p4 = yield b.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("ubuntu", "base-files-fx")) });
        check (warned (p4, WarningKind.ALREADY_INSTALLED), "installing what is installed is noted");

        var p5 = yield b.plan ({ new PackageAction (ActionKind.REMOVE, new PackageRef ("ubuntu", "local-tool")) });
        check (p5.to_remove.length == 1 && p5.to_install.length == 0, "removing: " + names (p5.to_remove));

        bool not_found = false;
        try {
            yield b.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("ubuntu", "no-such-package")) });
        } catch (BackendError.NOT_FOUND e) { not_found = true; }
        check (not_found, "an unknown package is an error, not a note");

        // ---- doing it: the helper pretends ----------------------------------------------
        var sink = new RecordingSink ();
        yield b.execute (plan, sink);
        check (true, "the helper accepted the confirmed plan");
        bool leaked = false;
        foreach (var n in b.helper.helper_env) {
            if (n == "WAYLAND_DISPLAY" || n == "DISPLAY" || n == "XDG_RUNTIME_DIR" || n == "XAUTHORITY"
                || n == "PYTHONPATH" || n == "LD_PRELOAD" || n == "APT_CONFIG") leaked = true;
        }
        check (b.helper.helper_env.length > 0, "the helper reported its environment");
        check (!leaked, "no display, Wayland or interpreter variable reached the helper: " + string.joinv (" ", b.helper.helper_env));
        bool nonint = false;
        foreach (var n in b.helper.helper_env) if (n == "DEBIAN_FRONTEND") nonint = true;
        check (nonint, "dpkg runs non-interactive");

        // The helper resolves again and refuses anything that isn't what was confirmed.
        var tampered = yield b.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("ubuntu", "multiverse-codec")) });
        tampered.to_install.add (new Package (new PackageRef ("ubuntu", "something-else"), SourceKind.SYSTEM, "something-else"));
        bool refused = false;
        try {
            yield b.execute (tampered, new RecordingSink ());
        } catch (BackendError.CONFLICT e) {
            refused = "confirmed" in e.message;
        }
        check (refused, "a plan that no longer matches is refused before anything is done");

        // ---- is the package manager busy? A held lock, not a running program --------------------
        var lockfile = fixture_dir + "/lock-probe";
        FileUtils.set_contents (lockfile, "");
        check (!Ubuntu.UbuntuBackend.lock_held (lockfile), "a lock file nobody holds is not busy");
        var holder = Compat.subprocess_newv ({ "python3", "-c",
            "import fcntl,sys,time; f=open(sys.argv[1],'w'); fcntl.lockf(f, fcntl.LOCK_EX); print('held', flush=True); time.sleep(60)",
            lockfile }, SubprocessFlags.STDOUT_PIPE);
        new DataInputStream (holder.get_stdout_pipe ()).read_line ();
        check (Ubuntu.UbuntuBackend.lock_held (lockfile), "a lock held by another process is busy (the way apt and dpkg lock)");
        holder.force_exit ();
        yield holder.wait_async ();
        check (!Ubuntu.UbuntuBackend.lock_held (lockfile), "and it is free again once released");
        check (!Ubuntu.UbuntuBackend.lock_held (fixture_dir + "/no-such-file"), "a missing lock file is not busy");
        // The old test looked for programs by name and so called every Ubuntu desktop busy: its
        // unattended-upgrades daemon is always running and holds nothing.

        // ---- sources -------------------------------------------------------------------
        var sources = yield b.list_sources ();
        check (sources.length == 3, "three sources: archive, security, PPA (%u)".printf (sources.length));
        bool ppa_source = false, archive_source = false;
        foreach (var s in sources) {
            // Its suite is the release's name, like the archive's: only what apt loaded from it tells them apart.
            if (s.title == "PPA fixtureowner-fixtureppa" && !s.essential) ppa_source = true;
            if (s.title == "noble: main, universe, restricted, multiverse" && s.essential) archive_source = true;
        }
        check (ppa_source, "the PPA is listed as one, and isn't essential even though its suite is the release's name");
        check (archive_source, "the archive is listed with its components, and is essential");
        bool unsupported = false;
        try { yield b.remove_source ("x", new RecordingSink ()); } catch (BackendError.UNSUPPORTED e) { unsupported = true; }
        check (unsupported, "changing sources is refused for now");
    } catch (Error e) {
        check (false, "unexpected error: " + e.message);
    }
    loop.quit ();
}

int main (string[] args) {
    if (Posix.geteuid () == 0) {
        print ("skipped: the helpers ignore test hooks as root, so this needs a normal user\n");
        return 77;
    }
    var fixture = args[1];
    fixture_dir = fixture;
    string out_text, err_text;
    int status;
    try {
        Process.spawn_sync (null, { "python3", args[2], fixture }, null, SpawnFlags.SEARCH_PATH, null, out out_text, out err_text, out status);
    } catch (Error e) {
        print ("cannot run gen-fixture: %s\n", e.message);
        return 1;
    }
    if (status != 0) {
        print ("gen-fixture failed:\n%s\n", err_text);
        return 1;
    }

    Environment.set_variable ("SM_APT_CONFIG", fixture + "/apt.conf", true);
    Environment.set_variable ("SM_OS_RELEASE", fixture + "/os-release", true);
    Environment.set_variable ("SM_REBOOT_PKGS", fixture + "/reboot-required.pkgs", true);
    Environment.set_variable ("SOLUS_SM_PRETEND", "1", true);
    Environment.set_variable ("SOLUS_SM_UBUNTU_QUERY", args[3], true);
    Environment.set_variable ("SOLUS_SM_UBUNTU_HELPER", args[4], true);
    // What a Wayland session has. None of it may reach the helper.
    Environment.set_variable ("WAYLAND_DISPLAY", "wayland-0", true);
    Environment.set_variable ("DISPLAY", ":0", true);
    Environment.set_variable ("XDG_RUNTIME_DIR", "/run/user/1000", true);
    Environment.set_variable ("XAUTHORITY", "/tmp/x", true);
    Environment.set_variable ("PYTHONPATH", "/tmp/evil", true);

    var loop = new MainLoop ();
    var backend = new Ubuntu.UbuntuBackend (fixture);
    check (backend.is_available (), "a test system is available");
    run_tests.begin (backend, loop);
    loop.run ();
    return finish ("ubuntu");
}
