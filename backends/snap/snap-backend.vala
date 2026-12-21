/*
 * Snaps through snapd's REST API. snapd asks polkit itself for changes.
 * Updates come from find?select=refresh.
 */
namespace SolusSM.Snap {

    internal class Entry {
        public string name;
        public Json.Object? local = null;   // /v2/snaps
        public Json.Object? store = null;   // /v2/find
        public Json.Object? newer = null;   // find?select=refresh
        public GenericArray<Json.Object> old_revisions = new GenericArray<Json.Object> ();
    }

    public class SnapBackend : Object, Backend, MaintenanceProvider {
        public string     id           { get { return "snap"; } }
        public string     display_name { get { return "Snap"; } }
        public SourceKind source       { get { return SourceKind.SNAP; } }

        public SourceOption[] source_options () {
            var o = new SourceOption (id, display_name);
            o.summary = _("Apps from the Snap Store.");
            o.badge_label = "snap";
            o.rank = 30;
            o.color = "#82bea0";
            return { o };
        }
        /* One change at a time keeps the progress readable. */
        public bool       exclusive    { get { return true; } }

        public SnapdClient client { get; construct; }
        /* Where snaps are mounted, for icons. */
        public string snap_root { get; construct; }
        /* Where snaps keep their data: a folder made at first install and kept across updates. */
        public string data_root { get; construct; }
        /* Milliseconds between change polls. */
        public uint poll_ms = 300;

        private HashTable<string, Entry> entries = new HashTable<string, Entry> (str_hash, str_equal);
        /* Store info from searches and details, for plan and execute. */
        private HashTable<string, Json.Object> catalog = new HashTable<string, Json.Object> (str_hash, str_equal);

        public SnapBackend (string? socket = null, string snap_root = "/snap", string data_root = "/var/snap") {
            Object (client: new SnapdClient (socket ?? Environment.get_variable ("SOLUS_SM_SNAPD_SOCKET") ?? "/run/snapd.socket"),
                    snap_root: snap_root, data_root: data_root);
        }

        public bool is_available () {
            return client.exists ();
        }

        private Entry entry (HashTable<string, Entry> t, string name) {
            var e = t.lookup (name);
            if (e == null) {
                e = new Entry ();
                e.name = name;
                t.insert (name, e);
            }
            return e;
        }

        public async void load (Cancellable? c = null) throws Error {
            var fresh = new HashTable<string, Entry> (str_hash, str_equal);
            // All revisions, including disabled old ones for maintenance.
            var r = yield client.get_json ("/v2/snaps?select=all", c);
            r.array ().foreach_element ((a, i, node) => {
                var o = node.get_object ();
                var e = entry (fresh, o.get_string_member_with_default ("name", ""));
                if (o.get_string_member_with_default ("status", "active") == "active") e.local = o;
                else e.old_revisions.add (o);
            });
            // The store may be unreachable. Installed snaps still show.
            try {
                var u = yield client.get_json ("/v2/find?select=refresh", c);
                u.array ().foreach_element ((a, i, node) => {
                    var o = node.get_object ();
                    var e = fresh.lookup (o.get_string_member_with_default ("name", ""));
                    if (e != null && e.local != null) e.newer = o;
                });
            } catch (Error err) {
                debug ("snap: checking for updates: %s", err.message);
            }
            lock (entries) { entries = fresh; }
            // Store info is fetched again by searches and details pages; don't keep it forever.
            catalog.remove_all ();
        }

        /* snapd keeps its store data current itself. */
        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            sink.log_line ("Snap: asking the store for newer revisions");
        }

        public bool can_refresh_silently () { return true; }

        /* JSON -> Package */

        private static string str (Json.Object? o, string member, string fallback = "") {
            return JsonUtil.str (o, member, fallback);
        }

        private static uint64 num (Json.Object? o, string member) {
            return JsonUtil.num (o, member);
        }

        private string? local_icon (string name) {
            foreach (var f in new string[] { "icon.png", "icon.svg", name + ".png", name + ".svg" }) {
                var p = Path.build_filename (snap_root, name, "current", "meta", "gui", f);
                if (FileUtils.test (p, FileTest.EXISTS)) return p;
            }
            return null;
        }

        /* When the snap's data folder was made, which is its first install; else the current
         * revision's install, where the file system keeps no creation times. */
        private int64 first_installed (string name, int64 fallback) {
            try {
                var info = File.new_for_path (Path.build_filename (data_root, name))
                    .query_info (FileAttribute.TIME_CREATED, FileQueryInfoFlags.NONE);
                if (info.has_attribute (FileAttribute.TIME_CREATED))
                    return (int64) info.get_attribute_uint64 (FileAttribute.TIME_CREATED);
            } catch (Error err) {
            }
            return fallback;
        }

        /* The store title, or else the snap name. */
        private Package to_package (Entry e, Json.Object? catalog = null) {
            var info = e.local ?? catalog ?? e.store;
            var store = e.newer ?? catalog ?? e.store;
            var pkg = new Package (new PackageRef (id, e.name), source, e.name);
            pkg.source_key = id;
            var title = str (info, "title");
            if (title == "" && store != null) title = str (store, "title");
            pkg.name = title != "" ? title : e.name;
            pkg.summary = str (info, "summary", str (store, "summary"));
            pkg.appstream_id = e.name;
            pkg.launchable = "%s_%s.desktop".printf (e.name, e.name);   // snapd's name for a snap's main app
            var publisher = info != null && info.has_member ("publisher") ? info.get_object_member ("publisher") : null;
            string pub = publisher != null ? publisher.get_string_member_with_default ("display-name", "") : "";
            pkg.origin = pub != "" ? "Snap Store · " + pub : "Snap Store";
            if (e.local != null) {
                pkg.installed_version = str (e.local, "version");
                pkg.installed_size = num (e.local, "installed-size");
                // snapd only knows when the current revision was installed: the last update.
                var when = new DateTime.from_iso8601 (str (e.local, "install-date"), new TimeZone.utc ());
                if (when != null) pkg.updated_at = when.to_unix ();
                pkg.installed_at = first_installed (e.name, pkg.updated_at);
                pkg.icon_path = local_icon (e.name);
                if (e.newer != null) {
                    pkg.state = PackageState.UPDATABLE;
                    pkg.available_version = str (e.newer, "version");
                    pkg.available_build = str (e.newer, "revision");
                    pkg.download_size = num (e.newer, "download-size");
                } else {
                    pkg.state = PackageState.INSTALLED;
                }
            } else {
                pkg.state = PackageState.AVAILABLE;
                pkg.available_version = str (store, "version");
                pkg.download_size = num (store, "download-size");
            }
            return pkg;
        }

        /* Reads */

        public async GenericArray<Package> list_installed (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            lock (entries) { foreach (var e in entries.get_values ()) if (e.local != null) r.add (to_package (e)); }
            return r;
        }

        public async GenericArray<Package> list_updates (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            lock (entries) { foreach (var e in entries.get_values ()) if (e.local != null && e.newer != null) r.add (to_package (e)); }
            return r;
        }

        public async GenericArray<Package> search (string query, Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            var q = query.strip ();
            if (q == "") return r;
            Reply reply;
            try {
                reply = yield client.get_json ("/v2/find?q=" + Uri.escape_string (q, null, true), c);
            } catch (BackendError.NOT_FOUND e) {
                return r;   // snapd reports "no snaps found" as an error
            }
            reply.array ().foreach_element ((a, i, node) => {
                var o = node.get_object ();
                var name = o.get_string_member_with_default ("name", "");
                if (o.get_string_member_with_default ("type", "app") != "app") return;
                Entry? e;
                lock (entries) { e = entries.lookup (name); }
                if (e == null) { e = new Entry (); e.name = name; }
                e.store = o;
                catalog.insert (name, o);
                r.add (to_package (e, o));
            });
            return r;
        }

        public async PackageDetails get_details (PackageRef r, Cancellable? c = null) throws Error {
            Entry? e;
            lock (entries) { e = entries.lookup (r.id); }
            if (e == null) { e = new Entry (); e.name = r.id; }
            Json.Object? cat = e.store;
            try {
                var reply = yield client.get_json ("/v2/find?name=" + Uri.escape_string (r.id, null, true), c);
                var arr = reply.array ();
                if (arr.get_length () > 0) cat = arr.get_object_element (0);
            } catch (Error err) {
                if (e.local == null) throw err;
            }
            e.store = cat;
            if (cat != null) catalog.insert (r.id, cat);
            var pkg = to_package (e, cat);
            var d = new PackageDetails (pkg);
            var src = cat ?? e.local;
            d.description = str (src, "description", str (e.local, "description"));
            d.license = str (src, "license");
            var web = str (src, "website");
            if (web == "") web = str (src, "contact");
            if (web.has_prefix ("http")) d.homepage = web;
            var publisher = src != null && src.has_member ("publisher") ? src.get_object_member ("publisher") : null;
            if (publisher != null) {
                var name = publisher.get_string_member_with_default ("display-name", "");
                var val = publisher.get_string_member_with_default ("validation", "");
                if (val == "verified" || val == "starred") name += " ✓";
                d.developer = name;
            }
            string[] shots = {};
            if (src != null && src.has_member ("media")) {
                src.get_array_member ("media").foreach_element ((a, i, node) => {
                    var m = node.get_object ();
                    if (m.get_string_member_with_default ("type", "") == "screenshot")
                        shots += m.get_string_member_with_default ("url", "");
                });
            }
            d.screenshots = shots;
            var conf = str (src, "confinement", str (e.local, "confinement"));
            if (conf != "") d.add_fact (FactKind.CONFINEMENT, conf);
            var chan = str (e.local, "tracking-channel", str (src, "channel"));
            if (chan != "") d.add_fact (FactKind.CHANNEL, chan);
            var rev = str (e.local, "revision");
            if (rev != "") d.add_fact (FactKind.REVISION, rev);
            return d;
        }

        /* Plan and execute */

        public async Plan plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            var plan = new Plan (id);
            plan.needs_root = false;
            foreach (var a in actions) {
                plan.requested.add (a);
                Entry? e;
                lock (entries) { e = entries.lookup (a.pkg_ref.id); }
                Package p;
                var cat = catalog.lookup (a.pkg_ref.id);
                if (e != null) p = to_package (e);
                else if (cat != null) {
                    var tmp = new Entry ();
                    tmp.name = a.pkg_ref.id;
                    p = to_package (tmp, cat);
                } else {
                    var d = yield get_details (a.pkg_ref, c);
                    p = d.package;
                }
                switch (a.kind) {
                case ActionKind.INSTALL:
                    plan.to_install.add (p);
                    plan.download_size += p.download_size;
                    break;
                case ActionKind.REMOVE:
                    plan.to_remove.add (p);
                    plan.disk_delta -= (int64) p.installed_size;
                    break;
                default:
                    plan.to_upgrade.add (p);
                    plan.download_size += p.download_size;
                    break;
                }
                var conf = str (catalog.lookup (a.pkg_ref.id) ?? (e != null ? e.local : null), "confinement");
                if (a.kind == ActionKind.INSTALL && conf == "classic")
                    plan.warn (WarningKind.FULL_SYSTEM_ACCESS, { p.name });
            }
            return plan;
        }

        public async void execute (Plan plan, ProgressSink sink, Cancellable? c = null) throws Error {
            foreach (var p in plan.to_remove) yield change (p, "remove", null, sink, c);
            foreach (var p in plan.to_install) {
                if (!catalog.contains (p.pkg_ref.id)) yield get_details (p.pkg_ref, c);
                bool classic = str (catalog.lookup (p.pkg_ref.id), "confinement") == "classic";
                yield change (p, "install", classic ? "classic" : null, sink, c);
            }
            foreach (var p in plan.to_upgrade) yield change (p, "refresh", null, sink, c);
            yield load (c);
        }

        private async void change (Package p, string action, string? flag, ProgressSink sink, Cancellable? c,
                                   string? revision = null) throws Error {
            var body = new Json.Object ();
            body.set_string_member ("action", action);
            if (flag == "classic") body.set_boolean_member ("classic", true);
            if (revision != null) body.set_string_member ("revision", revision);
            sink.set_phase (action == "remove" ? Phase.REMOVING : Phase.INSTALLING);
            sink.set_current_item ("%s %s".printf (action, p.name));
            sink.log_line ("snap %s %s%s".printf (action, p.pkg_ref.id, revision != null ? " (revision " + revision + ")" : ""));
            var r = yield client.post ("/v2/snaps/" + Uri.escape_string (p.pkg_ref.id, null, true), body, c);
            if (r.change == null) throw new BackendError.FAILED ("snapd did not start a change");
            yield follow (r.change, p, sink, c);
        }

        /* One step per kind of change; see follow (). */
        public override PlanStep[] plan_steps (Plan plan) {
            PlanStep[] r = {};
            if (plan.to_remove.length > 0) r += new PlanStep (Phase.REMOVING);
            if (plan.to_install.length + plan.to_upgrade.length > 0) r += new PlanStep (Phase.INSTALLING);
            return r;
        }

        /* The snap a task's summary names ('Download snap "core24" ...'), by the package's name if it is the package. */
        private static string snap_in (string summary, Package p) {
            int a = summary.index_of ("\"");
            int b = a >= 0 ? summary.index_of ("\"", a + 1) : -1;
            if (b <= a + 1) return p.name;
            var snap = summary.substring (a + 1, b - a - 1);
            return snap == p.pkg_ref.id ? p.name : snap;
        }

        /*
         * Polls a change until it's done and reports its tasks. A change is one
         * step (Installing or Removing): snapd interleaves downloads and setup
         * tasks, also of the snaps it pulls in (core24, snapd), so its tasks are
         * shown on the item line, not as steps. Each task is logged once.
         */
        private async void follow (string change_id, Package p, ProgressSink sink, Cancellable? c) throws Error {
            var logged = new HashTable<string, bool> (str_hash, str_equal);
            var downloading = new HashTable<string, bool> (str_hash, str_equal);
            while (true) {
                var r = yield client.get_json ("/v2/changes/" + change_id, c);
                var o = r.object ();
                int64 done_sum = 0, total_sum = 0;
                string? doing = null, doing_download = null;
                if (o.has_member ("tasks")) {
                    var tasks = o.get_array_member ("tasks");
                    for (uint i = 0; i < tasks.get_length (); i++) {
                        var t = tasks.get_object_element (i);
                        var id = t.get_string_member_with_default ("id", i.to_string ());
                        var status = t.get_string_member_with_default ("status", "");
                        var summary = t.get_string_member_with_default ("summary", "");
                        int64 done = 0, total = 1;
                        if (t.has_member ("progress")) {
                            var pr = t.get_object_member ("progress");
                            done = pr.get_int_member_with_default ("done", 0);
                            total = int64.max (1, pr.get_int_member_with_default ("total", 1));
                        }
                        if (status == "Done") done = total;
                        done_sum += done * 100 / total;
                        total_sum += 100;

                        if ((status == "Doing" || status == "Done") && !logged.contains (id)) {
                            logged.insert (id, true);
                            sink.log_line (summary);
                        }
                        bool download = t.get_string_member_with_default ("kind", "") == "download-snap"
                                        || summary.has_prefix ("Download");
                        if (download && total > 1) {
                            var name = snap_in (summary, p);
                            if (status == "Doing") {
                                if (!downloading.contains (id)) {
                                    downloading.insert (id, true);
                                    sink.item_started (name, total);
                                }
                                sink.item_progress (name, done);
                                if (doing_download == null)
                                    doing_download = "%s  %s".printf (name, _("%s of %s").printf (format_size (done), format_size (total)));
                            } else if (status == "Done" && downloading.contains (id) && downloading.lookup (id)) {
                                downloading.insert (id, false);
                                sink.item_finished (name);
                            }
                        }
                        if (status == "Doing" && doing == null) doing = summary;
                    }
                }
                var item = doing_download ?? doing;
                if (item != null) sink.set_current_item (item);
                if (total_sum > 0) sink.set_progress ((double) done_sum / total_sum);
                if (o.get_boolean_member_with_default ("ready", false)) {
                    var status = o.get_string_member_with_default ("status", "");
                    var err = o.get_string_member_with_default ("err", "");
                    if (status != "Done") {
                        if ("cancelled" in err.down () || "not authorized" in err.down ())
                            throw new BackendError.NOT_AUTHORIZED ("%s", err);
                        throw new BackendError.FAILED ("%s", err != "" ? err : "snap change " + status);
                    }
                    return;
                }
                Timeout.add (poll_ms, follow.callback);
                yield;
            }
        }

        /* Maintenance */

        public MaintenanceTask[] get_maintenance_tasks () {
            return { new OldRevisionsTask (this) };
        }

        internal GenericArray<Json.Object> old_revisions () {
            var r = new GenericArray<Json.Object> ();
            lock (entries) { foreach (var e in entries.get_values ()) foreach (var o in e.old_revisions) r.add (o); }
            return r;
        }

        internal async void remove_revision (Json.Object rev, ProgressSink sink, Cancellable? c) throws Error {
            var name = str (rev, "name");
            var p = new Package (new PackageRef (id, name), source, name);
            p.source_key = id;
            yield change (p, "remove", null, sink, c, str (rev, "revision"));
        }

        internal static string revision_label (Json.Object o) {
            return _("%s %s (revision %s)").printf (str (o, "name"), str (o, "version"), str (o, "revision"));
        }

        internal static uint64 revision_size (Json.Object o) { return num (o, "installed-size"); }
    }

    /* Old revisions snapd keeps of every snap. */
    public class OldRevisionsTask : Object, MaintenanceTask {
        private SnapBackend be;
        public OldRevisionsTask (SnapBackend be) { this.be = be; }

        public string     id          { get { return "snap.old-revisions"; } }
        public string     title       { get { return _("Remove old Snap revisions"); } }
        public string     description { get { return _("Earlier versions kept for rolling back."); } }
        public TaskImpact impact      { get { return TaskImpact.SAFE; } }
        public TaskCategory category  { get { return TaskCategory.FREE_SPACE; } }
        public bool       needs_root  { get { return false; } }

        public async TaskEstimate estimate (Cancellable? c = null) throws Error {
            var est = new TaskEstimate ();
            string[] items = {};
            uint64 size = 0;
            foreach (var o in be.old_revisions ()) {
                items += SnapBackend.revision_label (o);
                size += SnapBackend.revision_size (o);
            }
            est.items = items;
            est.reclaimable_bytes = size;
            est.summary = items.length == 0 ? _("None found") : ngettext ("%d old revision", "%d old revisions", items.length).printf (items.length);
            return est;
        }

        public async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            foreach (var o in be.old_revisions ()) yield be.remove_revision (o, sink, c);
            yield be.load (c);
        }
    }
}
