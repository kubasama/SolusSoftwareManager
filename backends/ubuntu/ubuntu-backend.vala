/*
 * The Ubuntu backend: apt and dpkg.
 *
 * Reads come from ubuntu-sm-query, a Python process that runs as the user and asks apt
 * itself, so candidates, pins and phased updates are exactly what `apt` shows. Every
 * package says where it comes from: the Ubuntu archive component (main, restricted, universe,
 * multiverse) and pocket (updates, security, ...), or the PPA, or another repository. The UI
 * shows that as the origin badge, and the tooltip has the rest.
 *
 * Changes are planned without root, shown to the user, and then run by ubuntu-sm-helper
 * through pkexec, after the user has allowed it. The helper checks that what it is about to do
 * is the plan that was confirmed.
 */
namespace SolusSM.Ubuntu {

    public class UbuntuBackend : Object, Backend, SourceProvider {
        public string     id           { get { return "ubuntu"; } }
        public string     display_name { get { return _("Ubuntu repositories"); } }
        public SourceKind source       { get { return SourceKind.SYSTEM; } }
        public bool       exclusive    { get { return true; } }

        public string short_name () { return "Ubuntu"; }
        public bool can_be_disabled () { return false; }
        public string repository_title () { return _("Ubuntu repository"); }
        public string repository_note () { return _("Software from the Ubuntu archive and your PPAs."); }
        public string search_hint () { return _("Search Ubuntu software"); }
        public string tool_name () { return "apt"; }
        /* Updating the package lists changes the system, so it asks like everything else does. */
        public bool can_refresh_silently () { return false; }

        /* A test system's directory, null for the real one. */
        public string? root { get; construct; }
        public HelperClient helper { get; private set; }
        private QueryClient query;
        private Json.Object? info = null;

        public UbuntuBackend (string? root = null) {
            Object (root: root);
        }

        construct {
            string query_path = Config.QUERY_PATH;
            var other = Environment.get_variable ("SOLUS_SM_UBUNTU_QUERY");
            if (other != null && (root != null || HelperClient.pretend_mode ())) query_path = other;
            query = new QueryClient (query_path);
            helper = new HelperClient ();
        }

        // ---- availability ---------------------------------------------------------------

        /* True on Ubuntu and on distributions built on it, which use Ubuntu's archive. */
        private static bool ubuntu_based () {
            try {
                string text;
                FileUtils.get_contents ("/etc/os-release", out text);
                foreach (var line in text.split ("\n")) {
                    var kv = line.split ("=", 2);
                    if (kv.length != 2) continue;
                    var v = kv[1].strip ().replace ("\"", "");
                    if (kv[0] == "ID" && v == "ubuntu") return true;
                    if (kv[0] == "ID_LIKE" && "ubuntu" in v.split (" ")) return true;
                }
            } catch (Error e) { }
            return false;
        }

        public bool is_available () {
            if (root != null) return true;
            return FileUtils.test (Config.QUERY_PATH, FileTest.IS_EXECUTABLE)
                && FileUtils.test ("/var/lib/dpkg/status", FileTest.EXISTS)
                && ubuntu_based ();
        }

        /* What apt and dpkg lock while they work. */
        private const string[] LOCK_FILES = { "/var/lib/dpkg/lock-frontend", "/var/lib/dpkg/lock", "/var/lib/apt/lists/lock" };

        /* apt or dpkg is working right now (an upgrade, an update of the lists): a change would only wait. */
        public bool is_busy () {
            if (root != null) return false;
            foreach (var f in LOCK_FILES) if (lock_held (f)) return true;
            return false;
        }

        /*
         * Whether some process holds a lock on the file. /proc/locks lists every lock on the system
         * and anyone can read it; the lock files themselves are readable by root only.
         *
         * It asks what is locked and not which programs run, because a program can sit there doing
         * nothing: unattended-upgrades keeps a daemon around all the time.
         *
         * A lock is matched by device and inode. On a file system that reports another device
         * number than the kernel lists (btrfs subvolumes) it isn't found, which is the harmless
         * mistake: the helper says "locked" if a change really has to wait.
         */
        public static bool lock_held (string path) {
            Posix.Stat st;
            if (Posix.stat (path, out st) != 0) return false;
            uint64 dev = (uint64) st.st_dev;
            uint major = (uint) (((dev >> 8) & 0xfff) | ((dev >> 32) & ~((uint64) 0xfff)));
            uint minor = (uint) ((dev & 0xff) | ((dev >> 12) & ~((uint64) 0xff)));
            var wanted = "%02x:%02x:".printf (major, minor) + ((uint64) st.st_ino).to_string ();
            string text;
            try { FileUtils.get_contents ("/proc/locks", out text); } catch (Error e) { return false; }
            foreach (var line in text.split ("\n")) {
                foreach (var token in line.split (" ")) if (token == wanted) return true;
            }
            return false;
        }

        // ---- loading ----------------------------------------------------------------------

        public async void load (Cancellable? cancellable = null) throws Error {
            yield query.call ("reload", {}, cancellable);
            var node = yield query.call ("info", {}, cancellable);
            info = node.dup_object ();
        }

        public async void refresh (ProgressSink sink, Cancellable? cancellable = null) throws Error {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("maintenance").begin_array ().add_string_value ("update").end_array ().end_object ();
            yield helper.run (b.get_root (), sink, cancellable);
            yield load (cancellable);
        }

        // ---- packages ---------------------------------------------------------------------

        private static string? opt_string (Json.Object o, string k) {
            if (!o.has_member (k) || o.get_null_member (k)) return null;
            return o.get_string_member (k);
        }

        private static Json.Object? opt_object (Json.Object o, string k) {
            if (!o.has_member (k) || o.get_null_member (k)) return null;
            return o.get_object_member (k);
        }

        private static string pocket_title (string pocket) {
            switch (pocket) {
            case "security":  return _("security updates");
            case "updates":   return _("updates");
            case "backports": return _("backports");
            case "proposed":  return _("proposed (testing)");
            default:          return _("release");
            }
        }

        /*
         * The origin badge's text and tooltip for where a version comes from.
         * Ubuntu's own: its component, "universe". A PPA: "ppa:owner/name".
         */
        internal static void describe (Json.Object? s, out string origin, out string? detail) {
            origin = ORIGIN_LOCAL;
            detail = _("Not from any source");
            if (s == null) return;
            var kind = s.get_string_member_with_default ("kind", "other");
            var component = s.get_string_member_with_default ("component", "");
            var pocket = s.get_string_member_with_default ("pocket", "");
            var label = s.get_string_member_with_default ("label", "");
            var site = s.get_string_member_with_default ("site", "");
            switch (kind) {
            case "ubuntu":
                origin = component;
                detail = pocket == "release" ? _("Ubuntu %s").printf (component)
                                             : _("Ubuntu %s, %s").printf (component, pocket_title (pocket));
                break;
            case "ppa":
                var ppa = opt_string (s, "ppa") ?? s.get_string_member_with_default ("origin", "").replace ("LP-PPA-", "");
                origin = "ppa:" + ppa;
                detail = label != "" ? _("Launchpad PPA %s: %s").printf (ppa, label) : _("Launchpad PPA %s").printf (ppa);
                break;
            case "local":
                break;
            default:
                var named = s.get_string_member_with_default ("origin", "");
                origin = label != "" ? label : (named != "" ? named : site);
                detail = site != "" ? _("Repository %s").printf (site) : null;
                break;
            }
        }

        private Package package_from (Json.Object r) {
            var name = r.get_string_member ("name");
            var p = new Package (new PackageRef (id, name), SourceKind.SYSTEM, name);
            p.summary = r.get_string_member_with_default ("summary", "");
            p.installed_version = opt_string (r, "installed_version");
            p.available_version = opt_string (r, "available_version");
            bool upgradable = r.get_boolean_member_with_default ("upgradable", false);
            p.state = p.installed_version == null ? PackageState.AVAILABLE
                    : upgradable ? PackageState.UPDATABLE : PackageState.INSTALLED;
            p.installed_size = (uint64) int64.max (0, r.get_int_member_with_default ("installed_size", 0));
            p.download_size = (uint64) int64.max (0, r.get_int_member_with_default ("download_size", 0));
            p.is_auto_installed = r.get_boolean_member_with_default ("auto_installed", false);
            p.needs_reboot = r.get_boolean_member_with_default ("needs_reboot", false);
            p.launchable = opt_string (r, "launchable");
            if (r.get_boolean_member_with_default ("essential", false)) p.removal_block = RemovalBlock.BASE_SYSTEM;

            // Where it comes from. An update is shown by where the new version is.
            var from = opt_object (r, "available_from") ?? opt_object (r, "installed_from");
            string origin;
            string? detail;
            if (r.get_boolean_member_with_default ("is_local", false)) {
                p.is_local = true;
                describe (null, out origin, out detail);
            } else {
                describe (from, out origin, out detail);
            }
            p.origin = origin;
            p.origin_detail = detail;
            if (r.get_boolean_member_with_default ("snap_stub", false)) {
                p.origin_detail = (detail != null ? detail + ". " : "") + _("Only installs the Snap version.");
            }
            if (from != null && p.state == PackageState.UPDATABLE) {
                p.is_security = from.get_boolean_member_with_default ("security", false);
                if (from.get_string_member_with_default ("kind", "") == "ppa") {
                    var ppa = opt_string (from, "ppa");
                    if (ppa != null) p.update_group = "ppa:" + ppa;
                }
            }
            return p;
        }

        private GenericArray<Package> packages_from (Json.Node n) {
            var list = new GenericArray<Package> ();
            n.get_array ().foreach_element ((a, i, e) => list.add (package_from (e.get_object ())));
            return list;
        }

        public async GenericArray<Package> list_installed (Cancellable? cancellable = null) throws Error {
            return packages_from (yield query.call ("installed", {}, cancellable));
        }

        public async GenericArray<Package> list_updates (Cancellable? cancellable = null) throws Error {
            return packages_from (yield query.call ("updates", {}, cancellable));
        }

        public async GenericArray<Package> search (string query_text, Cancellable? cancellable = null) throws Error {
            return packages_from (yield query.call ("search", { query_text }, cancellable));
        }

        public async PackageDetails get_details (PackageRef pkg_ref, Cancellable? cancellable = null) throws Error {
            var node = yield query.call ("details", { pkg_ref.id }, cancellable);
            var o = node.get_object ();
            var d = new PackageDetails (package_from (o));
            d.description = o.get_string_member_with_default ("description", "");
            var home = o.get_string_member_with_default ("homepage", "");
            if (home != "") d.homepage = home;
            var maintainer = o.get_string_member_with_default ("maintainer", "");
            if (maintainer != "") d.packager = maintainer;
            string[] deps = {};
            var da = o.get_array_member ("depends");
            if (da != null) da.foreach_element ((a, i, n) => deps += n.get_string ());
            d.depends = deps;

            var version = d.package.available_version ?? d.package.installed_version;
            d.add_fact (FactKind.PACKAGE, "%s %s".printf (d.package.name, version ?? ""));
            var from = opt_object (o, "available_from") ?? opt_object (o, "installed_from");
            if (from != null) {
                var comp = from.get_string_member_with_default ("component", "");
                if (comp != "") d.add_fact (FactKind.COMPONENT, comp);
                if (from.get_string_member_with_default ("kind", "") == "ppa") {
                    d.add_fact (FactKind.REMOTE, d.package.origin ?? "");
                }
            }
            if (deps.length > 0) d.add_fact (FactKind.DEPENDENCIES, deps.length.to_string ());
            return d;
        }

        // ---- planning and doing ---------------------------------------------------------------

        public async Plan plan (PackageAction[] actions, Cancellable? cancellable = null) throws Error {
            string[] install = {}, upgrade = {}, remove = {};
            foreach (var a in actions) {
                switch (a.kind) {
                case ActionKind.INSTALL: install += a.pkg_ref.id; break;
                case ActionKind.UPGRADE: upgrade += a.pkg_ref.id; break;
                case ActionKind.REMOVE:  remove += a.pkg_ref.id; break;
                default:
                    throw new BackendError.UNSUPPORTED (_("Reinstalling is not supported yet"));
                }
            }
            string[] args = {};
            if (install.length > 0) { args += "--install"; foreach (var n in install) args += n; }
            if (upgrade.length > 0) { args += "--upgrade"; foreach (var n in upgrade) args += n; }
            if (remove.length > 0)  { args += "--remove";  foreach (var n in remove)  args += n; }

            var node = yield query.call ("plan", args, cancellable);
            var o = node.get_object ();
            var plan = new Plan (id);
            foreach (var a in actions) plan.requested.add (a);

            var ws = o.get_array_member ("warnings");
            if (ws != null) {
                ws.foreach_element ((arr, i, n) => {
                    var w = n.get_object ();
                    var wa = w.get_array_member ("args");
                    string[] wargs = {};
                    if (wa != null) wa.foreach_element ((x, j, e) => wargs += e.get_string ());
                    switch (w.get_string_member_with_default ("kind", "")) {
                    case "already_installed":       plan.warn (WarningKind.ALREADY_INSTALLED, wargs); break;
                    case "no_update":               plan.warn (WarningKind.NO_UPDATE, wargs); break;
                    case "not_installed":           plan.warn (WarningKind.NOT_INSTALLED, wargs); break;
                    case "dependency_unavailable":  plan.warn (WarningKind.DEPENDENCY_UNAVAILABLE, wargs); break;
                    default:                        plan.warn (WarningKind.NOT_INSTALLED, wargs); break;
                    }
                });
                // A package that doesn't exist at all is an error, not a note.
                for (uint i = 0; i < ws.get_length (); i++) {
                    var w = ws.get_object_element (i);
                    if (w.get_string_member_with_default ("kind", "") == "not_found") {
                        throw new BackendError.NOT_FOUND (_("No package named %s"), w.get_array_member ("args").get_string_element (0));
                    }
                }
            }
            if (o.get_int_member_with_default ("broken", 0) > 0) {
                throw new BackendError.CONFLICT ("%s", _("This change would leave packages with unmet dependencies."));
            }

            fill (plan.to_install, o, "to_install", plan, true);
            fill (plan.to_upgrade, o, "to_upgrade", plan, false);
            fill (plan.to_remove,  o, "to_remove", null, false);
            fill (plan.unneeded,   o, "unneeded", null, false);
            plan.download_size = (uint64) int64.max (0, o.get_int_member_with_default ("download_size", 0));
            plan.disk_delta = o.get_int_member_with_default ("disk_delta", 0);
            plan.needs_reboot = o.get_boolean_member_with_default ("needs_reboot", false);
            plan.needs_root = true;
            return plan;
        }

        /*
         * Adds the packages of one list of the answer, and notes the ones that don't come from
         * Ubuntu's own archive or carry licensing restrictions. A note is for what is new here:
         * a package from a PPA that is only being updated is already trusted.
         */
        private void fill (GenericArray<Package> into, Json.Object o, string key, Plan? note_on, bool is_new) {
            var arr = o.get_array_member (key);
            if (arr == null) return;
            arr.foreach_element ((a, i, e) => {
                var row = e.get_object ();
                var p = package_from (row);
                into.add (p);
                if (note_on == null) return;
                var from = opt_object (row, "available_from");
                if (from == null) return;
                switch (from.get_string_member_with_default ("kind", "")) {
                case "ppa":
                case "other":
                    note_on.warn (WarningKind.THIRD_PARTY_SOURCE, { p.name, p.origin ?? "" });
                    break;
                case "ubuntu":
                    var comp = from.get_string_member_with_default ("component", "");
                    if (is_new && (comp == "restricted" || comp == "multiverse")) {
                        note_on.warn (WarningKind.RESTRICTED_SOURCE, { p.name, comp });
                    }
                    break;
                }
            });
        }

        private static void names_into (Json.Builder b, string key, string[] names) {
            b.set_member_name (key).begin_array ();
            foreach (var n in names) b.add_string_value (n);
            b.end_array ();
        }

        private static string[] names_of (GenericArray<Package> list) {
            string[] r = {};
            foreach (var p in list) r += p.pkg_ref.id;
            return r;
        }

        public async void execute (Plan plan, ProgressSink sink, Cancellable? cancellable = null) throws Error {
            if (plan.is_empty ()) return;
            string[] install = {}, upgrade = {}, remove = {};
            foreach (var a in plan.requested) {
                switch (a.kind) {
                case ActionKind.INSTALL: install += a.pkg_ref.id; break;
                case ActionKind.UPGRADE: upgrade += a.pkg_ref.id; break;
                case ActionKind.REMOVE:  remove += a.pkg_ref.id; break;
                default: throw new BackendError.UNSUPPORTED (_("Reinstalling is not supported yet"));
                }
            }
            var b = new Json.Builder ();
            b.begin_object ();
            names_into (b, "install", install);
            names_into (b, "upgrade", upgrade);
            names_into (b, "remove", remove);
            // What the user confirmed. The helper stops if its own resolution differs.
            b.set_member_name ("expect").begin_object ();
            names_into (b, "install", names_of (plan.to_install));
            names_into (b, "upgrade", names_of (plan.to_upgrade));
            names_into (b, "remove", names_of (plan.to_remove));
            b.end_object ();
            b.end_object ();

            yield helper.run (b.get_root (), sink, cancellable);
            try {
                yield load (cancellable);
            } catch (Error e) {
                warning ("reloading after a change: %s", e.message);
            }
        }

        // ---- updates page ---------------------------------------------------------------------

        public UpdateGroupInfo[] update_groups () {
            var main_group = new UpdateGroupInfo (id, short_name ());
            main_group.source = source;
            UpdateGroupInfo[] groups = { main_group };
            var ppas = info != null && info.has_member ("ppas") ? info.get_array_member ("ppas") : null;
            if (ppas != null) {
                ppas.foreach_element ((a, i, n) => {
                    var ppa = n.get_object ().get_string_member ("id");
                    var g = new UpdateGroupInfo ("ppa:" + ppa, _("PPA %s").printf (ppa));
                    g.note = _("Software from a Launchpad PPA, not from Ubuntu.");
                    g.source = source;
                    groups += g;
                });
            }
            return groups;
        }

        // ---- sources (read only for now) --------------------------------------------------------

        public SourceFormInfo source_form () {
            var f = new SourceFormInfo ();
            f.list_title = _("Ubuntu repositories and PPAs");
            f.list_note = _("Shown as apt reads them. Change them in Software & Updates.");
            f.can_add = false;
            f.can_remove = false;
            f.can_reorder = false;
            return f;
        }

        public async GenericArray<PackageSource> list_sources (Cancellable? c = null) throws Error {
            var node = yield query.call ("sources", {}, c);
            string codename = "";
            if (info != null && info.has_member ("distro"))
                codename = info.get_object_member ("distro").get_string_member_with_default ("codename", "");
            var list = new GenericArray<PackageSource> ();
            node.get_array ().foreach_element ((a, i, e) => {
                var s = e.get_object ();
                var uri = s.get_string_member ("uri");
                var suite = s.get_string_member ("suite");
                string[] comps = {};
                s.get_array_member ("components").foreach_element ((x, j, n) => comps += n.get_string ());
                var ppa = opt_string (s, "ppa");
                var src = new PackageSource (id, "%s %s".printf (uri, suite), uri);
                src.title = ppa != null ? _("PPA %s").printf (ppa)
                                        : "%s: %s".printf (suite, string.joinv (", ", comps));
                // Only what apt itself found to be Ubuntu's archive counts: a third-party repository
                // can use the release's name as its suite too.
                src.essential = s.get_string_member_with_default ("kind", "") == "ubuntu"
                    && (suite == codename || suite == codename + "-updates" || suite == codename + "-security");
                list.add (src);
            });
            return list;
        }

        public async void add_source (string name, string url, ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("Changing sources isn't supported yet"));
        }
        public async void remove_source (string name, ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("Changing sources isn't supported yet"));
        }
        public async void set_source_enabled (string name, bool enabled, ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("Changing sources isn't supported yet"));
        }
        public async void set_source_priority (string name, int priority, ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("Changing sources isn't supported yet"));
        }
    }
}
