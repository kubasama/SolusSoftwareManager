/* The Flatpak backend against the installation made by setup-fixture.sh. */
using SolusSM;

int failures = 0;
void check (bool ok, string what) {
    print ("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) failures++;
}

async void run () {
    var be = new Fp.FlatpakBackend ();
    check (be.is_available (), "an installation is available");
    try {
        yield be.load ();
        var hits = yield be.search ("gimp");
        check (hits.length == 1, "search finds GIMP once, though the remote is in system and user installations");
        if (hits.length == 1) {
            var g = hits[0];
            check (g.name == "GNU Image Manipulation Program", "English name, not the translation: " + g.name);
            check (g.summary == "Create images and edit photographs", "summary");
            check (g.available_version == "3.2.0", "newest release version: " + (g.available_version ?? "null"));
            check (g.state == PackageState.AVAILABLE, "not installed");
            check (g.icon_path != null && g.icon_path.has_suffix ("icons/64x64/org.gimp.GIMP.png"), "cached icon path");
            check (g.pkg_ref.id.has_prefix ("system:app/org.gimp.GIMP/"), "prefers the system installation: " + g.pkg_ref.id);
            var d = yield be.get_details (g.pkg_ref);
            check ("GIMP is an image editor." in d.description && "• Layers" in d.description, "description with list items");
            check (d.homepage == "https://www.gimp.org/" && d.license == "GPL-3.0-or-later", "homepage + license");
            check (d.screenshots.length == 1 &&
                   d.screenshots[0] == "https://dl.example.org/media/org/gimp/GIMP/abc/screenshots/image-1_752x423@1.png",
                   "relative screenshot resolved against media_baseurl, thumbnail preferred: "
                   + (d.screenshots.length > 0 ? d.screenshots[0] : "none"));
            var p = yield be.plan ({ new PackageAction (ActionKind.INSTALL, g.pkg_ref) });
            check (p.to_install.length == 1 && p.download_size_unknown && !p.needs_root, "install plan");
        }
        check ((yield be.search ("platform")).length == 0, "runtimes (no flatpak bundle) are not search results");
        check ((yield be.search ("music")).length == 1, "search matches summaries");

        var srcs = yield be.list_sources ();
        bool found = false;
        int both = 0;
        foreach (var s in srcs) {
            if (s.title == "Test Hub" && s.per_user && s.url.has_prefix ("file://")) found = true;
            if (s.title.has_prefix ("Test Hub")) both++;
        }
        check (found && both == 2, "remote listed per installation");

        // Sources: add from a .flatpakrepo (per user: no password), disable, reprioritize, remove.
        var sink = new NullSink ();
        var repo_file = Path.build_filename (Environment.get_home_dir (), "extra.flatpakrepo");
        yield be.add_source ("extra (user)", repo_file, sink);
        PackageSource? extra = null;
        foreach (var s in yield be.list_sources ()) if (s.name == "extra (user)") extra = s;
        check (extra != null && extra.title == "Extra Hub" && extra.per_user && extra.enabled, "added from .flatpakrepo");
        if (extra != null) {
            var moved = "file://" + Path.build_filename (Environment.get_home_dir (), "elsewhere");
            yield be.edit_source ("extra (user)", moved, "Renamed Hub", sink);
            PackageSource? e2 = null;
            foreach (var s in yield be.list_sources ()) if (s.name == "extra (user)") e2 = s;
            check (e2 != null && e2.url == moved && e2.title == "Renamed Hub", "edited address and title: "
                   + (e2 != null ? e2.url + " " + (e2.title ?? "") : "gone"));
            yield be.edit_source ("extra (user)", extra.url, "Extra Hub", sink);   // back, for the checks below
        }
        yield be.set_source_enabled ("extra (user)", false, sink);
        yield be.set_source_priority ("extra (user)", 5, sink);
        foreach (var s in yield be.list_sources ()) if (s.name == "extra (user)") extra = s;
        check (!extra.enabled && extra.priority == 5, "disabled, priority 5");
        yield be.remove_source ("extra (user)", sink);
        bool gone = true;
        foreach (var s in yield be.list_sources ()) if (s.name == "extra (user)") gone = false;
        check (gone, "removed");
        // A remote added by another process (like flatpak's system helper or the
        // flatpak command) shows up after a reload, and its removal too.
        string[] add = { "flatpak", "--user", "remote-add", "--no-gpg-verify", "--if-not-exists", "outside", repo_file };
        string[] del = { "flatpak", "--user", "remote-delete", "outside" };
        if (Environment.find_program_in_path ("flatpak") != null) {
            int status;
            Process.spawn_sync (null, add, null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                                null, null, null, out status);
            yield be.load ();
            bool seen = false;
            foreach (var s in yield be.list_sources ()) if (s.name == "outside (user)") seen = true;
            check (status == 0 && seen, "a remote added outside the app appears after a reload");
            Process.spawn_sync (null, del, null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                                null, null, null, out status);
            yield be.load ();
            seen = false;
            foreach (var s in yield be.list_sources ()) if (s.name == "outside (user)") seen = true;
            check (!seen, "and disappears when removed outside");
        }
        try {
            yield be.add_source ("bad name; rm (user)", repo_file, sink);
            check (false, "bad remote name accepted");
        } catch (Error e) { }

        check ((yield be.list_installed ()).length == 0, "nothing installed");
        check ((yield be.list_updates ()).length == 0, "no updates");
        var tasks = be.get_maintenance_tasks ();
        var est = yield tasks[0].estimate ();
        check (est.items.length == 0 && est.summary == "None found", "unused runtimes: none");
        MaintenanceTask? repair = null;
        foreach (var t in tasks) if (t.id == "flatpak.repair") repair = t;
        check (repair != null && repair.category == TaskCategory.REPAIR, "repair task offered, in Check and repair");
        if (repair != null) {
            yield repair.run (sink);   // nothing installed: no flatpak run, no password prompt
            check (repair.outcome () == "No Flatpak apps are installed.", "repair with nothing installed: " + (repair.outcome () ?? "null"));
        }

        // Files: a .flatpakref and a bundle, like downloads from a project's website.
        be.install_files_to = Scope.USER;
        var home = Environment.get_home_dir ();
        var fromref = yield be.open_file (File.new_for_path (Path.build_filename (home, "hello.flatpakref")));
        check (fromref.name == "Hello Test" && fromref.state == PackageState.AVAILABLE, ".flatpakref opened: " + fromref.name);
        var bundle = yield be.open_file (File.new_for_path (Path.build_filename (home, "hello.flatpak")));
        check (bundle.name == "Hello Test" && bundle.summary == "Says hello" && bundle.available_version == "0.4.0",
               "bundle's AppStream read: %s / %s / %s".printf (bundle.name, bundle.summary, bundle.available_version ?? "-"));
        check (bundle.origin == "hello.flatpak" && bundle.pkg_ref.id.has_prefix ("user:file:"), "bundle is a package from the file");
        var bd = yield be.get_details (bundle.pkg_ref);
        check ("A test app from a bundle." in bd.description, "bundle details");
        var bp = yield be.plan ({ new PackageAction (ActionKind.INSTALL, bundle.pkg_ref) });
        bool from_file = false;
        foreach (var w in bp.warnings) if (w.kind == WarningKind.FROM_FILE) from_file = true;
        check (bp.to_install.length == 1 && from_file, "plan installs it, with the from-a-file warning");
        yield be.load ();   // a reload must not forget the opened file
        yield be.execute (yield be.plan ({ new PackageAction (ActionKind.INSTALL, bundle.pkg_ref) }), sink);
        bool hello = false, platform = false;
        foreach (var p in yield be.list_installed ()) {
            if (p.appstream_id == "org.test.Hello") hello = true;
            if (p.appstream_id == "org.test.Platform") platform = true;
        }
        check (hello && platform, "bundle installed, with its runtime from testhub");
        bool origin_remote = false;
        foreach (var src in yield be.list_sources ()) if (src.per_user && src.url != null && src.url.has_suffix ("hello-repo")) origin_remote = true;
        check (origin_remote, "the app's repository was added as a remote, for updates");
        var again = yield be.open_file (File.new_for_path (Path.build_filename (home, "hello.flatpak")));
        check (again.state == PackageState.INSTALLED, "opening it again shows it installed");

        // Two rebuilds of the same version, one after the other: each is an update of its own.
        string[] builds = {};
        for (int i = 1; i <= 2; i++) {
            rebuild (home, i);
            yield be.refresh (sink);
            var ups = yield be.list_updates ();
            check (ups.length == 1 && ups[0].appstream_id == "org.test.Hello", "rebuild %d is an update".printf (i));
            if (ups.length != 1) return;
            var up = ups[0];
            check (up.available_build != null && !(up.available_build in builds), "rebuild %d has its own build id".printf (i));
            check (up.available_version != up.installed_version,
                   "rebuild %d: %s -> %s".printf (i, up.installed_version, up.available_version));
            builds += up.available_build ?? "";
            yield be.execute (yield be.plan ({ new PackageAction (ActionKind.UPGRADE, up.pkg_ref) }), sink);
            yield be.load ();
            check ((yield be.list_updates ()).length == 0, "rebuild %d installed".printf (i));
        }
    } catch (Error e) {
        check (false, "threw: " + e.message);
    }
}

/* Publishes org.test.Hello again with other contents and the same version. */
void rebuild (string home, int n) throws Error {
    int status;
    string err;
    var app = Shell.quote (Path.build_filename (home, "bundle-src", "app"));
    var repo = Shell.quote (Path.build_filename (home, "hello-repo"));
    Process.spawn_sync (null, { "sh", "-c", "echo %d > %s/files/build && flatpak build-export %s %s stable && flatpak build-update-repo %s"
                                            .printf (n, app, repo, app, repo) },
                        null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL, null, null, out err, out status);
    if (status != 0) throw new BackendError.FAILED ("rebuild: " + err);
}

class NullSink : Object, ProgressSink {
    public void set_phase (Phase p) {}
    public void set_progress (double f) {}
    public void set_current_item (string? s) {}
    public void log_line (string l) {}
}

int main () {
    var loop = new MainLoop ();
    run.begin (() => loop.quit ());
    loop.run ();
    print (failures == 0 ? "\nOK\n" : "\nFAILURES: %d\n".printf (failures));
    return failures == 0 ? 0 : 1;
}
