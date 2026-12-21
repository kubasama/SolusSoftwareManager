/*
 * Flatpak through libflatpak, for the system and the user installation.
 * libflatpak's own system helper asks polkit when needed.
 *
 * Package ids are "<installation>:<ref>", e.g. "system:app/org.gimp.GIMP/x86_64/stable".
 * libflatpak calls block, so everything that calls it runs through Async.
 */
namespace SolusSM.Fp {

    internal class Entry {
        public string id;                  // "<inst>:<ref>"
        public string inst_name;           // "system" or "user"
        public Flatpak.Installation inst;
        public string ref_str;             // "app/org.gimp.GIMP/x86_64/stable"
        public Flatpak.RefKind kind;
        public string app_id;              // "org.gimp.GIMP"
        public Flatpak.InstalledRef? installed = null;
        public bool has_update = false;
        public string? remote = null;
        public AppInfo? info = null;
        public bool unused = false;        // a runtime nothing uses anymore
        public string? runtime = null;     // "org.kde.Platform/x86_64/6.9"
        /* Download size of the update from the cached remote summary, if known. */
        public uint64 update_size = 0;
        public bool update_size_known = false;
        /* The commit the remote offers. InstalledRef.get_latest_commit () is only the last one pulled. */
        public string? update_commit = null;
        /* Lowercase id, name and summary, made once for searching. */
        public string search_text = "";
        /* Opened from a file instead of found in a remote: a bundle or a .flatpakref. */
        public File? bundle = null;
        public Bytes? flatpakref = null;
        public string? file_name = null;
        public uint64 file_installed_size = 0;
    }

    public class FlatpakBackend : Object, Backend, SourceProvider, MaintenanceProvider, FileProvider {
        public string     id           { get { return "flatpak"; } }
        public string     display_name { get { return "Flatpak"; } }
        public string updates_note () { return _("Runtimes are updated along with their apps."); }
        public SourceKind source       { get { return SourceKind.FLATPAK; } }

        /* Package.source_key of apps and of runtimes. */
        public const string KEY_APPS = "flatpak";
        public const string KEY_RUNTIMES = "runtimes";

        public SourceOption[] source_options () {
            var apps = new SourceOption (KEY_APPS, display_name);
            apps.summary = _("Apps from Flathub and other Flatpak remotes.");
            apps.installed_label = _("Flatpak apps");
            apps.rank = 20;
            apps.color = "#4a86cf";
            var runtimes = new SourceOption (KEY_RUNTIMES, _("Flatpak runtimes"));
            runtimes.in_browse = false;
            runtimes.in_preferences = false;
            runtimes.rank = 21;
            runtimes.color_of = KEY_APPS;
            return { apps, runtimes };
        }
        public bool       exclusive    { get { return true; } }

        private GenericArray<Flatpak.Installation> installs = new GenericArray<Flatpak.Installation> ();
        private HashTable<string, Entry> entries = new HashTable<string, Entry> (str_hash, str_equal);
        /* Files the user opened. Kept apart, since loading replaces `entries`. Guarded by lock (entries). */
        private HashTable<string, Entry> opened = new HashTable<string, Entry> (str_hash, str_equal);

        /* Where opened files are installed: "system" (for everyone) or "user". */
        public string install_files_to { get; set; default = Scope.SYSTEM; }

        /* An entry from a remote or from an opened file. Call with lock (entries) held. */
        private Entry? entry_of (string id) {
            return entries.lookup (id) ?? opened.lookup (id);
        }
        private GenericArray<PackageSource> remotes = new GenericArray<PackageSource> ();

        public FlatpakBackend () {
            try {
                installs.add (new Flatpak.Installation.system ());
            } catch (Error e) { debug ("flatpak: no system installation: %s", e.message); }
            try {
                installs.add (new Flatpak.Installation.user ());
            } catch (Error e) { debug ("flatpak: no user installation: %s", e.message); }
        }

        public bool is_available () {
            return installs.length > 0;
        }

        private static string inst_name (Flatpak.Installation i) {
            return i.get_is_user () ? Scope.USER : Scope.SYSTEM;
        }

        private Flatpak.Installation? inst_by_name (string n) {
            foreach (var i in installs) if (inst_name (i) == n) return i;
            return null;
        }

        /* Loading */

        private LoadGate? gate = null;

        /* One load at a time; see LoadGate. */
        public async void load (Cancellable? c = null) throws Error {
            if (gate == null) gate = new LoadGate (() => load_sync (null));
            yield gate.load (c);
        }

        /* Parsed AppStream catalogs by file, with the file's key when parsed. */
        private class ParsedCatalog {
            public string key;
            public GenericArray<AppInfo> apps;
        }
        private HashTable<string, ParsedCatalog> catalogs = new HashTable<string, ParsedCatalog> (str_hash, str_equal);

        /* A remote's catalog, parsed again only when the file changed. Only the loader calls it. */
        private GenericArray<AppInfo> catalog_of (File xml, string icons) throws Error {
            var info = xml.query_info (FileAttribute.TIME_MODIFIED + "," + FileAttribute.STANDARD_SIZE,
                                       FileQueryInfoFlags.NONE);
            var key = "%s:%s".printf (info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED).to_string (),
                                      info.get_size ().to_string ());
            var path = xml.get_path ();
            var hit = catalogs.lookup (path);
            if (hit != null && hit.key == key) return hit.apps;
            var parsed = new ParsedCatalog ();
            parsed.key = key;
            parsed.apps = AppStream.parse (xml, { icons });
            catalogs.insert (path, parsed);
            return parsed.apps;
        }

        private void load_sync (Cancellable? c) throws Error {
            var fresh = new HashTable<string, Entry> (str_hash, str_equal);
            var new_remotes = new GenericArray<PackageSource> ();
            string arch = Flatpak.get_default_arch ();

            foreach (var inst in installs) {
                var iname = inst_name (inst);
                // Changes through flatpak's system helper or the flatpak command
                // aren't in libflatpak's cached state; read it all again.
                try { inst.drop_caches (c); } catch (Error e) { warning ("flatpak: drop_caches: %s", e.message); }

                // Remotes and their AppStream data.
                foreach (var r in inst.list_remotes (c)) {
                    var src = new PackageSource (id, Scope.source_name (r.get_name (), iname == Scope.USER), r.get_url () ?? "");
                    src.title = r.get_title () ?? r.get_name ();
                    src.per_user = iname == Scope.USER;
                    src.enabled = !r.get_disabled ();
                    src.priority = r.get_prio ();
                    new_remotes.add (src);
                    if (r.get_disabled ()) continue;

                    var dir = r.get_appstream_dir (arch);
                    var xml = dir.get_child ("appstream.xml.gz");
                    if (!xml.query_exists ()) xml = dir.get_child ("appstream.xml");
                    if (!xml.query_exists ()) continue;
                    try {
                        var apps = catalog_of (xml, Path.build_filename (dir.get_path (), "icons", "%s"));
                        foreach (var a in apps) {
                            if (a.bundle == null) continue;   // no flatpak ref
                            var e = new Entry ();
                            e.inst_name = iname;
                            e.inst = inst;
                            e.ref_str = a.bundle;
                            e.id = Scope.package_id (iname, a.bundle);
                            e.kind = Flatpak.RefKind.APP;
                            e.app_id = a.id;
                            e.remote = r.get_name ();
                            e.info = a;
                            if (!fresh.contains (e.id)) fresh.insert (e.id, e);
                        }
                    } catch (Error e) {
                        warning ("flatpak: appstream for %s: %s", r.get_name (), e.message);
                    }
                }

                // Installed apps and runtimes.
                foreach (var ir in inst.list_installed_refs (c)) {
                    var rs = ir.format_ref ();
                    var key = Scope.package_id (iname, rs);
                    var e = fresh.lookup (key);
                    if (e == null) {
                        e = new Entry ();
                        e.inst_name = iname;
                        e.inst = inst;
                        e.ref_str = rs;
                        e.id = key;
                        fresh.insert (key, e);
                    }
                    e.kind = ir.get_kind ();
                    e.app_id = ir.get_name ();
                    e.installed = ir;
                    e.remote = ir.get_origin ();
                    if (e.kind == Flatpak.RefKind.APP) e.runtime = read_runtime (ir, c);
                }

                // Updates, from cached remote metadata.
                try {
                    foreach (var ur in inst.list_installed_refs_for_update (c)) {
                        var e = fresh.lookup (Scope.package_id (iname, ur.format_ref ()));
                        if (e == null) continue;
                        e.has_update = true;
                        // So the Updates page shows the size before anything is planned.
                        var next = offered (e, Flatpak.QueryFlags.ONLY_CACHED, c)
                                   ?? offered (e, Flatpak.QueryFlags.NONE, c);   // local remotes have no cached summary
                        if (next == null) continue;
                        e.update_commit = next.get_commit ();
                        e.update_size = next.get_download_size ();
                        e.update_size_known = e.update_size > 0;
                    }
                } catch (Error e) {
                    warning ("flatpak: checking updates (%s): %s", iname, e.message);
                }

                // Runtimes nothing uses anymore.
                try {
                    foreach (var u in inst.list_unused_refs (null, c)) {
                        var e = fresh.lookup (Scope.package_id (iname, u.format_ref ()));
                        if (e != null) e.unused = true;
                    }
                } catch (Error e) { /* older libflatpak */ }
            }

            foreach (var e in fresh.get_values ()) {
                var name = e.info != null ? e.info.name : "";
                var sum = e.info != null ? e.info.summary : "";
                e.search_text = "%s\n%s\n%s".printf (e.app_id, name, sum).down ();
            }

            lock (entries) {
                entries = fresh;
                remotes = new_remotes;
            }
        }

        /* The runtime from the installed app's metadata. */
        private static string? read_runtime (Flatpak.InstalledRef ir, Cancellable? c) {
            try {
                var kf = new KeyFile ();
                var b = ir.load_metadata (c);
                kf.load_from_bytes (b, KeyFileFlags.NONE);
                return kf.get_string ("Application", "runtime");
            } catch (Error e) {
                return null;
            }
        }

        /* Entry -> Package */

        private static int64 mtime (string path) {
            try {
                var info = File.new_for_path (path).query_info (FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE);
                return (int64) info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED);
            } catch (Error e) {
                return 0;
            }
        }

        private Package to_package (Entry e) {
            var pkg = new Package (new PackageRef (id, e.id), source, e.app_id);
            var ir = e.installed;
            string? appdata_name = ir != null ? ir.get_appdata_name () : null;
            pkg.name = appdata_name ?? (e.info != null ? e.info.name : null) ?? e.app_id;
            string? sum = ir != null ? ir.get_appdata_summary () : null;
            pkg.summary = sum ?? (e.info != null ? e.info.summary : null) ?? (e.kind == Flatpak.RefKind.RUNTIME ? _("Runtime") : "");
            pkg.appstream_id = e.app_id;
            // Flatpak exports an app's desktop file under the app id.
            if (e.kind == Flatpak.RefKind.APP)
                pkg.launchable = e.info != null && e.info.launchable != null ? e.info.launchable : e.app_id + ".desktop";
            string origin = "flatpak";
            if (e.remote != null) origin = "%s (%s)".printf (e.remote, e.inst_name);
            pkg.origin = origin;
            if (ir != null) {
                pkg.installed_version = ir.get_appdata_version () ?? ir.get_branch ();
                pkg.installed_size = ir.get_installed_size ();
                // .../<id>/<arch>/<branch>/<commit>. The commit directory is new with
                // every update, the arch directory is from the first install.
                var deploy = ir.get_deploy_dir ();
                if (deploy != null) {
                    pkg.updated_at = mtime (deploy);
                    pkg.installed_at = mtime (Path.get_dirname (Path.get_dirname (deploy)));
                }
                pkg.state = e.has_update ? PackageState.UPDATABLE : PackageState.INSTALLED;
                if (e.has_update) {
                    pkg.available_build = e.update_commit;
                    var newer = e.info != null ? e.info.version : null;
                    if (newer != null && newer != pkg.installed_version) {
                        pkg.available_version = newer;
                    } else {
                        // Runtimes keep their version for the whole branch, so show the
                        // commit too: "51 · 3f2a9c1d4e5f → 51 · 8d0e4b27a1c3".
                        var have = ir.get_commit ();
                        var next = e.update_commit ?? ir.get_latest_commit ();
                        string v = pkg.installed_version ?? "";
                        if (have != null && next != null && have != next) {
                            pkg.installed_version = "%s · %s".printf (v, have.substring (0, int.min (12, have.length)));
                            pkg.available_version = "%s · %s".printf (v, next.substring (0, int.min (12, next.length)));
                        } else {
                            pkg.available_version = v;
                        }
                    }
                }
            } else {
                pkg.state = PackageState.AVAILABLE;
                pkg.available_version = e.info != null ? e.info.version : null;
            }
            pkg.is_runtime = e.kind == Flatpak.RefKind.RUNTIME;
            pkg.source_key = pkg.is_runtime ? KEY_RUNTIMES : KEY_APPS;
            pkg.runtime = e.runtime;
            if (e.has_update && e.update_size_known) {
                pkg.download_size = e.update_size;
                pkg.size_is_maximum = true;   // only what changed is fetched
            } else {
                pkg.size_unknown = true;
            }
            pkg.icon_path = e.info != null ? e.info.icon_path : null;
            if (e.file_name != null) {
                pkg.origin = e.file_name;
                pkg.size_unknown = false;
                pkg.installed_size = e.file_installed_size;
            }
            return pkg;
        }

        /* Opened files */

        public string file_format () { return "Flatpak"; }
        public string[] file_types () { return { "application/vnd.flatpak", "application/vnd.flatpak.ref" }; }
        public string[] file_suffixes () { return { ".flatpak", ".flatpakref" }; }

        /*
         * Reads a bundle or a .flatpakref. If the app is already installed,
         * that package is returned instead.
         */
        public async Package open_file (File file, Cancellable? c = null) throws Error {
            var e = new Entry ();
            e.file_name = file.get_basename ();
            bool is_ref = (e.file_name ?? "").has_suffix (".flatpakref");
            var inst = inst_by_name (install_files_to) ?? (installs.length > 0 ? installs[0] : null);
            if (inst == null) throw new BackendError.UNSUPPORTED (_("There is no Flatpak installation"));
            e.inst = inst;
            e.inst_name = inst.get_is_user () ? Scope.USER : Scope.SYSTEM;
            string arch = Flatpak.get_default_arch ();
            yield Async.exec (() => {
                if (is_ref) read_flatpakref (file, arch, e, c);
                else read_bundle (file, e, c);
            }, c);
            e.id = Scope.package_id (e.inst_name, "file:" + file.get_path ());
            e.search_text = "";
            lock (entries) {
                // Already installed (or listed by a remote): show that one.
                foreach (var key in new string[] { Scope.package_id (Scope.SYSTEM, e.ref_str), Scope.package_id (Scope.USER, e.ref_str) }) {
                    var have = entries.lookup (key);
                    if (have != null && have.installed != null) return to_package (have);
                }
                opened.insert (e.id, e);
                return to_package (e);
            }
        }

        private void read_bundle (File file, Entry e, Cancellable? c) throws Error {
            var b = new Flatpak.BundleRef (file);
            e.bundle = file;
            e.ref_str = b.format_ref ();
            e.kind = b.get_kind ();
            e.app_id = b.get_name ();
            e.file_installed_size = b.get_installed_size ();
            var meta = new KeyFile ();
            try {
                var m = b.get_metadata ();
                meta.load_from_bytes (m, KeyFileFlags.NONE);
                e.runtime = meta.get_string (e.kind == Flatpak.RefKind.APP ? "Application" : "Runtime", "runtime");
            } catch (Error err) {}
            var appstream = b.get_appstream ();
            if (appstream != null) {
                foreach (var a in AppStream.parse_bytes (appstream, {})) if (a.id == e.app_id || e.info == null) e.info = a;
            }
            var icon = b.get_icon (64);
            if (icon != null) {
                // Cached under the app id so the list and details pages can load it like any icon.
                var dir = Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", "opened");
                DirUtils.create_with_parents (dir, 0755);
                var path = Path.build_filename (dir, e.app_id + ".png");
                FileUtils.set_data (path, icon.get_data ());
                if (e.info == null) e.info = new AppInfo ();
                if (e.info.icon_path == null) e.info.icon_path = path;
            }
        }

        private void read_flatpakref (File file, string arch, Entry e, Cancellable? c) throws Error {
            var bytes = file.load_bytes (c, null);
            var kf = new KeyFile ();
            kf.load_from_bytes (bytes, KeyFileFlags.NONE);
            const string G = "Flatpak Ref";
            var name = kf.get_string (G, "Name");
            string branch = kf.has_key (G, "Branch") ? kf.get_string (G, "Branch") : "master";
            bool runtime = kf.has_key (G, "IsRuntime") && kf.get_boolean (G, "IsRuntime");
            e.flatpakref = bytes;
            e.app_id = name;
            e.kind = runtime ? Flatpak.RefKind.RUNTIME : Flatpak.RefKind.APP;
            e.ref_str = "%s/%s/%s/%s".printf (runtime ? "runtime" : "app", name, arch, branch);
            var info = new AppInfo ();
            info.id = name;
            info.name = kf.has_key (G, "Title") ? kf.get_string (G, "Title") : name;
            if (kf.has_key (G, "Comment")) info.summary = kf.get_string (G, "Comment");
            if (kf.has_key (G, "Description")) info.description = kf.get_string (G, "Description");
            if (kf.has_key (G, "Homepage")) info.homepage = kf.get_string (G, "Homepage");
            e.info = info;
        }

        /* Reads */

        public async GenericArray<Package> list_installed (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            lock (entries) {
                foreach (var e in entries.get_values ()) if (e.installed != null) r.add (to_package (e));
            }
            return r;
        }

        public async GenericArray<Package> list_updates (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            lock (entries) {
                foreach (var e in entries.get_values ()) if (e.installed != null && e.has_update) r.add (to_package (e));
            }
            return r;
        }

        /*
         * Apps only. One result per app when a remote is in both installations:
         * the installed copy, or else the system one.
         */
        public async GenericArray<Package> search (string query, Cancellable? c = null) throws Error {
            var q = query.down ().strip ();
            var r = new GenericArray<Package> ();
            if (q == "") return r;
            var best = new HashTable<string, Entry> (str_hash, str_equal);
            lock (entries) {
                foreach (var e in entries.get_values ()) {
                    if (e.kind != Flatpak.RefKind.APP || !(q in e.search_text)) continue;
                    var have = best.lookup (e.app_id);
                    if (have == null || rank (e) > rank (have)) best.insert (e.app_id, e);
                }
                foreach (var e in best.get_values ()) r.add (to_package (e));
            }
            // Name matches first, then alphabetical.
            r.sort_with_data ((a, b) => {
                bool an = q in a.name.down (), bn = q in b.name.down ();
                if (an != bn) return an ? -1 : 1;
                return strcmp (a.name.down (), b.name.down ());
            });
            return r;
        }

        private static int rank (Entry e) {
            return (e.installed != null ? 2 : 0) + (e.inst_name == Scope.SYSTEM ? 1 : 0);
        }

        public async PackageDetails get_details (PackageRef r, Cancellable? c = null) throws Error {
            Entry? e;
            lock (entries) { e = entry_of (r.id); }
            if (e == null) throw new BackendError.NOT_FOUND ("No flatpak %s", r.id);
            var d = new PackageDetails (to_package (e));
            if (e.info != null) {
                d.description = e.info.description;
                d.homepage = e.info.homepage;
                d.license = e.info.license;
                d.developer = e.info.developer;
                d.screenshots = e.info.screenshots;
                d.captions = e.info.captions;
            }
            d.add_fact (FactKind.REF, e.ref_str);
            d.add_fact (FactKind.INSTALLATION, e.inst_name);
            if (e.remote != null) d.add_fact (FactKind.REMOTE, e.remote);
            return d;
        }

        /* What the remote offers for this ref, from the cached summary or (NONE) the remote itself. null if unknown. */
        private static Flatpak.RemoteRef? offered (Entry e, Flatpak.QueryFlags flags, Cancellable? c) {
            try {
                var r = Flatpak.Ref.parse (e.ref_str);
                string? remote = e.installed != null ? e.installed.get_origin () : e.remote;
                if (remote == null) return null;
                return e.inst.fetch_remote_ref_sync_full (remote, r.get_kind (), r.get_name (), r.get_arch (),
                                                          r.get_branch (), flags, c);
            } catch (Error err) {
                return null;
            }
        }

        /* Refresh */

        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            string arch = Flatpak.get_default_arch ();
            yield Async.exec (() => {
                foreach (var inst in installs) {
                    foreach (var r in inst.list_remotes (c)) {
                        if (r.get_disabled ()) continue;
                        var name = r.get_name ();
                        Idle.add (() => { sink.log_line ("Updating %s app information".printf (name)); return Source.REMOVE; });
                        try {
                            inst.update_appstream_sync (name, arch, null, c);
                        } catch (Error e) {
                            var msg = e.message;
                            Idle.add (() => { sink.log_line ("[warning] %s: %s".printf (name, msg)); return Source.REMOVE; });
                        }
                    }
                }
            }, c);
            yield load (c);
        }

        public bool can_refresh_silently () {
            return true;   // AppStream updates need no authorization
        }

        /* Plan and execute */

        public async Plan plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            var plan = new Plan (id);
            plan.needs_root = false;
            lock (entries) {
                foreach (var a in actions) {
                    plan.requested.add (a);
                    var e = entry_of (a.pkg_ref.id);
                    if (e == null) throw new BackendError.NOT_FOUND ("No flatpak %s", a.pkg_ref.id);
                    var pkg = to_package (e);
                    switch (a.kind) {
                    case ActionKind.INSTALL:
                        if (e.installed == null) {
                            plan.to_install.add (pkg);
                            plan.disk_delta += (int64) (e.file_installed_size > 0 ? e.file_installed_size
                                                        : (e.info != null ? e.info.installed_size : 0));
                            if (e.file_name != null) plan.warn (WarningKind.FROM_FILE, { pkg.name, e.file_name });
                        }
                        break;
                    case ActionKind.UPGRADE:
                        if (e.has_update) plan.to_upgrade.add (pkg);
                        break;
                    case ActionKind.REMOVE:
                        if (e.installed != null) {
                            plan.to_remove.add (pkg);
                            plan.disk_delta -= (int64) e.installed.get_installed_size ();
                        }
                        break;
                    case ActionKind.REINSTALL:
                        if (e.installed != null) plan.to_upgrade.add (pkg);
                        break;
                    }
                }
            }
            if (plan.to_install.length + plan.to_upgrade.length > 0) {
                plan.warn (WarningKind.EXTRA_DOWNLOADS);
                // Sizes from the cached remote summaries: updates were looked up while
                // loading, new installs are looked up now, off the main loop. Updates
                // only fetch what changed, so this is an upper bound.
                uint64 dl = 0;
                bool known = true;
                var lookups = new GenericArray<Entry> ();
                lock (entries) {
                    foreach (var a in actions) {
                        if (a.kind != ActionKind.INSTALL && a.kind != ActionKind.UPGRADE) continue;
                        var e = entry_of (a.pkg_ref.id);
                        if (e == null) continue;
                        if (a.kind == ActionKind.UPGRADE && e.update_size_known) dl += e.update_size;
                        else lookups.add (e);
                    }
                }
                if (lookups.length > 0) {
                    yield Async.exec (() => {
                        foreach (var e in lookups) {
                            var next = offered (e, Flatpak.QueryFlags.ONLY_CACHED, c);
                            uint64 size = next != null ? next.get_download_size () : 0;
                            if (size > 0) dl += size; else known = false;
                        }
                    }, c);
                }
                plan.download_size_unknown = !known;
                if (known) {
                    plan.download_size = dl;
                    plan.download_size_is_maximum = plan.to_upgrade.length > 0;
                }
            }
            return plan;
        }

        /* One FlatpakTransaction per installation, run on a thread. */
        public async void execute (Plan plan, ProgressSink sink, Cancellable? c = null) throws Error {
            var by_inst = new HashTable<string, GenericArray<PackageAction>> (str_hash, str_equal);
            foreach (var a in plan.requested) {
                var iname = Scope.of_package (a.pkg_ref.id);
                var list = by_inst.lookup (iname);
                if (list == null) { list = new GenericArray<PackageAction> (); by_inst.insert (iname, list); }
                list.add (a);
            }
            Error? err = null;
            foreach (var iname in by_inst.get_keys ()) {
                var inst = inst_by_name (iname);
                if (inst == null) throw new BackendError.NOT_FOUND ("No %s flatpak installation", iname);
                try {
                    yield run_transaction (inst, by_inst.lookup (iname), sink, c);
                } catch (Error e) {
                    err = e;
                    break;
                }
            }
            try { yield load (null); } catch (Error e) { warning ("flatpak reload: %s", e.message); }
            if (err != null) throw err;
        }

        /*
         * Removals run in one transaction. For a user installation, installs
         * and updates run in two: the first only downloads and the second only
         * deploys, so they show as separate Downloading and Installing steps.
         * A system installation goes through Flatpak's system helper, which
         * doesn't keep refs pulled without deploying, so there it is one
         * transaction shown as Downloading until all of it is done.
         */
        private async void run_transaction (Flatpak.Installation inst, GenericArray<PackageAction> actions,
                                            ProgressSink sink, Cancellable? c) throws Error {
            var removals = new GenericArray<PackageAction> ();
            var changes = new GenericArray<PackageAction> ();
            foreach (var a in actions) (a.kind == ActionKind.REMOVE ? removals : changes).add (a);
            if (removals.length > 0)
                yield run_flatpak_transaction (new_transaction (inst, removals, c), sink, c, Pass.REMOVE);
            if (changes.length == 0) return;
            bool from_file = false;
            lock (entries) {
                foreach (var a in changes) { var e = entry_of (a.pkg_ref.id); if (e != null && e.file_name != null) from_file = true; }
            }
            // Files carry the app themselves, so there's no separate download to show.
            if (!inst.get_is_user () || from_file) {
                yield run_flatpak_transaction (new_transaction (inst, changes, c), sink, c, Pass.BOTH);
                return;
            }
            var pull = new_transaction (inst, changes, c);
            pull.set_no_deploy (true);
            yield run_flatpak_transaction (pull, sink, c, Pass.PULL);
            var deploy = new_transaction (inst, changes, c);
            deploy.set_no_pull (true);
            yield run_flatpak_transaction (deploy, sink, c, Pass.DEPLOY);
        }

        private Flatpak.Transaction new_transaction (Flatpak.Installation inst, GenericArray<PackageAction> actions,
                                                     Cancellable? c) throws Error {
            var t = new Flatpak.Transaction.for_installation (inst, c);
            t.add_default_dependency_sources ();
            // A bundle or .flatpakref names the repository of the app or of its
            // runtime. Installing it means adding that remote, as flatpak does when asked.
            t.add_new_remote.connect ((reason, from, name, url) => {
                debug ("adding remote %s (%s) for %s", name, url, from);
                return true;
            });
            foreach (var a in actions) {
                Entry? e;
                lock (entries) { e = entry_of (a.pkg_ref.id); }
                if (e == null) continue;
                switch (a.kind) {
                case ActionKind.INSTALL:
                    if (e.bundle != null) t.add_install_bundle (e.bundle, null);
                    else if (e.flatpakref != null) t.add_install_flatpakref (e.flatpakref);
                    else t.add_install (e.remote, e.ref_str, null);
                    break;
                case ActionKind.UPGRADE:   t.add_update (e.ref_str, null, null); break;
                case ActionKind.REINSTALL: t.set_reinstall (true); t.add_install (e.remote, e.ref_str, null); break;
                case ActionKind.REMOVE:    t.add_uninstall (e.ref_str); break;
                }
            }
            return t;
        }

        internal enum Pass { REMOVE, PULL, DEPLOY, BOTH }

        /*
         * Runs a transaction under one step, with counts and, while
         * downloading, the bytes of the current ref. The bar is weighted by
         * download size when the sizes are known. Also used by the unused
         * runtimes task.
         */
        internal static async void run_flatpak_transaction (Flatpak.Transaction t, ProgressSink sink,
                                                            Cancellable? c, Pass pass = Pass.REMOVE) throws Error {
            bool downloading = pass == Pass.PULL || pass == Pass.BOTH;
            var phase = pass == Pass.REMOVE ? Phase.REMOVING : downloading ? Phase.DOWNLOADING : Phase.INSTALLING;
            int n_ops = 0;
            int started = 0;
            uint64 total_bytes = 0;
            uint64 done_bytes = 0;   // sizes of the finished operations
            t.ready.connect (() => {
                foreach (var op in t.get_operations ()) {
                    n_ops++;
                    total_bytes += op.get_download_size ();
                }
                return true;   // already confirmed in the app
            });
            t.new_operation.connect ((op, progress) => {
                var name = op.get_ref ();
                int index = started++;
                uint64 size = op.get_download_size ();
                uint64 before = done_bytes;
                Idle.add (() => {
                    sink.set_phase (phase);
                    sink.set_counts (index, n_ops);
                    sink.set_current_item (name);
                    sink.log_line ("%s %s".printf (pass == Pass.REMOVE ? "Removing" : downloading ? "Downloading" : "Installing", name));
                    return Source.REMOVE;
                });
                progress.set_update_frequency (200);
                progress.changed.connect (() => {
                    double f = progress.get_progress () / 100.0;
                    uint64 bytes = progress.get_bytes_transferred ();
                    double overall;
                    if (downloading && total_bytes > 0)
                        overall = (double) (before + uint64.min (bytes, size)) / total_bytes;
                    else
                        overall = n_ops > 0 ? (index + f) / n_ops : f;
                    string item = name;
                    if (downloading && bytes > 0 && f < 1.0) {
                        item = "%s  %s".printf (name, size > 0
                            ? _("%s of %s").printf (format_size (bytes), format_size (uint64.max (size, bytes)))
                            : format_size (bytes));
                    }
                    Idle.add (() => {
                        sink.set_progress (double.min (overall, 1.0));
                        sink.set_current_item (item);
                        return Source.REMOVE;
                    });
                });
            });
            t.operation_done.connect ((op, commit, result) => {
                done_bytes += op.get_download_size ();
                int done = started;
                Idle.add (() => { sink.set_counts (done, n_ops); return Source.REMOVE; });
            });
            t.operation_error.connect ((op, error, detail) => {
                var msg = "%s: %s".printf (op.get_ref (), error.message);
                Idle.add (() => { sink.log_line ("[error] " + msg); return Source.REMOVE; });
                return false;
            });

            Error? err = null;
            try {
                yield Async.exec (() => t.run (c));
            } catch (Error e) {
                err = e;
            }
            if (err == null && pass == Pass.BOTH) {
                // Each ref was deployed right after its download.
                sink.set_phase (Phase.INSTALLING);
                sink.set_counts (n_ops, n_ops);
                sink.set_progress (1.0);
            }
            if (err != null) {
                if (err is IOError.CANCELLED) throw err;
                if (is_not_authorized (err)) throw new BackendError.NOT_AUTHORIZED ("%s", err.message);
                throw new BackendError.FAILED ("%s", err.message);
            }
        }

        /* Polkit refused or was dismissed, from libflatpak or its D-Bus system helper. */
        private static bool is_not_authorized (Error e) {
            return e is Flatpak.Error.NOT_AUTHORIZED || e is Flatpak.Error.PERMISSION_DENIED
                || e is Flatpak.Error.AUTHENTICATION_FAILED || e is DBusError.ACCESS_DENIED
                || e is DBusError.AUTH_FAILED || e is IOError.PERMISSION_DENIED;
        }

        /* Sources and maintenance */

        /* A copy, so callers can't change the loaded list. */
        public async GenericArray<PackageSource> list_sources (Cancellable? c = null) throws Error {
            var r = new GenericArray<PackageSource> ();
            lock (entries) { foreach (var s in remotes) r.add (s); }
            return r;
        }
        /* Splits "flathub (system)" into remote and installation. */
        private void split_source (string source, out string remote, out Flatpak.Installation inst) throws Error {
            string iname;
            Scope.parse_source (source, out remote, out iname);
            var i = inst_by_name (iname);
            if (i == null) throw new BackendError.NOT_FOUND ("No %s Flatpak installation", iname);
            inst = i;
        }

        /* Changes a remote off the main loop (libflatpak may wait for polkit), then reloads. */
        private async void change_remote (owned Async.VoidWork work, Cancellable? c) throws Error {
            yield Async.exec ((owned) work, c);
            yield load (c);
        }

        /*
         * Adds a remote from a .flatpakrepo file, which includes the GPG key.
         * "<remote> (user)" adds a per-user remote, which needs no password.
         */
        public async void add_source (string name, string url, ProgressSink s, Cancellable? c = null) throws Error {
            string remote_name;
            Flatpak.Installation inst;
            split_source (name, out remote_name, out inst);
            if (!Regex.match_simple ("^[A-Za-z0-9][A-Za-z0-9._-]*$", remote_name))
                throw new BackendError.FAILED (_("A remote name may contain letters, digits, dots, dashes and underscores"));
            s.set_current_item ("Fetching %s".printf (url));
            var file = url.has_prefix ("/") ? File.new_for_path (url) : File.new_for_uri (url);
            var bytes = yield file.load_bytes_async (c, null);
            var remote = new Flatpak.Remote.from_file (remote_name, bytes);
            s.log_line ("Adding Flatpak remote %s to the %s installation".printf (remote_name, inst_name (inst)));
            yield Async.exec (() => inst.add_remote (remote, false, c), c);
            // Fetch the new remote's AppStream so Browse finds its apps, then reload once.
            try {
                yield Async.exec (() => inst.update_appstream_sync (remote_name, null, null, c), c);
            } catch (Error e) { s.log_line ("AppStream for %s: %s".printf (remote_name, e.message)); }
            yield load (c);
        }

        public async void remove_source (string name, ProgressSink s, Cancellable? c = null) throws Error {
            string remote_name;
            Flatpak.Installation inst;
            split_source (name, out remote_name, out inst);
            s.log_line ("Removing Flatpak remote %s".printf (name));
            yield change_remote (() => inst.remove_remote (remote_name, c), c);
        }

        public async void set_source_enabled (string name, bool en, ProgressSink s, Cancellable? c = null) throws Error {
            yield modify_remote (name, (r) => r.set_disabled (!en), c);
        }

        public async void edit_source (string name, string url, string? title, ProgressSink s, Cancellable? c = null) throws Error {
            s.log_line ("Changing Flatpak remote %s".printf (name));
            yield modify_remote (name, (r) => {
                r.set_url (url);
                if (title != null) r.set_title (title);
            }, c);
        }

        public delegate void RemoteEdit (Flatpak.Remote r);

        /* Changes settings of the remote "<name> (user|system)" and saves them. */
        private async void modify_remote (string name, owned RemoteEdit edit, Cancellable? c) throws Error {
            string remote_name;
            Flatpak.Installation inst;
            split_source (name, out remote_name, out inst);
            yield change_remote (() => {
                var r = inst.get_remote_by_name (remote_name, c);
                edit (r);
                inst.modify_remote (r, c);
            }, c);
        }

        /* In Flatpak a higher priority wins. */
        public SourceFormInfo source_form () {
            var f = new SourceFormInfo ();
            f.can_edit = true;
            f.can_edit_title = true;
            f.edit_url_pattern = "^(https?://|file:///)\\S+$";   // the repo itself, not a .flatpakrepo
            f.list_title = _("Flatpak remotes");
            f.list_note = "";
            f.highest_priority_first = true;
            f.add_title = _("Flatpak remote");
            f.url_placeholder = "https://dl.flathub.org/repo/flathub.flatpakrepo";
            f.url_help = _("Link to the project's .flatpakrepo file.");
            f.url_pattern = "^(https?://\\S+|/\\S+|file:///\\S+)\\.flatpakrepo$";
            f.per_user = true;
            return f;
        }

        public async void set_source_priority (string name, int prio, ProgressSink s, Cancellable? c = null) throws Error {
            yield modify_remote (name, (r) => r.set_prio (prio), c);
        }

        public MaintenanceTask[] get_maintenance_tasks () {
            MaintenanceTask[] tasks = { new UnusedRuntimesTask (this) };
            if (Environment.find_program_in_path ("flatpak") != null) tasks += new RepairTask (this);
            return tasks;
        }

        /* Runtimes nothing uses, per installation. Blocks: call through Async. */
        internal GenericArray<Flatpak.InstalledRef> unused_refs (Flatpak.Installation inst, Cancellable? c) {
            var r = new GenericArray<Flatpak.InstalledRef> ();
            try {
                foreach (var u in inst.list_unused_refs (null, c)) r.add (u);
            } catch (Error e) { }
            return r;
        }

        internal GenericArray<Flatpak.Installation> installations () { return installs; }
    }

    public class UnusedRuntimesTask : Object, MaintenanceTask {
        private FlatpakBackend backend;
        public UnusedRuntimesTask (FlatpakBackend b) { backend = b; }

        public string id { get { return "flatpak.unused"; } }
        public string title { get { return _("Remove unused Flatpak runtimes"); } }
        public string description {
            get { return _("Runtimes no app uses any more."); }
        }
        public TaskImpact impact { get { return TaskImpact.SAFE; } }
        public TaskCategory category { get { return TaskCategory.FREE_SPACE; } }
        public bool needs_root { get { return false; } }

        public async TaskEstimate estimate (Cancellable? c = null) throws Error {
            var est = new TaskEstimate ();
            string[] items = {};
            uint64 bytes = 0;
            yield Async.exec (() => {
                foreach (var inst in backend.installations ()) {
                    foreach (var u in backend.unused_refs (inst, c)) {
                        items += u.format_ref ();
                        bytes += u.get_installed_size ();
                    }
                }
            }, c);
            est.items = items;
            est.reclaimable_bytes = bytes;
            if (items.length == 0) est.summary = _("None found");
            else est.summary = ngettext ("%d runtime", "%d runtimes", items.length).printf (items.length);
            return est;
        }

        public async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            foreach (var inst in backend.installations ()) {
                var unused = yield Async.run<GenericArray<Flatpak.InstalledRef>> (() => backend.unused_refs (inst, c), c);
                if (unused.length == 0) continue;
                var t = new Flatpak.Transaction.for_installation (inst, c);
                foreach (var u in unused) t.add_uninstall (u.format_ref ());
                yield FlatpakBackend.run_flatpak_transaction (t, sink, c);
            }
            try { yield backend.load (null); } catch (Error e) { }
        }
    }

    /*
     * flatpak repair for every installation with something installed.
     * libflatpak has no repair call, so this runs the flatpak program: as
     * the user for the user installation, through pkexec for system ones
     * (which asks for the password).
     */
    public class RepairTask : Object, MaintenanceTask {
        private FlatpakBackend backend;
        private string? last = null;
        public RepairTask (FlatpakBackend b) { backend = b; }

        public string id { get { return "flatpak.repair"; } }
        public string title { get { return _("Repair Flatpak installations"); } }
        public string description {
            get { return _("Downloads damaged or missing files of installed Flatpak apps and runtimes again."); }
        }
        public TaskImpact impact { get { return TaskImpact.REPAIR; } }
        public TaskCategory category { get { return TaskCategory.REPAIR; } }
        public bool needs_root { get { return true; } }

        public async TaskEstimate estimate (Cancellable? c = null) throws Error {
            var est = new TaskEstimate ();
            est.summary = last ?? _("Finds and repairs damaged apps and runtimes");
            return est;
        }

        public string? outcome () { return last; }

        public async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            sink.set_phase (Phase.CHECKING);
            sink.set_progress (-1);
            int repaired = 0;
            foreach (var inst in backend.installations ()) {
                int n = 0;
                yield Async.exec (() => { n = (int) inst.list_installed_refs (c).length; }, c);
                if (n == 0) continue;
                string[] argv;
                if (inst.get_is_user ()) argv = { "flatpak", "repair", "--user" };
                else if (inst.get_id () == "default") argv = { "pkexec", "flatpak", "repair", "--system" };
                else argv = { "pkexec", "flatpak", "repair", "--installation=" + inst.get_id () };
                sink.set_current_item (inst.get_display_name () ?? inst.get_id ());
                yield run_logged (argv, sink, c);
                repaired++;
            }
            last = repaired == 0 ? _("No Flatpak apps are installed.") : _("Done");
            try { yield backend.load (null); } catch (Error e) { }
        }

        /* Runs argv with its output in the log. pkexec's 126 and 127 mean no password was given. */
        private static async void run_logged (string[] argv, ProgressSink sink, Cancellable? c) throws Error {
            var p = SolusSM.Compat.subprocess_newv (argv, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_MERGE);
            var lines = new DataInputStream (p.get_stdout_pipe ());
            string? line;
            while ((line = yield lines.read_line_utf8_async (Priority.DEFAULT, c)) != null) {
                line = line.strip ();
                if (line != "") sink.log_line (line);
            }
            yield p.wait_async (c);
            int code = p.get_if_exited () ? p.get_exit_status () : -1;
            if (code == 0) return;
            if (argv[0] == "pkexec" && (code == 126 || code == 127))
                throw new IOError.PERMISSION_DENIED (_("The password wasn't given."));
            throw new IOError.FAILED (_("flatpak repair failed (exit code %d).").printf (code));
        }
    }
}
