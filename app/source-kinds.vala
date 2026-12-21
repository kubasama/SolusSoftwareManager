namespace SolusSM.App {

    /*
     * The kinds of source the backends offer (SourceOption), by key: what
     * badges, filters and Preferences → Sources are made of. load () reads
     * them from the registry once its backends are registered.
     */
    namespace SourceKinds {
        /* Packages with no source key (firmware). */
        public const string OTHER = "other";

        private SourceOption[]? options = null;

        public void load (BackendRegistry registry) {
            options = registry.source_options ();
        }

        /* By rank. */
        public SourceOption[] all () {
            return options ?? new SourceOption[0];
        }

        public SourceOption? option (string key) {
            foreach (var o in all ()) if (o.key == key) return o;
            return null;
        }

        /*
         * The keys in the user's order (Settings.source_order). A kind without a
         * row in Preferences follows the last row of its backend: Flatpak runtimes
         * after Flatpak apps.
         */
        public string[] in_order (string[] order) {
            string[] r = {};
            foreach (var key in order) {
                var o = option (key);
                if (o == null || !o.in_preferences || key in r) continue;
                r += key;
            }
            foreach (var o in all ()) {
                if (o.key in r) continue;
                int at = -1;
                for (int i = 0; i < r.length; i++) if (option (r[i]).backend_id == o.backend_id) at = i;
                string[] next = {};
                for (int i = 0; i < r.length; i++) {
                    next += r[i];
                    if (i == at) next += o.key;
                }
                if (at < 0) next += o.key;
                r = next;
            }
            return r;
        }

        /* The kind of a package. */
        public string of (Package p) {
            return p.source_key != "" ? p.source_key : OTHER;
        }
    }
}
