/* Runs the eopkg backend against a fixture root (or "/" on a real Solus box). */
using SolSM;

[CCode (cname = "flock", cheader_filename = "sys/file.h")]
extern int t_flock (int fd, int op);

static string state_str (Package p) {
    switch (p.state) {
    case PackageState.UPDATABLE: return "update %s-%d -> %s-%d".printf (
        p.installed_version, p.installed_release, p.available_version, p.available_release);
    case PackageState.INSTALLED: return "installed %s-%d".printf (p.installed_version, p.installed_release);
    default: return "available";
    }
}

int main (string[] args) {
    string root = args.length > 1 ? args[1] : "/";
    bool strict = root != "/";   // assertions only make sense on the fixture
    var loop = new MainLoop ();
    var be = new Eopkg.EopkgBackend (root);
    be.add_origin_provider (root == "/" ? new ThirdParty.Recipes ()
                                         : new ThirdParty.Recipes (Path.build_filename (root, "3rd-party")));
    be.set_catalog_enabled ("3rd-party", true);   // Third Party on: its updates count
    int failures = 0;

    be.load.begin (null, (o, res) => {
        try {
            be.load.end (res);

            var installed = new HashTable<string, Package> (str_hash, str_equal);
            be.list_installed.begin (null, (o2, r2) => {
                try {
                    foreach (var p in be.list_installed.end (r2)) installed.insert (p.name, p);
                    print ("installed: %u\n", installed.size ());
                    if (!strict) {
                        int auto_n = 0;
                        var locals = new GenericArray<Package> ();
                        foreach (var p in installed.get_values ()) {
                            if (p.is_auto_installed) auto_n++;
                            if (p.origin == "local" || p.origin == "3rd-party" || p.is_obsolete) locals.add (p);
                        }
                        print ("auto-installed (deps): %d\n", auto_n);
                        print ("not from the Solus repo: %u\n", locals.length);
                        foreach (var p in locals) {
                            string flags = "";
                            if (p.is_obsolete) flags += " OBSOLETE";
                            if (p.is_stale) flags += " STALE";
                            if (p.missing_deps.length > 0) flags += " BROKEN(" + string.joinv (",", p.missing_deps) + ")";
                            print ("  %-10s %-30s %-11s %-28s source %-24s%s\n", p.origin, p.name,
                                   p.last_release != null ? p.last_release.format ("%Y-%m-%d") : "?",
                                   "%s-%d".printf (p.installed_version, p.installed_release),
                                   p.available_version != null
                                       ? "%s-%d".printf (p.available_version, p.available_release)
                                       : "(none)", flags);
                        }
                    }
                    if (strict) {
                        string[] names = { "firefox", "linux-current", "brave", "glava", "gimp", "my-budgie-tool",
                                           "google-chrome-stable", "spotify", "flash-player-npapi" };
                        foreach (var n in names) {
                            var p = installed.lookup (n);
                            print ("  %-21s %-40s origin=%-9s local=%s auto=%s reboot=%s\n", n, state_str (p),
                                   p.origin ?? "-", p.is_local.to_string (), p.is_auto_installed.to_string (),
                                   p.needs_reboot.to_string ());
                        }
                        if (installed.lookup ("firefox").state != PackageState.UPDATABLE) { failures++; print ("  FAIL (test-eopkg.vala:73)\n"); }
                        if (installed.lookup ("brave").state != PackageState.INSTALLED) { failures++; print ("  FAIL (test-eopkg.vala:74)\n"); }
                        if (!installed.lookup ("brave").is_auto_installed) { failures++; print ("  FAIL (test-eopkg.vala:75)\n"); }
                        if (!installed.lookup ("glava").is_local) { failures++; print ("  FAIL (test-eopkg.vala:76)\n"); }
                        if (!installed.lookup ("gimp").is_local) { failures++; print ("  FAIL (test-eopkg.vala:77)\n"); }
                        if (!installed.lookup ("my-budgie-tool").is_local) { failures++; print ("  FAIL (test-eopkg.vala:78)\n"); }
                        if (installed.lookup ("firefox").summary != "Firefox web browser") { failures++; print ("  FAIL (test-eopkg.vala:79)\n"); }
                        if (installed.lookup ("google-chrome-stable").origin != "3rd-party" ||
                            installed.lookup ("google-chrome-stable").update_group != "3rd-party") { failures++; print ("  FAIL (test-eopkg.vala:80)\n"); }
                        if (installed.lookup ("spotify").state != PackageState.INSTALLED) { failures++; print ("  FAIL (test-eopkg.vala:81)\n"); }
                        if (installed.lookup ("google-chrome-stable").source_key != "third"
                            || installed.lookup ("glava").source_key != "local"
                            || installed.lookup ("firefox").source_key != "solus") { failures++; print ("  FAIL: source keys\n"); }
                        string keys = "";
                        foreach (var opt in be.source_options ()) keys += opt.key + ":" + opt.switch_kind.to_string () + " ";
                        if (keys != "solus:SOL_SM_SOURCE_SWITCH_FIXED local:SOL_SM_SOURCE_SWITCH_LOCAL_BUILDS third:SOL_SM_SOURCE_SWITCH_CATALOG ") {
                            failures++; print ("  FAIL: source options %s\n", keys);
                        }
                        var mine = installed.lookup ("my-budgie-tool");
                        if (mine.launchable != "my.Tool.desktop" || mine.icon_name != "my-tool") {
                            failures++; print ("  FAIL: a local package's menu entry: %s, %s\n", mine.launchable ?? "-", mine.icon_name ?? "-");
                        }
                        var game = installed.lookup ("game");
                        if (game.launchable != null || (!game.is_local && game.icon_name != "game-icon")) {
                            failures++; print ("  FAIL: a hidden menu entry gives an icon only: %s, %s\n", game.launchable ?? "-", game.icon_name ?? "-");
                        }
                        var fl = installed.lookup ("flash-player-npapi");
                        if (fl.origin != "local" || !fl.is_stale) { failures++; print ("  FAIL (test-eopkg.vala:83)\n"); }
                        if (fl.missing_deps.length != 1 || fl.missing_deps[0] != "libgone") { failures++; print ("  FAIL (test-eopkg.vala:84)\n"); }
                        if (fl.last_release == null || fl.last_release.get_year () != 2020) { failures++; print ("  FAIL (test-eopkg.vala:85)\n"); }
                        if (!installed.lookup ("oldlib").is_obsolete) { failures++; print ("  FAIL (test-eopkg.vala:86)\n"); }
                        if (installed.lookup ("firefox").is_obsolete) { failures++; print ("  FAIL (test-eopkg.vala:87)\n"); }
                        // Dates from the history: firefox came with the system (snapshot), updated last on 28 Nov.
                        if (strict) {
                            var ff = installed.lookup ("firefox");
                            var upd = new DateTime.from_unix_local (ff.updated_at).format ("%F %R");
                            var ins = new DateTime.from_unix_local (ff.installed_at).format ("%F %R");
                            if (upd != "2026-11-28 02:10" || ins != "2026-10-01 09:00") {
                                failures++; print ("  FAIL firefox dates: installed %s, updated %s\n", ins, upd);
                            }
                            var ml = installed.lookup ("mesalib");
                            if (ml != null && new DateTime.from_unix_local (ml.updated_at).format ("%F") != "2026-11-14") {
                                failures++; print ("  FAIL mesalib updated %s\n", new DateTime.from_unix_local (ml.updated_at).format ("%F"));
                            }
                            if (installed.lookup ("brave").installed_at <= 0) { failures++; print ("  FAIL brave: directory time as fallback\n"); }
                        }
                        if (strict) {
                            if (!installed.lookup ("firefox").is_security) { failures++; print ("  FAIL security flag from index\n"); }
                            if (installed.lookup ("firefox").needs_reboot) { failures++; print ("  FAIL firefox needs no restart\n"); }
                            if (!installed.lookup ("nvidia-glx-driver").needs_reboot) { failures++; print ("  FAIL systemRestart from index\n"); }
                            if (installed.lookup ("nvidia-glx-driver").is_security) { failures++; print ("  FAIL nvidia not security\n"); }
                        }
                        if (installed.lookup ("my-budgie-tool").origin != "local") { failures++; print ("  FAIL (test-eopkg.vala:93)\n"); }
                    }

                    be.list_updates.begin (null, (o3, r3) => {
                        try {
                            var ups = be.list_updates.end (r3);
                            print ("updates: %u\n", ups.length);
                            foreach (var u in ups) print ("  %s (%s)\n", u.name, state_str (u));
                            if (strict && ups.length != 5) { failures++; print ("  FAIL (test-eopkg.vala:101)\n"); }  // + filler-pkg-2, nvidia

                            be.search.begin ("fire", null, (o5, r5) => {
                                try {
                                    var hits = be.search.end (r5);
                                    print ("search 'fire': ");
                                    for (int i = 0; i < hits.length && i < 5; i++) print ("%s ", hits[i].name);
                                    print ("\n");
                                    if (strict && (hits.length < 1 || hits[0].name != "firefox")) { failures++; print ("  FAIL (test-eopkg.vala:116)\n"); }

                                    be.get_details.begin (new PackageRef ("eopkg", "firefox"), null, (o6, r6) => {
                                        try {
                                            var d = be.get_details.end (r6);
                                            print ("details: deps=%d license=%s homepage=%s\n",
                                                   d.depends.length, d.license, d.homepage);
                                            if (strict) {
                                                if (!("fast, private" in d.description)) { failures++; print ("  FAIL appstream description\n"); }
                                                if (d.screenshots.length != 2 || !d.screenshots[0].has_suffix ("ff1.png")) { failures++; print ("  FAIL screenshots\n"); }
                                                if (d.developer != "Mozilla") { failures++; print ("  FAIL developer\n"); }
                                                if (d.package.icon_path == null || !d.package.icon_path.has_suffix ("solus-1/64x64/firefox_firefox.png")) { failures++; print ("  FAIL icon %s\n", d.package.icon_path ?? "null"); }
                                                if (d.homepage != "https://www.mozilla.org/firefox/") { failures++; print ("  FAIL homepage\n"); }
                                            }
                                            if (strict && d.depends.length != 32) { failures++; print ("  FAIL (test-eopkg.vala:123)\n"); }
                                        } catch (Error e) { print ("details error: %s\n", e.message); { failures++; print ("  FAIL (test-eopkg.vala:124)\n"); } }

                                        be.list_sources.begin (null, (o7, r7) => {
                                            try {
                                                foreach (var s in be.list_sources.end (r7))
                                                    print ("source: %s %s enabled=%s prio=%d\n",
                                                           s.name, s.url, s.enabled.to_string (), s.priority);
                                            } catch (Error e) { { failures++; print ("  FAIL (test-eopkg.vala:131)\n"); } }

                                            print ("busy (idle): %s\n", be.is_busy ().to_string ());
                                            if (strict) {
                                                if (be.is_busy ()) { failures++; print ("  FAIL (test-eopkg.vala:135)\n"); }
                                                int fd = Posix.open (Path.build_filename (root, "var/lock/subsys/pisi"), Posix.O_RDWR);
                                                t_flock (fd, 2);  // LOCK_EX, like a running eopkg
                                                print ("busy (eopkg holding lock): %s\n", be.is_busy ().to_string ());
                                                if (!be.is_busy ()) { failures++; print ("  FAIL (test-eopkg.vala:139)\n"); }
                                                Posix.close (fd);
                                            }
                                            loop.quit ();
                                        });
                                    });
                                } catch (Error e) { { failures++; print ("  FAIL (test-eopkg.vala:145)\n"); } loop.quit (); }
                            });
                        } catch (Error e) { { failures++; print ("  FAIL (test-eopkg.vala:149)\n"); } loop.quit (); }
                    });
                } catch (Error e) { { failures++; print ("  FAIL (test-eopkg.vala:151)\n"); } loop.quit (); }
            });
        } catch (Error e) {
            print ("load failed: %s\n", e.message);
            { failures++; print ("  FAIL (test-eopkg.vala:155)\n"); }
            loop.quit ();
        }
    });

    var t = new Timer ();
    loop.run ();
    print ("total %.0f ms\n", t.elapsed () * 1000);
    print (failures == 0 ? "OK\n" : "FAILURES: %d\n".printf (failures));
    return failures == 0 ? 0 : 1;
}
