/*
 * The package manager of Example OS, a made-up distribution. It implements
 * every hook the app offers, so a backend for a real distribution can start
 * as a copy of this folder. See README.md for which part does what.
 *
 * Nothing here touches the system: "installing" writes to the JSON files of
 * Store and downloads are simulated.
 */
namespace SolusSM.Example {

    public class ExampleBackend : Object, Backend, SourceProvider, MaintenanceProvider, HistoryProvider,
                                  FileProvider, UpdateNotesHost {
        public const string ID = "example";
        /* The optional catalog, and Package.update_group of its packages. */
        public const string CATALOG_EXTRAS = "extras";
        /* RepoPackage.from of packages opened from a file. */
        public const string FROM_FILE = "file";
        /* Package.source_key of each kind of source in source_options (). Settings use them: never change them. */
        public const string KEY_REPOSITORY = "example";
        public const string KEY_LOCAL = "example-local";
        public const string KEY_EXTRAS = "example-extras";
        /* Package ids of opened files: "file:<path>". */
        private const string FILE_PREFIX = "file:";

        public string     id           { get { return ID; } }
        public string     display_name { get { return _("Example OS repositories"); } }
        /* The system package manager: its texts name the distribution in the app. */
        public SourceKind source       { get { return SourceKind.SYSTEM; } }
        /* One change at a time, like most package managers. */
        public bool       exclusive    { get { return true; } }

        public Store store { get; construct; }
        /* Milliseconds per simulated download step. Tests set 0. */
        public uint step_ms = 60;
        /* Notes above its updates, if a module brings them (backends/example-notes). */
        public UpdateNotesProvider? notes_provider { get; set; default = null; }
        private bool extras_on = false;
        /* This process holds the lock file. */
        private bool holding_lock = false;

        public ExampleBackend (string repo_dir, string state_dir) {
            Object (store: new Store (repo_dir, state_dir));
        }

        /* How the app names it. */

        public string short_name () { return "Example OS"; }
        public string search_hint () { return _("Search Example OS"); }
        public string tool_name () { return "example-pm"; }
        public string obsolete_note () { return _("Example OS no longer ships this package."); }
        public bool can_be_disabled () { return false; }
        public UpdateNotesProvider? update_notes () { return notes_provider; }

        public AboutLine[] about_lines () {
            return { new AboutLine (_("Example OS is made up: its backend is a template for real ones.")),
                     new AboutLine (_("Writing a backend"),
                                    "https://github.com/kubasama/SolusSoftwareManager/tree/main/backends/example") };
        }

        /* Rows in Preferences → Sources, filters and badges. */
        public SourceOption[] source_options () {
            var repo = new SourceOption (KEY_REPOSITORY, short_name ());
            repo.summary = _("Apps from the Example OS repository.");
            repo.filter_label = _("Example OS repository");
            repo.switch_kind = SourceSwitch.FIXED;
            repo.rank = 0;
            var local = new SourceOption (KEY_LOCAL, _("Local"));
            local.summary = _("Apps installed from package files.");
            local.installed_label = _("Local packages");
            local.badge_label = _("local");
            local.in_browse = false;
            local.switch_kind = SourceSwitch.LOCAL_BUILDS;
            local.rank = 10;
            local.color = "#9141ac";
            var extras = new SourceOption (KEY_EXTRAS, _("Extras"));
            extras.summary = _("Apps packaged by the community.");
            extras.badge_label = _("extras");
            extras.switch_kind = SourceSwitch.CATALOG;
            extras.catalog_id = CATALOG_EXTRAS;
            extras.rank = 40;
            extras.color = "#e5a50a";
            // A warning with a short label next to the title and a link under it.
            extras.warning = _("Not supported by Example OS. Updates may come late.");
            extras.warning_label = _("Unsupported");
            extras.help_url = "https://example.org/extras";
            return { repo, local, extras };
        }

        public CatalogInfo[] optional_catalogs () { return { new CatalogInfo (CATALOG_EXTRAS, _("Extras")) }; }
        public void set_catalog_enabled (string catalog_id, bool on) { if (catalog_id == CATALOG_EXTRAS) extras_on = on; }

        /* The Updates page: the repository updated all together, Extras on their own. */
        public bool updates_all_or_nothing () { return true; }
        public UpdateGroupInfo[] update_groups () {
            var main = new UpdateGroupInfo (ID, short_name ());
            main.note = _("Updated all together.");
            main.all_or_nothing = true;
            main.source = source;
            var extras = new UpdateGroupInfo (CATALOG_EXTRAS, _("Extras"));
            extras.note = _("Packaged by the community.");
            extras.source = source;
            return { main, extras };
        }

        /* Reads */

        public bool is_available () {
            return FileUtils.test (store.repo_dir, FileTest.IS_DIR);
        }

        /* Parsing goes off the main loop; a big repository takes a while. */
        public async void load (Cancellable? c = null) throws Error {
            var s = store;
            yield Async.exec (() => s.load (), c);
        }

        /* A real backend downloads the repositories' indexes here. */
        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            sink.set_phase (Phase.DOWNLOADING);
            foreach (var s in store.sources) {
                if (!s.enabled) continue;
                sink.set_current_item (s.title ?? s.name);
                sink.log_line ("Reading " + s.url);
                s.last_refreshed = new DateTime.now_local ();
            }
            store.save_sources ();
            yield load (c);
        }

        public async GenericArray<Package> list_installed (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            foreach (var name in store.installed.get_keys ()) r.add (package_of (name));
            return r;
        }

        public async GenericArray<Package> list_updates (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            foreach (var name in store.installed.get_keys ()) {
                var p = package_of (name);
                if (p.state == PackageState.UPDATABLE) r.add (p);
            }
            return r;
        }

        public async GenericArray<Package> search (string query, Cancellable? c = null) throws Error {
            var q = query.strip ().down ();
            var r = new GenericArray<Package> ();
            var seen = new GenericSet<string> (str_hash, str_equal);
            foreach (var table in new HashTable<string, RepoPackage>[] { store.available, store.extras }) {
                if (table == store.extras && !extras_on) continue;
                foreach (var p in table.get_values ()) {
                    if (seen.contains (p.name)) continue;
                    if (q in p.name.down () || q in p.title.down () || q in p.summary.down ()) {
                        seen.add (p.name);
                        r.add (package_of (p.name));
                    }
                }
            }
            return r;
        }

        public async PackageDetails get_details (PackageRef pkg_ref, Cancellable? c = null) throws Error {
            var rp = repo_package (pkg_ref.id);
            var pkg = pkg_ref.id.has_prefix (FILE_PREFIX) ? file_package (pkg_ref.id, rp) : package_of (pkg_ref.id);
            var d = new PackageDetails (pkg);
            if (rp == null) return d;   // installed, and in no repository any more
            d.description = rp.description != "" ? rp.description : rp.summary;
            d.homepage = rp.homepage != "" ? rp.homepage : null;
            d.license = rp.license != "" ? rp.license : null;
            d.depends = rp.depends;
            d.add_fact (FactKind.PACKAGE, "%s %s-%d".printf (rp.name, rp.version, rp.release));
            d.add_fact (FactKind.DEPENDENCIES, rp.depends.length.to_string ());
            foreach (var e in rp.changelog) d.changelog.add (e);
            return d;
        }

        /* Packages */

        /* What the repositories or the catalog have under this name or file id, null if nothing. */
        private RepoPackage? repo_package (string id) {
            if (id.has_prefix (FILE_PREFIX)) return store.files.lookup (id);
            var inst = store.installed.lookup (id);
            if (inst != null && inst.from == CATALOG_EXTRAS) return store.extras.lookup (id);
            return store.available.lookup (id) ?? store.extras.lookup (id);
        }

        /* Whether rp counts: Extras only while the catalog is switched on. */
        private bool offered (RepoPackage? rp) {
            return rp != null && (rp.from != CATALOG_EXTRAS || extras_on);
        }

        /* A package by name, as installed and as the repositories have it. */
        private Package package_of (string name) {
            var inst = store.installed.lookup (name);
            var rp = repo_package (name);
            var pkg = new Package (new PackageRef (ID, name), source, rp != null ? rp.title : name);
            var from = inst != null ? inst.from : (rp != null ? rp.from : "");
            bool local = from == FROM_FILE || (inst != null && rp == null);
            pkg.is_local = local;
            pkg.source_key = local ? KEY_LOCAL : from == CATALOG_EXTRAS ? KEY_EXTRAS : KEY_REPOSITORY;
            // The badge: the source's title ("Example OS"), as packages of a real repository show its name.
            var src = store.source (from);
            pkg.origin = local ? ORIGIN_LOCAL : src != null && src.title != null ? src.title : from;
            // The badge's tooltip: exactly where it is from.
            if (src != null) pkg.origin_detail = src.url;
            if (from == CATALOG_EXTRAS) pkg.update_group = CATALOG_EXTRAS;
            if (rp != null) {
                pkg.summary = rp.summary;
                pkg.appstream_id = rp.appstream_id != "" ? rp.appstream_id : null;
                pkg.available_version = rp.version;
                pkg.available_release = rp.release;
                pkg.download_size = rp.size;
                pkg.installed_size = rp.installed_size;
                if (rp.essential) pkg.removal_block = RemovalBlock.BASE_SYSTEM;
            }
            if (inst == null) {
                pkg.state = PackageState.AVAILABLE;
                return pkg;
            }
            pkg.installed_version = inst.version;
            pkg.installed_release = inst.release;
            pkg.installed_at = inst.installed_at;
            pkg.updated_at = inst.updated_at;
            pkg.is_auto_installed = inst.automatic;
            pkg.is_obsolete = name in store.obsoletes;
            bool newer = !local && offered (rp) && rp.release > inst.release;
            pkg.state = newer ? PackageState.UPDATABLE : PackageState.INSTALLED;
            if (newer) {
                pkg.is_security = rp.security;
                pkg.needs_reboot = rp.reboot;
            }
            return pkg;
        }

        /* A package opened from a file. */
        private Package file_package (string id, RepoPackage rp) {
            var pkg = new Package (new PackageRef (ID, id), source, rp.title);
            pkg.summary = rp.summary;
            pkg.available_version = rp.version;
            pkg.available_release = rp.release;
            pkg.installed_size = rp.installed_size;
            pkg.is_local = true;
            pkg.source_key = KEY_LOCAL;
            pkg.origin = Path.get_basename (id.substring (FILE_PREFIX.length));
            var inst = store.installed.lookup (rp.name);
            pkg.state = inst != null && inst.release == rp.release ? PackageState.INSTALLED : PackageState.AVAILABLE;
            if (inst != null) pkg.installed_version = inst.version;
            return pkg;
        }

        /* Changes */

        public async Plan plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            var plan = new Plan (ID);
            plan.needs_root = false;   // a real package manager needs it, through a helper and polkit
            var planned = new GenericSet<string> (str_hash, str_equal);
            foreach (var a in actions) {
                plan.requested.add (a);
                var id = a.pkg_ref.id;
                var rp = repo_package (id);
                var name = rp != null ? rp.name : id;
                var inst = store.installed.lookup (name);
                switch (a.kind) {
                case ActionKind.INSTALL:
                case ActionKind.REINSTALL:
                    if (rp == null || (!id.has_prefix (FILE_PREFIX) && !offered (rp)))
                        throw new BackendError.NOT_FOUND (_("%s is in no enabled source").printf (id));
                    if (a.kind == ActionKind.INSTALL && inst != null && inst.release == rp.release) {
                        plan.warn (WarningKind.ALREADY_INSTALLED, { name });
                        continue;
                    }
                    add_with_dependencies (plan, rp, id, planned);
                    if (rp.from == CATALOG_EXTRAS) plan.warn (WarningKind.THIRD_PARTY_SOURCE, { rp.title, _("Extras") });
                    if (rp.license == "Proprietary" && rp.from == CATALOG_EXTRAS)
                        plan.warn (WarningKind.RESTRICTED_SOURCE, { rp.title, _("Extras") });
                    if (id.has_prefix (FILE_PREFIX))
                        plan.warn (WarningKind.FROM_FILE, { name, Path.get_basename (id.substring (FILE_PREFIX.length)) });
                    break;
                case ActionKind.UPGRADE:
                    var p = package_of (name);
                    if (p.state != PackageState.UPDATABLE) {
                        plan.warn (WarningKind.NO_UPDATE, { name });
                        continue;
                    }
                    if (planned.contains (name)) continue;
                    planned.add (name);
                    plan.to_upgrade.add (p);
                    foreach (var d in rp.depends) add_dependency (plan, rp.name, d, planned);
                    break;
                case ActionKind.REMOVE:
                    if (inst == null) {
                        plan.warn (WarningKind.NOT_INSTALLED, { name });
                        continue;
                    }
                    if (rp != null && rp.essential) {
                        plan.warn (WarningKind.BASE_SYSTEM, { name });
                        continue;
                    }
                    plan.to_remove.add (package_of (name));
                    break;
                }
            }
            find_unneeded (plan);
            foreach (var p in plan.to_install) {
                plan.download_size += p.download_size;
                plan.disk_delta += (int64) p.installed_size;
                plan.needs_reboot |= repo_package (p.pkg_ref.id).reboot;
            }
            foreach (var p in plan.to_upgrade) {
                plan.download_size += p.download_size;
                plan.needs_reboot |= p.needs_reboot;
            }
            foreach (var p in plan.to_remove) plan.disk_delta -= (int64) p.installed_size;
            return plan;
        }

        private void add_with_dependencies (Plan plan, RepoPackage rp, string id, GenericSet<string> planned) {
            if (planned.contains (rp.name)) return;
            planned.add (rp.name);
            plan.to_install.add (id.has_prefix (FILE_PREFIX) ? file_package (id, rp) : package_of (rp.name));
            foreach (var d in rp.depends) add_dependency (plan, rp.name, d, planned);
        }

        private void add_dependency (Plan plan, string needed_by, string dep, GenericSet<string> planned) {
            if (store.installed.contains (dep) || planned.contains (dep)) return;
            var drp = store.available.lookup (dep);
            if (drp == null) {
                plan.warn (WarningKind.DEPENDENCY_UNAVAILABLE, { needed_by, dep });
                return;
            }
            add_with_dependencies (plan, drp, dep, planned);
        }

        /* Removals: dependencies installed with them that nothing else needs. */
        private void find_unneeded (Plan plan) {
            if (plan.to_remove.length == 0) return;
            var going = new GenericSet<string> (str_hash, str_equal);
            foreach (var p in plan.to_remove) going.add (p.pkg_ref.id);
            bool found = true;
            while (found) {
                found = false;
                foreach (var inst in store.installed.get_values ()) {
                    if (!inst.automatic || going.contains (inst.name)) continue;
                    bool needed = false, was_needed = false;
                    foreach (var other in store.installed.get_keys ()) {
                        var orp = repo_package (other);
                        if (orp == null || !(inst.name in orp.depends)) continue;
                        if (going.contains (other)) was_needed = true; else needed = true;
                    }
                    if (needed || !was_needed) continue;
                    going.add (inst.name);
                    plan.unneeded.add (package_of (inst.name));
                    found = true;
                }
            }
        }

        public async void execute (Plan plan, ProgressSink sink, Cancellable? c = null) throws Error {
            take_lock ();
            try {
                yield run (plan, sink, c);
            } finally {
                drop_lock ();
            }
        }

        private async void run (Plan plan, ProgressSink sink, Cancellable? c) throws Error {
            var requested = new GenericSet<string> (str_hash, str_equal);
            foreach (var a in plan.requested) requested.add (a.pkg_ref.id);
            var changes = new GenericArray<HistoryChange> ();
            var now = new DateTime.now_utc ().to_unix ();

            // Downloads, with per-file progress.
            var fetch = new GenericArray<RepoPackage> ();
            foreach (var p in plan.to_install) fetch.add (repo_package (p.pkg_ref.id));
            foreach (var p in plan.to_upgrade) fetch.add (repo_package (p.pkg_ref.id));
            if (fetch.length > 0) {
                sink.set_phase (Phase.DOWNLOADING);
                for (int i = 0; i < fetch.length; i++) {
                    sink.set_counts (i, (int) fetch.length);
                    yield download (fetch[i], sink, c);
                }
            }

            if (plan.to_remove.length > 0) {
                sink.set_phase (Phase.REMOVING);
                foreach (var p in plan.to_remove) {
                    c?.set_error_if_cancelled ();
                    var inst = store.installed.lookup (p.pkg_ref.id);
                    sink.set_current_item (inst.name);
                    sink.log_line ("Removing %s %s-%d".printf (inst.name, inst.version, inst.release));
                    var ch = new HistoryChange (inst.name);
                    ch.operation = "remove";
                    ch.before = "%s-%d".printf (inst.version, inst.release);
                    changes.add (ch);
                    store.installed.remove (inst.name);
                }
            }

            if (fetch.length > 0) {
                sink.set_phase (Phase.INSTALLING);
                for (int i = 0; i < fetch.length; i++) {
                    c?.set_error_if_cancelled ();
                    var rp = fetch[i];
                    sink.set_counts (i, (int) fetch.length);
                    sink.set_progress ((double) i / fetch.length);
                    sink.set_current_item (rp.name);
                    var old = store.installed.lookup (rp.name);
                    var ch = new HistoryChange (rp.name);
                    ch.after = "%s-%d".printf (rp.version, rp.release);
                    if (old != null) ch.before = "%s-%d".printf (old.version, old.release);
                    ch.operation = old == null ? "install" : old.release < rp.release ? "upgrade"
                                 : old.release > rp.release ? "downgrade" : "reinstall";
                    changes.add (ch);
                    sink.log_line ("Installing %s %s".printf (rp.name, ch.after));
                    var inst = old ?? new InstalledPackage ();
                    inst.name = rp.name;
                    inst.version = rp.version;
                    inst.release = rp.release;
                    inst.from = rp.from;
                    if (old == null) {
                        inst.installed_at = now;
                        // Asked for, or opened from a file: not a dependency.
                        inst.automatic = !requested.contains (rp.name) && rp.from != FROM_FILE;
                    }
                    inst.updated_at = now;
                    store.installed.insert (rp.name, inst);
                }
                sink.set_counts ((int) fetch.length, (int) fetch.length);
            }

            store.save_installed ();
            var kind = plan.to_upgrade.length > 0 ? "upgrade" : plan.to_install.length > 0 ? "install" : "remove";
            store.record (kind, changes);
        }

        /* Simulates a download in steps, then keeps the package in the cache like a real one. */
        private async void download (RepoPackage rp, ProgressSink sink, Cancellable? c) throws Error {
            var file = "%s-%s-%d".printf (rp.name, rp.version, rp.release);
            sink.set_current_item (rp.name);
            sink.item_started (file, (int64) rp.size);
            const int STEPS = 8;
            for (int s = 1; s <= STEPS; s++) {
                if (step_ms > 0) yield pause (step_ms);
                c?.set_error_if_cancelled ();
                sink.item_progress (file, (int64) (rp.size * s / STEPS));
                sink.set_progress ((double) s / STEPS);
            }
            FileUtils.set_contents (store.cache_file (rp.name, rp.version, rp.release), rp.to_json ());
            sink.item_finished (file);
        }

        private static async void pause (uint ms) {
            Timeout.add (ms, pause.callback);
            yield;
        }

        /* Another package manager */

        /*
         * A lock file with the owner's process id. Another process holding it
         * makes changes wait (BackendError.LOCKED) and the app says so.
         */
        private string lock_path () { return Path.build_filename (store.state_dir, "lock"); }

        private static string own_pid () {
            try { return FileUtils.read_link ("/proc/self"); } catch (FileError e) { return ""; }
        }

        public bool is_busy () {
            if (holding_lock) return false;
            string pid;
            try {
                FileUtils.get_contents (lock_path (), out pid);
            } catch (FileError e) {
                return false;
            }
            pid = pid.strip ();
            return pid != "" && pid != own_pid () && FileUtils.test ("/proc/" + pid, FileTest.IS_DIR);
        }

        /* Instead of the app's own message, which names tool_name (). */
        public string busy_message () { return _("Example OS is changing packages. Changes will wait until it finishes."); }

        private void take_lock () throws Error {
            if (is_busy ()) throw new BackendError.LOCKED (_("Another program is changing packages"));
            FileUtils.set_contents (lock_path (), own_pid ());
            holding_lock = true;
        }

        private void drop_lock () {
            FileUtils.remove (lock_path ());
            holding_lock = false;
        }

        /* Sources (the Sources dialog) */

        public SourceFormInfo source_form () {
            var f = new SourceFormInfo ();
            f.list_title = _("Example OS repositories");
            f.add_title = _("Repository");
            f.url_placeholder = "file:///srv/example/main.json";
            f.url_help = _("A repository file on this computer.");
            f.url_pattern = "^(file://)?/\\S+\\.json$";
            f.can_edit = true;
            f.can_edit_title = true;
            return f;
        }

        public async GenericArray<PackageSource> list_sources (Cancellable? c = null) throws Error {
            var r = new GenericArray<PackageSource> ();
            foreach (var s in store.sources) r.add (s);
            return r;
        }

        public async void add_source (string name, string url, ProgressSink sink, Cancellable? c = null) throws Error {
            if (store.source (name) != null) throw new BackendError.FAILED (_("There already is a source named %s").printf (name));
            var s = new PackageSource (ID, name, url);
            s.priority = (int) store.sources.length;
            store.sources.add (s);
            yield sources_changed (c);
        }

        public async void remove_source (string name, ProgressSink sink, Cancellable? c = null) throws Error {
            var s = existing_source (name);
            if (s.essential) throw new BackendError.FAILED (_("%s can't be removed").printf (name));
            store.sources.remove (s);
            renumber ();
            yield sources_changed (c);
        }

        public async void set_source_enabled (string name, bool enabled, ProgressSink sink, Cancellable? c = null) throws Error {
            existing_source (name).enabled = enabled;
            yield sources_changed (c);
        }

        /* Moves it to `priority`, 0 first. */
        public async void set_source_priority (string name, int priority, ProgressSink sink, Cancellable? c = null) throws Error {
            var s = existing_source (name);
            store.sources.remove (s);
            store.sources.insert (priority.clamp (0, (int) store.sources.length), s);
            renumber ();
            yield sources_changed (c);
        }

        public async void edit_source (string name, string url, string? title, ProgressSink sink,
                                       Cancellable? c = null) throws Error {
            var s = existing_source (name);
            s.url = url;
            if (title != null) s.title = title != "" ? title : null;
            yield sources_changed (c);
        }

        private PackageSource existing_source (string name) throws Error {
            var s = store.source (name);
            if (s == null) throw new BackendError.NOT_FOUND (_("No source named %s").printf (name));
            return s;
        }

        private void renumber () {
            for (int i = 0; i < store.sources.length; i++) store.sources[i].priority = i;
        }

        private async void sources_changed (Cancellable? c) throws Error {
            store.save_sources ();
            yield load (c);
        }

        /* The Maintenance page */

        public MaintenanceTask[] get_maintenance_tasks () {
            return { new ClearCacheTask (this), new ObsoleteTask (this) };
        }

        /* History and rolling back */

        public async GenericArray<HistoryEntry> list_history (Cancellable? c = null) throws Error {
            var r = new GenericArray<HistoryEntry> ();
            foreach (var e in store.history) {
                var check = rollback_check (e);
                e.can_roll_back = check.needed == check.cached;
                r.add (e);
            }
            return r;
        }

        public async RollbackCheck check_rollback (HistoryEntry entry, Cancellable? c = null) throws Error {
            return rollback_check (entry);
        }

        /*
         * How each package was before `entry`: undoing it and everything after.
         * Older versions come back from the download cache.
         */
        private HashTable<string, string> state_before (HistoryEntry entry, RollbackCheck check) {
            var before = new HashTable<string, string> (str_hash, str_equal);   // name -> "version-release", "" for absent
            foreach (var e in store.history) {   // newest first: the oldest change of a name wins
                foreach (var ch in e.changes) {
                    before.insert (ch.name, ch.before);
                    check.undone.add (ch);
                }
                if (e.id == entry.id) break;
            }
            return before;
        }

        private RollbackCheck rollback_check (HistoryEntry entry) {
            var check = new RollbackCheck ();
            var before = state_before (entry, check);
            foreach (var name in before.get_keys ()) {
                var want = before.lookup (name);
                var inst = store.installed.lookup (name);
                var have = inst != null ? "%s-%d".printf (inst.version, inst.release) : "";
                if (want == "" || want == have) continue;
                check.needed++;
                if (cached (name, want) != null) check.cached++;
            }
            return check;
        }

        /* The cached package of name at "version-release", or null. */
        private string? cached (string name, string version_release) {
            var dash = version_release.last_index_of ("-");
            if (dash < 0) return null;
            var path = store.cache_file (name, version_release.substring (0, dash), int.parse (version_release.substring (dash + 1)));
            return FileUtils.test (path, FileTest.EXISTS) ? path : null;
        }

        public async void roll_back (HistoryEntry entry, ProgressSink sink, Cancellable? c = null) throws Error {
            var check = new RollbackCheck ();
            var before = state_before (entry, check);
            var plan = new Plan (ID);
            plan.needs_root = false;
            foreach (var name in before.get_keys ()) {
                var want = before.lookup (name);
                var inst = store.installed.lookup (name);
                var have = inst != null ? "%s-%d".printf (inst.version, inst.release) : "";
                if (want == have) continue;
                if (want == "") {
                    plan.to_remove.add (package_of (name));
                    continue;
                }
                var path = cached (name, want);
                if (path == null) throw new BackendError.NOT_FOUND (_("%s %s is no longer available").printf (name, want));
                var id = FILE_PREFIX + path;
                var rp = store.open_file (path);
                rp.from = inst != null ? inst.from : store.available.contains (name) ? "main" : FROM_FILE;
                store.files.insert (id, rp);
                plan.to_install.add (file_package (id, rp));
            }
            yield execute (plan, sink, c);
        }

        /* Package files */

        public string file_format () { return "Example OS"; }
        public string[] file_types () { return { "application/x-example-package" }; }
        public string[] file_suffixes () { return { ".expkg" }; }

        public async Package open_file (File file, Cancellable? c = null) throws Error {
            var path = file.get_path ();
            var rp = store.open_file (path);
            var id = FILE_PREFIX + path;
            store.files.insert (id, rp);
            return file_package (id, rp);
        }
    }
}
