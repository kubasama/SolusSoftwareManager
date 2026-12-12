/*
 * Preferences in ~/.config/solus-sm/settings.ini. No GSettings schema, so
 * the app also runs from the build folder.
 */
namespace SolusSM.App {

    public class Settings : Object {
        public bool check_on_start { get; set; default = true; }

        /* Install uses the first of these that has the app. */
        public const string[] ORDERABLE = { "solus", "local", "flatpak", "snap", "third" };
        private string[] order = { "solus", "local", "flatpak", "snap", "third" };
        public signal void source_order_changed ();

        public string[] source_order () { return order; }

        public void set_source_order (string[] o) {
            order = o;
            save ();
            source_order_changed ();
        }
        /* The forum's weekly sync post on the Updates page. */
        public bool show_sync_notes { get; set; default = true; }
        /* Background checks by solus-sm-notifier, and how often in hours. */
        public bool background_check { get; set; default = true; }
        public int check_every_hours { get; set; default = 6; }
        /* Notify when the background check finds new updates. */
        public bool notify_updates { get; set; default = true; }
        /* Unix time of the last successful check. */
        public int64 last_check { get; set; default = 0; }

        /* Local builds (packages from no repository) in Browse and Installed. */
        public bool show_local_builds { get; set; default = true; }

        /* Disabled backends, by id. */
        private GenericSet<string> disabled = new GenericSet<string> (str_hash, str_equal);
        public signal void backends_changed ();

        public bool backend_enabled (string id) { return !disabled.contains (id); }

        public void set_backend_enabled (string id, bool on) {
            if (on == !disabled.contains (id)) return;
            if (on) disabled.remove (id); else disabled.add (id);
            save ();
            backends_changed ();
        }

        /* Enabled Browse catalogs, e.g. "3rd-party". */
        private GenericSet<string> catalogs = new GenericSet<string> (str_hash, str_equal);
        public signal void catalogs_changed ();

        public bool catalog_enabled (string id) { return catalogs.contains (id); }

        public void set_catalog_enabled (string id, bool on) {
            if (on == catalogs.contains (id)) return;
            if (on) catalogs.add (id); else catalogs.remove (id);
            save ();
            catalogs_changed ();
        }

        /* Disables backends in the registry. Call before loading so they're never read. */
        public void apply_backends (BackendRegistry registry) {
            foreach (var b in registry.get_backends (true))
                if (!backend_enabled (b.id)) registry.set_enabled.begin (b.id, false);   // returns at once
        }

        /* Tells every backend which of its catalogs are enabled. */
        public void apply_catalogs (BackendRegistry registry) {
            foreach (var b in registry.get_backends (true))
                foreach (var c in b.optional_catalogs ()) b.set_catalog_enabled (c.id, catalog_enabled (c.id));
        }

        /* Badge color per kind of source as "#rrggbb", "" for the theme's gray. */
        public const string[] COLOR_KINDS = { "solus", "flatpak", "snap", "third", "local" };
        private HashTable<string, string> colors = new HashTable<string, string> (str_hash, str_equal);
        public signal void colors_changed ();

        public static string default_color (string kind) {
            switch (kind) {
            case "flatpak": return "#4a86cf";
            case "snap":    return "#82bea0";
            case "third":   return "#e5a50a";
            case "local":   return "#9141ac";
            default:        return "";
            }
        }

        public string color (string kind) {
            return colors.lookup (kind) ?? default_color (kind);
        }

        public void set_color (string kind, string hex) {
            colors.insert (kind, hex);
            save ();
            colors_changed ();
        }

        public void reset_colors () {
            colors.remove_all ();
            save ();
            colors_changed ();
        }

        private string path;

        /* Reads the file again. */
        public static Settings load () { return new Settings (); }

        public Settings () {
            path = Path.build_filename (Environment.get_user_config_dir (), "solus-sm", "settings.ini");
            var kf = new KeyFile ();
            try {
                kf.load_from_file (path, KeyFileFlags.NONE);
            } catch (Error e) { /* first run: defaults */ }
            // One key at a time, so a bad value only affects that key.
            check_on_start = get_bool (kf, "updates", "check-on-start", check_on_start);
            show_sync_notes = get_bool (kf, "updates", "sync-notes", show_sync_notes);
            notify_updates = get_bool (kf, "updates", "notify", notify_updates);
            background_check = get_bool (kf, "updates", "background", background_check);
            try { check_every_hours = int.max (1, kf.get_integer ("updates", "check-every-hours")); } catch (Error e) {}
            try { last_check = kf.get_int64 ("updates", "last-check"); } catch (Error e) {}
            try {
                string[] o = {};
                foreach (var k in kf.get_string_list ("browse", "source-order"))
                    if (orderable (k) && !has (o, k)) o += k;
                foreach (var k in ORDERABLE) if (!has (o, k)) o += k;   // kinds added later
                order = o;
            } catch (Error e) {}
            foreach (var k in COLOR_KINDS) {
                try { colors.insert (k, kf.get_string ("colors", k)); } catch (Error e) {}
            }
            try { foreach (var c in kf.get_string_list ("browse", "catalogs")) if (c != "") catalogs.add (c); } catch (Error e) {}
            try { foreach (var c in kf.get_string_list ("sources", "disabled")) if (c != "") disabled.add (c); } catch (Error e) {}
            show_local_builds = get_bool (kf, "sources", "show-local", show_local_builds);
            notify.connect (() => save ());
        }

        private static bool orderable (string k) {
            foreach (var x in ORDERABLE) if (x == k) return true;
            return false;
        }

        private static bool has (string[] list, string s) {
            foreach (var x in list) if (x == s) return true;
            return false;
        }

        private static bool get_bool (KeyFile kf, string group, string key, bool fallback) {
            try { return kf.get_boolean (group, key); } catch (Error e) { return fallback; }
        }

        private void save () {
            var kf = new KeyFile ();
            kf.set_boolean ("updates", "check-on-start", check_on_start);
            kf.set_string_list ("browse", "source-order", order);
            kf.set_boolean ("updates", "sync-notes", show_sync_notes);
            kf.set_boolean ("updates", "notify", notify_updates);
            kf.set_boolean ("updates", "background", background_check);
            kf.set_integer ("updates", "check-every-hours", check_every_hours);
            kf.set_int64 ("updates", "last-check", last_check);
            foreach (var k in colors.get_keys ()) kf.set_string ("colors", k, colors.lookup (k));
            string[] cats = {};
            foreach (var c in catalogs.get_values ()) cats += c;
            kf.set_string_list ("browse", "catalogs", cats);
            string[] off = {};
            foreach (var c in disabled.get_values ()) off += c;
            kf.set_string_list ("sources", "disabled", off);
            kf.set_boolean ("sources", "show-local", show_local_builds);
            try {
                DirUtils.create_with_parents (Path.get_dirname (path), 0700);
                FileUtils.set_contents (path, kf.to_data ());
            } catch (Error e) {
                warning ("saving settings: %s", e.message);
            }
        }
    }
}
