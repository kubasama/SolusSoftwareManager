/*
 * Snaps through snapd's REST API. snapd asks polkit itself for changes.
 * Updates come from find?select=refresh.
 */
namespace SolSM.Snap {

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

        public SnapdClient client { get; construct; }
        /* Where snaps are mounted, for icons. */
        public string snap_root { get; construct; }
        /* Where snaps keep their data: a folder made at first install and kept across updates. */
        public string data_root { get; construct; }
        /* Milliseconds between change polls. */
        public uint poll_ms = 300;
        /* How long snapd may be away during a change: it restarts when it updates itself. */
        public uint away_seconds = 90;

        private HashTable<string, Entry> entries = new HashTable<string, Entry> (str_hash, str_equal);
        /* Store info from searches and details, for plan and execute. */
        private HashTable<string, Json.Object> catalog = new HashTable<string, Json.Object> (str_hash, str_equal);

        public SnapBackend (string? socket = null, string snap_root = "/snap", string data_root = "/var/snap") {
            Object (client: new SnapdClient (socket ?? Environment.get_variable ("SOL_SM_SNAPD_SOCKET") ?? "/run/snapd.socket"),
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
            // Only this list has what snapd kept from the store at the install, such as the icon's address.
            try {
                var active = yield client.get_json ("/v2/snaps", c);
                active.array ().foreach_element ((a, i, node) => {
                    var o = node.get_object ();
                    var e = fresh.lookup (o.get_string_member_with_default ("name", ""));
                    if (e != null && e.local != null) e.local = o;
                });
            } catch (Error err) {
                debug ("snap: reading the active snaps: %s", err.message);
            }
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

        /* The icon in the store's reply, only over https. */
        private static string? store_icon (Json.Object? store) {
            if (store == null || !store.has_member ("media")) return null;
            foreach (var m in JsonUtil.objects (store, "media"))
                if (str (m, "type") == "icon" && str (m, "url").has_prefix ("https://")) return str (m, "url");
            return null;
        }

        /* An installed snap's icon file: the one snapd names, else one in the snap. */
        private string? local_icon (string name, Json.Object local) {
            var named = str (local, "icon");
            if (named.has_prefix ("/") && FileUtils.test (named, FileTest.IS_REGULAR)) return named;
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
                pkg.icon_path = local_icon (e.name, e.local);
                pkg.icon_url = store_icon (store);
                if (pkg.icon_url == null) pkg.icon_url = store_icon (e.local);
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
                pkg.icon_url = store_icon (store);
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

        public async Plan plan (PackageAction[] actions_in, Cancellable? c = null) throws Error {
            PackageAction[] actions = actions_in;   // async methods don't copy array parameters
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
            if (plan.to_remove.length > 0) {
                var progress = new ChangeProgress (sink, true, plan.to_remove);
                progress.parts = (int) plan.to_remove.length;
                foreach (var p in plan.to_remove) {
                    yield change (p, "remove", null, progress, sink, c);
                    progress.part++;
                }
                if (progress.parts > 1) sink.set_counts (progress.parts, progress.parts);
            }
            if (plan.to_install.length + plan.to_upgrade.length > 0) {
                var both = new GenericArray<Package> ();
                foreach (var p in plan.to_install) both.add (p);
                foreach (var p in plan.to_upgrade) both.add (p);
                var progress = new ChangeProgress (sink, false, both);
                progress.parts = (int) plan.to_install.length + (plan.to_upgrade.length > 0 ? 1 : 0);
                foreach (var p in plan.to_install) {
                    if (!catalog.contains (p.pkg_ref.id)) yield get_details (p.pkg_ref, c);
                    bool classic = str (catalog.lookup (p.pkg_ref.id), "confinement") == "classic";
                    yield change (p, "install", classic ? "classic" : null, progress, sink, c);
                    progress.part++;
                }
                if (plan.to_upgrade.length == 1) yield change (plan.to_upgrade[0], "refresh", null, progress, sink, c);
                else if (plan.to_upgrade.length > 1) yield refresh_together (plan.to_upgrade, progress, sink, c);
            }
            yield load (c);
        }

        /*
         * Several updates as one change: one password, downloads side by side, and
         * one that fails doesn't stop the others. But snapd refuses the whole
         * request if one of them can't be updated now (its app is running). Then
         * each is updated alone, and what failed is reported at the end.
         */
        private async void refresh_together (GenericArray<Package> list, ChangeProgress progress, ProgressSink sink,
                                             Cancellable? c) throws Error {
            var body = new Json.Object ();
            body.set_string_member ("action", "refresh");
            var snaps = new Json.Array ();
            string[] ids = {};
            foreach (var p in list) { snaps.add_string_element (p.pkg_ref.id); ids += p.pkg_ref.id; }
            body.set_array_member ("snaps", snaps);
            sink.log_line ("snap refresh " + string.joinv (" ", ids));
            string? started = null;
            try {
                started = (yield client.post ("/v2/snaps", body, c)).change;
            } catch (BackendError.FAILED e) {
                sink.log_line (e.message);
            }
            if (started != null) {
                yield follow (started, progress, c);
                return;
            }

            progress.parts += (int) list.length - 1;
            string[] problems = {};
            foreach (var p in list) {
                try {
                    yield change (p, "refresh", null, progress, sink, c);
                } catch (BackendError.FAILED e) {
                    sink.log_line ("[error] " + e.message);
                    problems += e.message;
                }
                progress.part++;
            }
            if (problems.length > 0) throw new BackendError.FAILED ("%s", string.joinv ("\n", problems));
        }

        private async void change (Package p, string action, string? flag, ChangeProgress progress, ProgressSink sink,
                                   Cancellable? c, string? revision = null) throws Error {
            var body = new Json.Object ();
            body.set_string_member ("action", action);
            if (flag == "classic") body.set_boolean_member ("classic", true);
            if (revision != null) body.set_string_member ("revision", revision);
            sink.set_current_item (p.name);
            sink.log_line ("snap %s %s%s".printf (action, p.pkg_ref.id, revision != null ? " (revision " + revision + ")" : ""));
            var r = yield client.post ("/v2/snaps/" + Uri.escape_string (p.pkg_ref.id, null, true), body, c);
            if (r.change == null) throw new BackendError.FAILED ("snapd did not start a change");
            yield follow (r.change, progress, c);
        }

        /* The same steps as Flatpak and eopkg; see ChangeProgress. */
        public override PlanStep[] plan_steps (Plan plan) {
            PlanStep[] r = {};
            if (plan.to_remove.length > 0) r += new PlanStep (Phase.REMOVING);
            if (plan.to_install.length + plan.to_upgrade.length > 0) {
                r += new PlanStep (Phase.DOWNLOADING);
                r += new PlanStep (Phase.INSTALLING);
            }
            return r;
        }

        /* Polls a change until it's done. */
        private async void follow (string change_id, ChangeProgress progress, Cancellable? c) throws Error {
            int64 last_answer = get_monotonic_time ();
            while (true) {
                Reply r;
                try {
                    r = yield client.get_json ("/v2/changes/" + change_id, c);
                    last_answer = get_monotonic_time ();
                } catch (Error e) {
                    // The change goes on in snapd, also over a restart.
                    if (e is IOError.CANCELLED || e is BackendError.NOT_FOUND || e is BackendError.NOT_AUTHORIZED
                        || get_monotonic_time () - last_answer > (int64) away_seconds * 1000000) throw e;
                    debug ("snap: change %s: %s", change_id, e.message);
                    Timeout.add (uint.max (poll_ms, 10) * 3, follow.callback);
                    yield;
                    continue;
                }
                var o = r.object ();
                progress.update (change_id, o);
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

        /* Removes old revisions, one change each. */
        internal async void remove_revisions (GenericArray<Json.Object> list, ProgressSink sink, Cancellable? c) throws Error {
            if (list.length == 0) return;
            var progress = new ChangeProgress (sink, true, new GenericArray<Package> ());
            progress.parts = (int) list.length;
            foreach (var rev in list) {
                var name = str (rev, "name");
                var p = new Package (new PackageRef (id, name), source, name);
                yield change (p, "remove", null, progress, sink, c, str (rev, "revision"));
                progress.part++;
            }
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
            yield be.remove_revisions (be.old_revisions (), sink, c);
            yield be.load (c);
        }
    }
}
