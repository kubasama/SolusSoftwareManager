/*
 * What the Updates page shows and what "Update" sends. No GTK, so it can be
 * tested. Groups come from Backend.update_groups ().
 *   all_or_nothing  everything is updated together (eopkg)
 *   companions      runtimes that are updated along with their apps (Flatpak)
 */
namespace SolSM.App {

    public enum CheckState { NONE, SOME, ALL }

    public class UpdateGroup : Object {
        public string id { get; construct; }
        public string title { get; construct; }
        public string subtitle { get; set; default = ""; }
        /* Everything is updated together. */
        public bool all_or_none { get; construct; }
        public SourceKind source { get; set; default = SourceKind.OTHER; }

        public GenericArray<Package> items = new GenericArray<Package> ();
        /* Flatpak runtimes, updated along with their apps. */
        public GenericArray<Package> companions = new GenericArray<Package> ();

        private HashTable<Package, bool> chosen = new HashTable<Package, bool> (direct_hash, direct_equal);
        /* If there are only companions, the group checkbox decides. */
        private bool companions_alone = true;

        public signal void changed ();

        public UpdateGroup (string id, string title, bool all_or_none = false) {
            Object (id: id, title: title, all_or_none: all_or_none);
        }

        public void add_item (Package p) {
            items.add (p);
            chosen.insert (p, true);
        }

        public bool is_selected (Package p) {
            if (all_or_none) return state () == CheckState.ALL;
            return chosen.lookup (p);
        }

        public void set_selected (Package p, bool v) {
            if (all_or_none) { set_all (v); return; }
            if (!chosen.contains (p) || chosen.lookup (p) == v) return;
            chosen.insert (p, v);
            changed ();
        }

        public void set_all (bool v) {
            foreach (var p in items) chosen.insert (p, v);
            companions_alone = v;
            changed ();
        }

        public CheckState state () {
            if (items.length == 0) return companions.length > 0 && companions_alone ? CheckState.ALL : CheckState.NONE;
            int n = 0;
            foreach (var p in items) if (chosen.lookup (p)) n++;
            if (n == 0) return CheckState.NONE;
            return n == items.length ? CheckState.ALL : CheckState.SOME;
        }

        /* What "Update" sends for this group. */
        public GenericArray<Package> selected_packages () {
            var r = new GenericArray<Package> ();
            bool any = false;
            foreach (var p in items) if (chosen.lookup (p)) { r.add (p); any = true; }
            if (any || (items.length == 0 && companions_alone))
                foreach (var c in companions) r.add (c);
            return r;
        }

        /* The count for the sidebar. */
        public int count () {
            return (int) items.length + (items.length == 0 && companions.length > 0 ? 1 : 0);
        }

        /* Like count (), for the selection. */
        public int selected_count () {
            int n = 0;
            foreach (var p in items) if (chosen.lookup (p)) n++;
            if (items.length == 0 && companions.length > 0 && companions_alone) n++;
            return n;
        }

        /* "org.kde.Platform/x86_64/6.9" from "system:runtime/org.kde.Platform/x86_64/6.9". */
        public static string runtime_key (Package runtime) {
            var id = Scope.strip_package (runtime.pkg_ref.id);
            if (id.has_prefix ("runtime/")) id = id.substring (8);
            return id;
        }

        private static string key_name (string key) {
            var i = key.index_of ("/");
            return i < 0 ? key : key.substring (0, i);
        }

        private static string key_branch (string key) {
            var i = key.last_index_of ("/");
            return i < 0 ? "" : key.substring (i + 1);
        }

        /* The app's runtime, the runtime's extensions on the same branch and the app's own extensions. */
        public GenericArray<Package> companions_for (Package app) {
            var r = new GenericArray<Package> ();
            string? rt = app.runtime;
            string rt_name = rt != null ? key_name (rt) : "";
            string rt_branch = rt != null ? key_branch (rt) : "";
            string app_id = app.appstream_id ?? "";
            foreach (var c in companions) {
                var k = runtime_key (c);
                var n = key_name (k);
                bool mine = false;
                if (rt != null && k == rt) mine = true;
                else if (rt_name != "" && n.has_prefix (rt_name + ".") && key_branch (k) == rt_branch) mine = true;
                else if (app_id != "" && n.has_prefix (app_id + ".")) mine = true;
                if (mine) r.add (c);
            }
            return r;
        }

        /* Companions that no listed app uses. */
        public GenericArray<Package> unclaimed_companions () {
            var claimed = new HashTable<Package, bool> (direct_hash, direct_equal);
            foreach (var a in items) foreach (var c in companions_for (a)) claimed.insert (c, true);
            var r = new GenericArray<Package> ();
            foreach (var c in companions) if (!claimed.contains (c)) r.add (c);
            return r;
        }
    }

    public class UpdateModel : Object {
        public GenericArray<UpdateGroup> groups = new GenericArray<UpdateGroup> ();
        public signal void changed ();

        public UpdateModel (GenericArray<Package> updates, UpdateGroupInfo[] infos) {
            var by_id = new HashTable<string, UpdateGroup> (str_hash, str_equal);
            var order = new GenericArray<UpdateGroup> ();
            foreach (var info in infos) {
                var g = new UpdateGroup (info.id, info.title, info.all_or_nothing);
                g.subtitle = info.note;
                g.source = info.source;
                by_id.insert (info.id, g);
                order.add (g);
            }
            var other = new UpdateGroup ("other", _("Other"));
            order.add (other);

            var sorted = new GenericArray<Package> ();
            foreach (var u in updates) sorted.add (u);
            sorted.sort ((a, b) => strcmp (a.name.down (), b.name.down ()));
            foreach (var u in sorted) {
                var g = by_id.lookup (u.update_group ?? u.pkg_ref.backend_id) ?? other;
                if (u.is_runtime) g.companions.add (u);
                else g.add_item (u);
            }
            foreach (var g in order) {
                if (g.items.length + g.companions.length == 0) continue;
                groups.add (g);
                g.changed.connect (() => changed ());
            }
        }

        /* Whether these are the updates a provider's notes are about. */
        public bool wants_notes (NotesProvider n, BackendRegistry registry) {
            switch (n.timing ()) {
            case NotesTiming.WITH_SYSTEM_UPDATES:
                foreach (var b in registry.get_backends ()) if (b.source == SourceKind.SYSTEM && group (b.id) != null) return true;
                return false;
            case NotesTiming.WITH_UPDATES_OF:
                foreach (var id in n.updates_of ()) if (group (id) != null) return true;
                return false;
            default:
                return true;
            }
        }

        public UpdateGroup? group (string id) {
            foreach (var g in groups) if (g.id == id) return g;
            return null;
        }

        public void set_all (bool v) {
            foreach (var g in groups) g.set_all (v);
        }

        public GenericArray<Package> selected_packages () {
            var r = new GenericArray<Package> ();
            foreach (var g in groups) foreach (var p in g.selected_packages ()) r.add (p);
            return r;
        }

        public bool all_selected () {
            foreach (var g in groups) if (g.state () != CheckState.ALL) return false;
            return true;
        }

        public int count () {
            int n = 0;
            foreach (var g in groups) n += g.count ();
            return n;
        }

        public int selected_count () {
            int n = 0;
            foreach (var g in groups) n += g.selected_count ();
            return n;
        }
    }
}
