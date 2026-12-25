/*
 * The eopkg backend.
 *
 * Reads come from an IndexSnapshot made by IndexLoader (eopkg-index.vala)
 * without root. Plans and helper requests are worked out by Resolver
 * (eopkg-resolver.vala). Changes go through the pkexec helper, after which
 * the snapshot is reloaded. Upgrades always name the packages, so local
 * builds (not in a repo, or a different build than the repo's) are never
 * replaced.
 */
namespace SolSM.Eopkg {

    [CCode (cname = "flock", cheader_filename = "sys/file.h")]
    extern int c_flock (int fd, int op);
    const int LOCK_SH = 1;
    const int LOCK_NB = 4;
    const int LOCK_UN = 8;

    /* An .eopkg file the user opened: its path and its metadata as an entry. */
    internal class OpenedFile {
        public string path;
        /* What was opened and shown. The helper installs nothing else. */
        public string sha256;
        /* Checksum of its list of files, which tells two builds with the same release apart. "" if it has none. */
        public string contents;
        public Entry entry;
        public OpenedFile (string path, string sha256, string contents, Entry entry) {
            this.path = path;
            this.sha256 = sha256;
            this.contents = contents;
            this.entry = entry;
        }
    }

    public class EopkgBackend : Object, Backend, SourceProvider, MaintenanceProvider, HistoryProvider, FileProvider {
        public string     id           { get { return "eopkg"; } }
        public string     display_name { get { return _("Solus repositories"); } }
        public SourceKind source       { get { return SourceKind.SYSTEM; } }
        public bool updates_all_or_nothing () { return true; }
        public bool installs_need_current_system () { return true; }
        public string short_name () { return OFFICIAL_REPO_NAME; }
        public bool can_be_disabled () { return false; }
        public string tool_name () { return "eopkg"; }
        public string obsolete_note () { return _("Solus has retired this package."); }

        public string root { get; construct; }
        /* eopkg.py, null for the system's. Tests point it elsewhere. */
        public string? build_tool { get; set; default = null; }
        /* A local package with no release for this long is stale. */
        public int stale_after_days { get; set; default = 365; }

        private IndexLoader loader;
        private IndexSnapshot snap = new IndexSnapshot ();
        private OriginProvider[] providers = {};
        private GenericSet<string> catalogs_on = new GenericSet<string> (str_hash, str_equal);
        /* One instance, so its last result survives page reloads. */
        private VerifyTask verify_task;

        public EopkgBackend (string root = "/") {
            Object (root: root);
            loader = new IndexLoader (root);
            verify_task = new VerifyTask (this);
        }

        internal string path (string rel) {
            return Path.build_filename (root, rel);
        }

        public bool is_available () {
            return FileUtils.test (path ("var/lib/eopkg/package"), FileTest.IS_DIR);
        }

        /* The current snapshot. Read it once per operation: a reload replaces it, never changes it. */
        internal IndexSnapshot current () {
            lock (snap) { return snap; }
        }

        /* Configuration */

        /* A module that recognizes packages from outside the repos (Third Party). Call before load (). */
        public void add_origin_provider (OriginProvider p) {
            providers += p;
        }

        /*
         * Warns about an eopkg this version of the app wasn't tested with. With an
         * unknown one the helper refuses changes, so run_helper () doesn't ask for a password.
         */
        private string? refused = null;

        public async Notice[] notices () {
            var report = yield new HelperClient ().eopkg_state ();
            var state = JsonUtil.str (report, "state");
            var version = JsonUtil.str (report, "version");
            Notice[] r = {};
            refused = null;
            if (JsonUtil.boolean (report, "unfinished") && !is_busy ())
                r += new Notice (_("The last change to the installed packages was interrupted. Run “Check installed packages” on the Maintenance page."));
            if (state == "untested") {
                r += new Notice (_("Untested version of eopkg (%s). Use this app with caution, or use eopkg in a terminal.").printf (version));
            } else if (state == "unknown") {
                refused = version != ""
                    ? _("Unknown version of eopkg (%s). This app won't change packages until it is updated. Use eopkg in a terminal.").printf (version)
                    : _("This app can't work with the installed eopkg and won't change packages until it is updated. Use eopkg in a terminal.");
                r += new Notice (refused);
            }
            return r;
        }

        /* Updates page */

        public string updates_note () { return _("Can't be updated separately."); }

        /* Solus, then one group per enabled origin provider. */
        public UpdateGroupInfo[] update_groups () {
            var solus = new UpdateGroupInfo (id, short_name ());
            solus.note = updates_note ();
            solus.all_or_nothing = true;
            solus.source = source;
            UpdateGroupInfo[] r = { solus };
            foreach (var prov in providers) {
                if (!is_catalog_on (prov.id)) continue;
                var g = new UpdateGroupInfo (prov.id, prov.group_title ());
                g.note = prov.group_note ();
                g.source = SourceKind.SYSTEM;
                r += g;
            }
            return r;
        }

        /* The origin provider a package comes from, or null for the repos. */
        private OriginProvider? provider_of (Package p) {
            foreach (var prov in providers) if (p.origin == prov.id) return prov;
            return null;
        }

        /*
         * Same order as the helper: removals, Solus packages, Third Party
         * builds, then the system triggers once at the end.
         */
        public PlanStep[] plan_steps (Plan p) {
            int repo = 0;
            string? built_group = null;   // the provider whose recipes are built
            foreach (var list in new GenericArray<Package>[] { p.to_install, p.to_upgrade }) {
                foreach (var x in list) {
                    var prov = provider_of (x);
                    if (prov != null) built_group = prov.id; else repo++;
                }
            }
            PlanStep[] r = {};
            if (p.to_remove.length > 0) r += new PlanStep (Phase.REMOVING);
            if (repo > 0) {
                r += new PlanStep (Phase.DOWNLOADING);
                r += new PlanStep (Phase.INSTALLING);
            }
            if (built_group != null) {
                r += new PlanStep (Phase.BUILDING, built_group);
                r += new PlanStep (Phase.INSTALLING, built_group);
            }
            if (r.length > 0) r += new PlanStep (Phase.CONFIGURING);
            return r;
        }

        /* Third Party in Browse */

        internal bool is_catalog_on (string id) {
            return catalogs_on.contains (id);
        }

        public CatalogInfo[] optional_catalogs () {
            CatalogInfo[] r = {};
            foreach (var prov in providers) r += new CatalogInfo (prov.id, prov.group_title ());
            return r;
        }

        /* Package.source_key of the repositories' packages and of local builds. */
        public const string KEY_REPOSITORY = "solus";
        public const string KEY_LOCAL = "local";

        /* The repositories, local builds, then each provider's catalog. */
        public SourceOption[] source_options () {
            var repo = new SourceOption (KEY_REPOSITORY, short_name ());
            repo.summary = _("Apps from the Solus repository.");
            repo.filter_label = _("Solus repository");
            repo.switch_kind = SourceSwitch.FIXED;
            repo.rank = 0;
            var local = new SourceOption (KEY_LOCAL, _("Local"));
            local.summary = _("Apps installed locally.");
            local.installed_label = _("Local packages");
            local.in_browse = false;
            local.badge_label = _("local");
            local.switch_kind = SourceSwitch.LOCAL_BUILDS;
            local.rank = 10;
            local.color = "#9141ac";
            SourceOption[] r = { repo, local };
            foreach (var prov in providers) {
                var o = prov.source_option ();
                o.switch_kind = SourceSwitch.CATALOG;
                o.catalog_id = prov.id;
                r += o;
            }
            return r;
        }

        public AboutLine[] about_lines () {
            return { new AboutLine (_("Not affiliated with or endorsed by the Solus team.")) };
        }

        public void set_catalog_enabled (string catalog_id, bool on) {
            if (on) catalogs_on.add (catalog_id); else catalogs_on.remove (catalog_id);
        }

        /* An enabled catalog with a recipe for `name`. */
        internal OriginProvider? catalog_provider (string name) {
            foreach (var prov in providers)
                if (is_catalog_on (prov.id) && prov.lookup (name) != null) return prov;
            return null;
        }

        internal Package catalog_package (OriginProvider prov, ExternalInfo info) {
            var pkg = new Package (new PackageRef (id, info.name), source, info.name);
            pkg.summary = info.summary;
            pkg.available_version = info.version;
            pkg.available_release = info.release;
            pkg.origin = prov.id;
            pkg.source_key = prov.source_key ();
            pkg.update_group = prov.id;
            pkg.size_unknown = true;
            return pkg;
        }

        internal bool can_build () {
            return FileUtils.test (build_tool ?? path ("usr/bin/eopkg.py"), FileTest.EXISTS);
        }

        internal bool buildable (Entry e) {
            return e.origin == Origin.EXTERNAL && e.provider.recipe_url (e.installed.name) != null;
        }

        /* Maintenance */

        public MaintenanceTask[] get_maintenance_tasks () {
            MaintenanceTask[] tasks = { new DeleteCacheTask (this), new RemoveOrphansTask (this), verify_task };
            foreach (var t in CommandTask.available (this)) tasks += t;
            return tasks;
        }

        /* Auto-installed packages nothing needs, like `eopkg remove-orphans`. Any thread. */
        public string[] find_orphans (out uint64 bytes) {
            return Resolver.orphans (current (), out bytes);
        }

        /*
         * The helper's report for tasks that send one (verify), or null.
         * removes: for tasks that remove packages, which ones.
         */
        public async Json.Object? run_maintenance (string what, ProgressSink sink, Cancellable? c = null,
                                                   string[]? removes_in = null) throws Error {
            string[]? removes = removes_in;   // async methods don't copy array parameters
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("maintenance").begin_array ()
             .add_string_value (what).end_array ();
            if (removes != null) Resolver.add_expect (b, {}, {}, removes);
            b.end_object ();
            return yield run_helper (b.get_root (), sink, c);
        }

        /*
         * Runs one helper request, then reloads whatever happened. Returns the
         * helper's verify report, if it sent one. If eopkg would do more than the
         * request expects, plan is completed and PLAN_CHANGED thrown.
         */
        private async Json.Object? run_helper (Json.Node request, ProgressSink sink, Cancellable? c,
                                               int64 download_total = 0, Plan? plan = null) throws Error {
            // The helper would refuse too, but only after a password.
            if (refused != null && request.get_object ().has_member ("expect")) throw new BackendError.UNSURE ("%s", refused);
            // It would find this out too, but only after a password, and for some requests after one
            // on every try. The queue waits and tries again.
            if (is_busy ()) throw new BackendError.LOCKED (_("Another package manager (%s) is running."), tool_name ());
            var client = new HelperClient ();
            client.download_total = download_total;
            try {
                yield client.run (request, sink, c);
                return client.verify_report;
            } catch (BackendError.PLAN_CHANGED e) {
                if (plan == null) throw new BackendError.UNSURE ("%s", e.message);
                new Resolver (this, current ()).add_unplanned (plan, client.unplanned_install, client.unplanned_upgrade,
                                                               client.unplanned_remove);
                throw e;
            } finally {
                if (!HelperClient.pretend_mode ()) {
                    sink.set_current_item (_("Reading the package list"));
                    try { yield load (null); } catch (Error e) { warning ("reload: %s", e.message); }
                }
            }
        }

        public bool can_refresh_silently () {
            return new HelperClient ().refresh_is_silent ();
        }

        public bool is_busy () {
            int fd = Posix.open (path ("var/lock/subsys/pisi"), Posix.O_RDONLY);
            if (fd < 0) return false;                // no lock file, nobody running
            bool busy = c_flock (fd, LOCK_SH | LOCK_NB) != 0;
            if (!busy) c_flock (fd, LOCK_UN);
            Posix.close (fd);
            return busy;
        }

        /* Loading */

        private LoadGate? gate = null;

        /*
         * Reads the system on a worker thread, one load at a time (LoadGate),
         * and swaps the new snapshot in.
         */
        public async void load (Cancellable? c = null) throws Error {
            if (gate == null) gate = new LoadGate (() => {
                var fresh = loader.load (providers);
                lock (snap) { snap = fresh; }
            });
            var t0 = get_monotonic_time ();
            yield gate.load (c);
            debug ("eopkg: loaded %u names in %" + int64.FORMAT + " ms", current ().entries.size (),
                   (get_monotonic_time () - t0) / 1000);
        }

        /* Entry -> Package */

        /* ref_id: the package's id when it isn't its name ("file:<path>" for an opened file). */
        internal Package make_package (IndexSnapshot s, string name, Entry e, int64 now, string? ref_id = null) {
            var pkg = new Package (new PackageRef (id, ref_id ?? name), source, name);
            var info = e.info;
            pkg.summary = info.summary;
            pkg.installed_size = info.installed_size;
            pkg.installed_at = e.installed_at;
            pkg.updated_at = e.updated_at;
            if (e.installed != null) {
                pkg.installed_version = e.installed.version;
                pkg.installed_release = e.installed.release;
                if (e.installed.part_of == SYSTEM_BASE) pkg.removal_block = RemovalBlock.BASE_SYSTEM;
            }
            if (e.available != null) {
                pkg.available_version = e.available.version;
                pkg.available_release = e.available.release;
                pkg.download_size = e.available.package_size;
                pkg.origin = e.repo;
            }
            switch (e.origin) {
            case Origin.EXTERNAL:
                pkg.origin = e.provider.id;
                pkg.available_version = e.ext.version;
                pkg.available_release = e.ext.release;
                pkg.update_group = e.provider.id;
                pkg.size_unknown = true;
                break;
            case Origin.LOCAL:
            case Origin.LOCAL_OVERRIDE:
                pkg.origin = ORIGIN_LOCAL;
                break;
            default:
                break;
            }
            pkg.is_local = e.origin == Origin.LOCAL || e.origin == Origin.LOCAL_OVERRIDE;
            pkg.source_key = e.origin == Origin.EXTERNAL ? e.provider.source_key ()
                           : pkg.is_local ? KEY_LOCAL : KEY_REPOSITORY;
            if (ref_id != null && ref_id.has_prefix (FILE_PREFIX)) {
                pkg.origin = Path.get_basename (ref_id);
                // What installing the file replaces.
                var now_there = s.lookup (name);
                if (now_there != null && now_there.installed != null) {
                    pkg.installed_version = now_there.installed.version;
                    pkg.installed_release = now_there.installed.release;
                    int newer = e.available.release - pkg.installed_release;
                    pkg.file_build = newer > 0 ? FileBuild.NEWER : (newer < 0 ? FileBuild.OLDER : FileBuild.SAME);
                }
            }
            pkg.is_auto_installed = e.auto_installed;
            var ai = s.appinfo.lookup (name);
            if (ai != null) {
                pkg.appstream_id = ai.id;
                // Not in one expression: Vala frees the temporary strings of a nested ?: too early.
                string start = ai.id;
                if (!start.has_suffix (".desktop")) start += ".desktop";
                if (ai.launchable != null) start = ai.launchable;
                pkg.launchable = start;
                pkg.icon_path = ai.icon_path;
            } else if (e.desktop_icon != null) {
                pkg.launchable = e.desktop_id;
                if (Path.is_absolute (e.desktop_icon)) pkg.icon_path = e.desktop_icon;
                else pkg.icon_name = e.desktop_icon;
            }
            if (e.installed != null) {
                pkg.last_release = e.last_release;
                pkg.is_obsolete = e.obsolete;
                pkg.missing_deps = e.missing_deps;
                if (pkg.is_local && e.last_release != null)
                    pkg.is_stale = (now - e.last_release.to_unix ()) / 86400 > stale_after_days;
            }

            if (e.installed == null) pkg.state = PackageState.AVAILABLE;
            else if (is_update (name, e)) pkg.state = PackageState.UPDATABLE;
            else pkg.state = PackageState.INSTALLED;

            // Security and restart flags from every release since the installed one.
            bool index_restart = false;
            if (pkg.state == PackageState.UPDATABLE && e.available != null && e.origin == Origin.REPO) {
                pkg.is_security = e.available.security_release > e.installed.release;
                index_restart = e.available.restart_release > e.installed.release;
            }
            pkg.needs_reboot = index_restart || is_restart_package (name);
            return pkg;
        }

        internal bool is_update (string name, Entry e) {
            if (e.installed == null) return false;
            if (e.origin == Origin.REPO)
                return !e.held && e.available != null && e.available.release > e.installed.release;
            if (e.origin == Origin.EXTERNAL) {
                // Third Party switched off: no updates either.
                if (e.provider != null && !is_catalog_on (e.provider.id)) return false;
                return e.ext.release > e.installed.release;
            }
            return false;
        }

        private static int64 now_unix () {
            return new DateTime.now_utc ().to_unix ();
        }

        /* Reads */

        /* eopkg update-repo through the helper, then the origin providers, then reload. */
        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            yield new HelperClient ().refresh (sink, c);
            foreach (var prov in providers) {
                try {
                    yield prov.refresh (sink, c);
                } catch (Error e) {
                    // Not fatal, repo updates still work.
                    sink.log_line ("[warning] %s: %s".printf (prov.id, e.message));
                }
            }
            yield load (c);
        }

        public async GenericArray<Package> list_installed (Cancellable? c = null) throws Error {
            return packages_where ((n, e) => e.installed != null);
        }

        public async GenericArray<Package> list_updates (Cancellable? c = null) throws Error {
            return packages_where (is_update);
        }

        private delegate bool EntryTest (string name, Entry e);

        private GenericArray<Package> packages_where (EntryTest test) {
            var s = current ();
            var now = now_unix ();
            var r = new GenericArray<Package> ();
            var it = HashTableIter<string, Entry> (s.entries);
            unowned string n;
            unowned Entry e;
            while (it.next (out n, out e)) if (test (n, e)) r.add (make_package (s, n, e, now));
            return r;
        }

        /* Names first, then summaries. -devel, -dbginfo and -32bit only if searched for. */
        public async GenericArray<Package> search (string query, Cancellable? c = null) throws Error {
            var s = current ();
            var now = now_unix ();
            var q = query.down ().strip ();
            bool want_sub = is_subpackage (q);
            var by_name = new GenericArray<Package> ();
            var by_summary = new GenericArray<Package> ();
            var it = HashTableIter<string, Entry> (s.entries);
            unowned string n;
            unowned Entry e;
            while (it.next (out n, out e)) {
                if (!want_sub && is_subpackage (n)) continue;
                if (q in n) by_name.add (make_package (s, n, e, now));
                else if (q in e.info.summary_down) by_summary.add (make_package (s, n, e, now));
            }
            by_name.sort_with_data ((a, b) => {
                // exact match, then prefix, then shorter names
                bool ae = a.name == q, be = b.name == q;
                if (ae != be) return ae ? -1 : 1;
                bool ap = a.name.has_prefix (q), bp = b.name.has_prefix (q);
                if (ap != bp) return ap ? -1 : 1;
                return a.name.length - b.name.length;
            });
            // Third Party recipes, if enabled.
            foreach (var prov in providers) {
                if (!is_catalog_on (prov.id)) continue;
                foreach (var name in prov.all_names ()) {
                    if (s.is_installed (name)) continue;
                    var info = prov.lookup (name);
                    if (info == null) continue;
                    if (q in name) by_name.add (catalog_package (prov, info));
                    else if (q in info.summary.down ()) by_summary.add (catalog_package (prov, info));
                }
            }
            foreach (var x in by_summary) by_name.add (x);
            return by_name;
        }

        public async PackageDetails get_details (PackageRef r, Cancellable? c = null) throws Error {
            var s = current ();
            var file = opened_file (r.id);
            string name = file != null ? file.entry.available.name : r.id;
            var e = s.lookup (name);
            if (file != null && !is_installed_build (e, file.entry.available, file.contents)) e = file.entry;
            if (e == null || e.installed == null && e.available == null) {
                var prov = catalog_provider (r.id);
                if (prov != null) return catalog_details (prov, prov.lookup (r.id));
            }
            if (e == null) throw new BackendError.NOT_FOUND (_("No package %s"), r.id);
            var d = new PackageDetails (make_package (s, name, e, now_unix (), r.id));
            var info = e.available ?? e.installed;
            d.description = info.description;
            d.homepage = info.homepage != "" ? info.homepage : null;
            d.license = string.joinv (", ", strv (info.licenses));
            d.depends = strv (info.depends);
            if (e.installed != null && e.installed.packager_name != "")
                d.packager = "%s <%s>".printf (e.installed.packager_name, e.installed.packager_email);
            var ch = new ChangelogEntry ();
            ch.version = info.version;
            ch.release = info.release.to_string ();
            ch.text = info.comment;
            d.changelog.add (ch);

            // The AppStream catalog has better descriptions and screenshots.
            var ai = s.appinfo.lookup (name);
            if (ai != null) {
                // Display name from the catalog. Lists keep package names.
                if (ai.name != "") d.package.name = ai.name;
                if (ai.summary != "") d.package.summary = ai.summary;
                if (ai.description != "") d.description = ai.description;
                if (ai.homepage != null) d.homepage = ai.homepage;
                d.developer = ai.developer;
                d.screenshots = ai.screenshots;
                d.captions = ai.captions;
            }

            d.add_fact (FactKind.PACKAGE, "%s %s-%d".printf (name, info.version, info.release));
            if (info.date != "") d.add_fact (FactKind.RELEASED, info.date);
            if (info.part_of != "") d.add_fact (FactKind.COMPONENT, info.part_of);
            d.add_fact (FactKind.DEPENDENCIES, info.depends.length.to_string ());
            if (d.packager != null) d.add_fact (FactKind.PACKAGER, d.packager);
            if (e.missing_deps.length > 0) d.add_fact (FactKind.MISSING, string.joinv (", ", e.missing_deps));
            return d;
        }

        private PackageDetails catalog_details (OriginProvider prov, ExternalInfo info) {
            var d = new PackageDetails (catalog_package (prov, info));
            d.description = info.description != "" ? info.description : info.summary;
            if (info.homepage.has_prefix ("http")) d.homepage = info.homepage;
            d.license = info.license;
            d.add_fact (FactKind.RECIPE, "%s %s-%d".printf (info.name, info.version, info.release));
            d.add_fact (FactKind.BUILT_LOCALLY);
            return d;
        }

        /* Changes */

        /* Opened files */

        internal const string FILE_PREFIX = "file:";
        private HashTable<string, OpenedFile> opened = new HashTable<string, OpenedFile> (str_hash, str_equal);

        /* Whether exactly this build is installed, not only the same version and release. */
        private bool is_installed_build (Entry? e, PisiRecord rec, string contents) {
            if (e == null || e.installed == null || e.installed.version != rec.version || e.installed.release != rec.release)
                return false;
            var list = path ("var/lib/eopkg/package/%s-%s-%d/files.xml".printf (rec.name, rec.version, rec.release));
            try {
                uint8[] data;
                FileUtils.get_data (list, out data);
                return contents == "" || contents == Checksum.compute_for_data (ChecksumType.SHA256, data);
            } catch (FileError err) {
                return true;   // nothing to compare
            }
        }

        internal OpenedFile? opened_file (string id) {
            if (!id.has_prefix (FILE_PREFIX)) return null;
            lock (opened) { return opened.lookup (id); }
        }

        public string file_format () { return "eopkg"; }
        public string[] file_types () { return { "application/x-eopkg" }; }
        public string[] file_suffixes () { return { ".eopkg" }; }

        /*
         * Reads an .eopkg's metadata.xml. If that build is already installed,
         * the installed package is returned. Installing goes through
         * sol-sm-trust (install_files), so it always asks for the password.
         */
        public async Package open_file (File file, Cancellable? c = null) throws Error {
            var path = file.get_path ();
            if (path == null) throw new BackendError.UNSUPPORTED (_("Only files on this computer can be installed"));
            var sha256 = yield Async.run<string> (() => {
                var sum = new Checksum (ChecksumType.SHA256);
                var stream = file.read (c);
                var buf = new uint8[1024 * 1024];
                ssize_t n;
                while ((n = stream.read (buf, c)) > 0) sum.update (buf, n);
                return sum.get_string ();
            }, c);
            // An .eopkg is a zip archive; Python (which eopkg needs anyway) reads it.
            var p = new Subprocess (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE, "python3", "-I", "-c",
                // The checksum of files.xml on the first line, then metadata.xml.
                "import hashlib, sys, zipfile\n"
                + "z = zipfile.ZipFile(sys.argv[1])\n"
                + "s = hashlib.sha256(z.read('files.xml')).hexdigest() if 'files.xml' in z.namelist() else ''\n"
                + "sys.stdout.buffer.write(s.encode() + b'\\n' + z.read('metadata.xml'))", path);
            Bytes out_b, err_b;
            yield p.communicate_async (null, c, out out_b, out err_b);
            PisiRecord? rec = null;
            string contents = "";
            if (p.get_successful ()) {
                var sb = new StringBuilder.sized (out_b.length + 1);
                sb.append_len ((string) out_b.get_data (), out_b.length);
                int end = sb.str.index_of_char ('\n');
                contents = sb.str.substring (0, end);
                try { new PisiParser ((x) => rec = x).parse_data (sb.str.substring (end + 1)); } catch (Error e) { }
            }
            if (rec == null || rec.name == "")
                throw new BackendError.FAILED (_("%s is not an eopkg package"), file.get_basename ());

            var s = current ();
            var now = now_unix ();
            var have = s.lookup (rec.name);
            if (is_installed_build (have, rec, contents)) return make_package (s, rec.name, have, now);
            var e = new Entry ();
            e.available = rec;
            e.origin = Origin.LOCAL;
            var id = FILE_PREFIX + path;
            lock (opened) { opened.insert (id, new OpenedFile (path, sha256, contents, e)); }
            return make_package (s, rec.name, e, now, id);
        }

        public async Plan plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            return new Resolver (this, current ()).plan (actions);
        }

        /* One helper request per plan, so one password prompt. */
        public async void execute (Plan plan, ProgressSink sink, Cancellable? c = null) throws Error {
            var request = new Resolver (this, current ()).request (plan);
            if (request == null) {
                sink.log_line (_("Nothing to do"));
                return;
            }
            yield run_helper (request, sink, c, (int64) plan.download_size, plan);
        }

        /* SourceProvider */

        public async GenericArray<PackageSource> list_sources (Cancellable? c = null) throws Error {
            return yield Async.run<GenericArray<PackageSource>> (() => loader.read_repos (), c);
        }

        /* Repository changes go through the helper (sol-sm-trust). */
        private async void repo_request (string op, string name, string? url, int at, ProgressSink sink,
                                         Cancellable? c) throws Error {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("repo").begin_object ();
            b.set_member_name ("op").add_string_value (op);
            b.set_member_name ("name").add_string_value (name);
            if (url != null) b.set_member_name ("url").add_string_value (url);
            if (at >= 0) b.set_member_name ("at").add_int_value (at);
            b.end_object ().end_object ();
            yield run_helper (b.get_root (), sink, c);
        }

        public async void add_source (string name, string url, ProgressSink s, Cancellable? c = null) throws Error {
            // The helper refuses it too, but only after the password.
            foreach (var x in yield list_sources (c))
                if (x.name == name) throw new BackendError.FAILED (_("There is already a repository named %s"), name);
            yield repo_request ("add", name, url, -1, s, c);
        }

        public async void remove_source (string name, ProgressSink s, Cancellable? c = null) throws Error {
            yield repo_request ("remove", name, null, -1, s, c);
        }

        public async void set_source_enabled (string name, bool en, ProgressSink s, Cancellable? c = null) throws Error {
            yield repo_request (en ? "enable" : "disable", name, null, -1, s, c);
        }

        public async void set_source_priority (string name, int prio, ProgressSink s, Cancellable? c = null) throws Error {
            yield repo_request ("move", name, null, prio, s, c);
        }

        public async void edit_source (string name, string url, string? title, ProgressSink s, Cancellable? c = null) throws Error {
            yield repo_request ("edit", name, url, -1, s, c);   // eopkg repos have no title
        }

        public SourceFormInfo source_form () {
            var f = new SourceFormInfo ();
            f.can_edit = true;
            f.list_title = _("Solus repositories");
            f.list_note = "";
            f.add_title = _("Solus repository (eopkg)");
            f.url_placeholder = "https://example.org/repo/eopkg-index.xml.xz";
            f.url_help = _("Link to its eopkg-index.xml.xz over https, or its path on this computer.");
            // helper/repo-url.re, the same file the helper checks with.
            f.url_pattern = Config.REPO_URL_RE;
            return f;
        }

        /* History (/var/lib/eopkg/history) */

        /* Newest first. Reloads first if eopkg ran outside the app since the last load. */
        public async GenericArray<HistoryEntry> list_history (Cancellable? c = null) throws Error {
            var s = current ();
            var dir = path ("var/lib/eopkg/history");
            var key = yield Async.run<string> (() => IndexLoader.history_key (dir));
            if (key != s.history_key) {
                yield load (c);
                s = current ();
            }
            return s.history;
        }

        /* Each package goes back to its version before the oldest of the undone operations. */
        public async RollbackCheck check_rollback (HistoryEntry entry, Cancellable? c = null) throws Error {
            var all = yield list_history (c);
            var target = new HashTable<string, HistoryChange> (str_hash, str_equal);
            foreach (var e in all) {            // newest first, so the oldest "before" wins
                if (e.id < entry.id) break;
                foreach (var ch in e.changes) target.insert (ch.name, ch);
            }
            var cache = path ("var/cache/eopkg/packages");
            var files = yield Async.run<GenericArray<string>> (() => {
                var r = new GenericArray<string> ();
                try {
                    var d = Dir.open (cache);
                    string? n;
                    while ((n = d.read_name ()) != null) if (n.has_suffix (".eopkg")) r.add (n);
                } catch (Error e) { }
                return r;
            });
            var check = new RollbackCheck ();
            foreach (var ch in target.get_values ()) {
                check.undone.add (ch);
                if (ch.before == "") continue;           // newly installed, so removed
                check.needed++;
                var prefix = "%s-%s-".printf (ch.name, ch.before);
                foreach (var f in files) if (f.has_prefix (prefix)) { check.cached++; break; }
            }
            check.undone.sort ((a, b) => strcmp (a.name, b.name));
            return check;
        }

        public async void roll_back (HistoryEntry entry, ProgressSink sink, Cancellable? c = null) throws Error {
            if (!entry.can_roll_back) throw new BackendError.UNSUPPORTED (_("Can't go back before the first recorded operation"));
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("takeback").add_int_value (entry.id - 1);
            string[] back = {}, gone = {};
            foreach (var ch in (yield check_rollback (entry, c)).undone) {
                if (ch.before == "") gone += ch.name; else back += ch.name;
            }
            Resolver.add_expect (b, back, {}, gone);
            b.end_object ();
            yield run_helper (b.get_root (), sink, c);
        }
    }
}
