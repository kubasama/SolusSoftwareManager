/*
 * Preferences in ~/.config/sol-sm/settings.ini. No GSettings schema, so
 * the app also runs from the build folder.
 */
namespace SolSM.App {

    public class Settings : Object {
        public bool check_on_start { get; set; default = true; }

        /* Install uses the first of these that has the app: SourceOption keys, as saved. */
        private string[] order = {};
        public signal void source_order_changed ();

        /* The saved order, then the kinds it doesn't name yet by their rank. */
        public string[] source_order () {
            string[] r = order;
            foreach (var o in SourceKinds.all ()) if (!has (r, o.key)) r += o.key;
            return r;
        }

        public void set_source_order (string[] o) {
            order = o;
            save ();
            source_order_changed ();
        }
        /* Notes switched off in Preferences, by NotesProvider id. */
        private GenericSet<string> notes_off = new GenericSet<string> (str_hash, str_equal);
        public signal void notes_changed ();

        public bool notes_enabled (string id) { return !notes_off.contains (id); }

        public void set_notes_enabled (string id, bool on) {
            if (on == notes_enabled (id)) return;
            if (on) notes_off.remove (id); else notes_off.add (id);
            save ();
            notes_changed ();
        }

        /* Background checks by sol-sm-notifier, and how often in hours. */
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

        /* Badge colors chosen in Preferences, by SourceOption key, as "#rrggbb"; "" for the theme's gray. */
        private HashTable<string, string> colors = new HashTable<string, string> (str_hash, str_equal);
        public signal void colors_changed ();

        /* The chosen color, else the backend's default. */
        public string color (string kind) {
            var o = SourceKinds.option (kind);
            return colors.lookup (kind) ?? (o != null ? o.color : "");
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
            path = Path.build_filename (Environment.get_user_config_dir (), "sol-sm", "settings.ini");
            var kf = new KeyFile ();
            try {
                kf.load_from_file (path, KeyFileFlags.NONE);
            } catch (Error e) { /* first run: defaults */ }
            // One key at a time, so a bad value only affects that key.
            check_on_start = get_bool (kf, "updates", "check-on-start", check_on_start);
            notify_updates = get_bool (kf, "updates", "notify", notify_updates);
            background_check = get_bool (kf, "updates", "background", background_check);
            try { check_every_hours = int.max (1, kf.get_integer ("updates", "check-every-hours")); } catch (Error e) {}
            try { last_check = kf.get_int64 ("updates", "last-check"); } catch (Error e) {}
            try {
                string[] o = {};
                foreach (var k in kf.get_string_list ("browse", "source-order"))
                    if (k != "" && !has (o, k)) o += k;
                order = o;
            } catch (Error e) {}
            try {
                foreach (var k in kf.get_keys ("colors"))
                    try { colors.insert (k, kf.get_string ("colors", k)); } catch (Error e) {}
            } catch (Error e) {}
            try { foreach (var c in kf.get_string_list ("browse", "catalogs")) if (c != "") catalogs.add (c); } catch (Error e) {}
            try { foreach (var c in kf.get_string_list ("sources", "disabled")) if (c != "") disabled.add (c); } catch (Error e) {}
            try { foreach (var n in kf.get_string_list ("notes", "disabled")) if (n != "") notes_off.add (n); } catch (Error e) {}
            // Up to 0.2.0 the sync notes had a switch of their own.
            if (!get_bool (kf, "updates", "sync-notes", true)) notes_off.add ("sync-notes");
            show_local_builds = get_bool (kf, "sources", "show-local", show_local_builds);
            notify.connect (() => save ());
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
            string[] quiet = {};
            foreach (var n in notes_off.get_values ()) quiet += n;
            kf.set_string_list ("notes", "disabled", quiet);
            try {
                DirUtils.create_with_parents (Path.get_dirname (path), 0700);
                FileUtils.set_contents (path, kf.to_data ());
            } catch (Error e) {
                warning ("saving settings: %s", e.message);
            }
        }
    }
}
