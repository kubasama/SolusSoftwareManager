/*
 * Solus Third Party recipes (github.com/getsolus/3rd-party). Deprecated but
 * still updated. Each recipe builds a package from the vendor's download, so
 * eopkg sees the result as a local package.
 *
 * As an OriginProvider this module recognizes those packages and gives their
 * newest version and recipe URL. The eopkg helper does the building.
 *
 * The recipes are a shallow git checkout in ~/.cache/sol-sm/3rd-party,
 * updated by fetching the newest commit and resetting to it (a shallow
 * checkout can't be fast-forwarded once its history no longer joins up),
 * laid out as <category>/.../<name>/pspec.xml. Recipe URLs name the
 * checkout's commit, so the helper builds exactly the recipe whose version
 * the app showed, not whatever is on master by then.
 */
namespace SolSM.ThirdParty {

    public class Recipes : Object, Eopkg.OriginProvider {
        public const string GIT_URL = "https://github.com/getsolus/3rd-party";
        public const string RAW_ROOT = "https://raw.githubusercontent.com/getsolus/3rd-party";
        /* Used when the checkout's commit can't be read. */
        public const string DEFAULT_BRANCH = "master";

        /* Package.origin of its apps, and the id of its catalog in settings. */
        public const string ID = "3rd-party";
        public string id { get { return ID; } }
        public string dir { get; construct; }
        /* Where the recipes come from: GIT_URL, or a test repository. */
        public string url { get; construct; }

        private ThirdPartyIndex index;

        public Recipes (string? dir = null, string url = GIT_URL) {
            Object (dir: dir ?? Path.build_filename (Environment.get_user_cache_dir (), "sol-sm", "3rd-party"), url: url);
            index = new ThirdPartyIndex (this.dir);
        }

        public void load () throws Error {
            var fresh = new ThirdPartyIndex (dir);
            fresh.load ();
            lock (index) { index = fresh; }
        }

        /* Recipes aren't changed after loading (a reload makes a new index), so it's returned as is. */
        public Eopkg.ExternalInfo? lookup (string name) {
            lock (index) { return index.recipes.lookup (name); }
        }

        public string[] all_names () {
            string[] r = {};
            lock (index) { foreach (var n in index.recipes.get_keys ()) r += n; }
            return r;
        }

        /* "third" since before the key came from here: settings use it. */
        public string source_key () { return "third"; }

        public SourceOption source_option () {
            var o = new SourceOption (source_key (), group_title ());
            o.summary = _("Additional apps from vendors' downloads.");
            o.badge_label = _("third party");
            o.rank = 40;
            o.color = "#e5a50a";
            o.warning = _("Deprecated by Solus. Use the Flatpak or Solus package instead where available.");
            o.warning_label = _("Deprecated");
            o.help_url = "https://help.getsol.us/docs/user/software/third-party/";
            o.help_label = _("More in the Solus Help Center");
            return o;
        }

        public string group_title () { return _("Third Party"); }

        public string? recipe_url (string name) {
            ThirdPartyRecipe? r;
            string rev;
            lock (index) {
                r = index.recipes.lookup (name);
                rev = index.revision ?? DEFAULT_BRANCH;
            }
            return r != null ? "%s/%s/%s/pspec.xml".printf (RAW_ROOT, rev, r.rel_path) : null;
        }

        public string group_note () { return _("Built on this computer from the vendor's download."); }

        /*
         * Clones the recipes, or fetches the newest commit of the default branch
         * and resets the checkout to it. The checkout is a cache: nothing in it is kept.
         */
        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            sink.set_phase (Phase.DOWNLOADING);
            sink.set_current_item ("3rd-party recipes");
            if (FileUtils.test (Path.build_filename (dir, ".git"), FileTest.IS_DIR)) {
                yield git ({ "git", "-C", dir, "fetch", "--depth", "1", url, "HEAD" }, sink, c);
                yield git ({ "git", "-C", dir, "reset", "--hard", "FETCH_HEAD" }, sink, c);
            } else {
                DirUtils.create_with_parents (Path.get_dirname (dir), 0755);
                yield git ({ "git", "clone", "--depth", "1", url, dir }, sink, c);
            }
        }

        private static async void git (string[] argv, ProgressSink sink, Cancellable? c) throws Error {
            sink.log_line ("$ " + string.joinv (" ", argv));
            if ((yield Command.run (argv, sink, c)).status != 0) throw new BackendError.NETWORK ("could not update 3rd-party recipes");
        }
    }

    /* A recipe is the package info the eopkg backend shows, plus where its pspec is. */
    public class ThirdPartyRecipe : Eopkg.ExternalInfo {
        public string pspec_path = "";
        public string rel_path = "";     // e.g. "network/web/browser/google-chrome-stable"
    }

    public class ThirdPartyIndex {
        public HashTable<string, ThirdPartyRecipe> recipes =
            new HashTable<string, ThirdPartyRecipe> (str_hash, str_equal);

        public string root { get; private set; }
        /* Commit of the checkout, null if it isn't a git checkout. */
        public string? revision { get; private set; default = null; }

        public ThirdPartyIndex (string root) {
            this.root = root;
        }

        /*
         * Reads .git/HEAD without running git: a detached commit, or a ref
         * found as a loose file or in packed-refs. Null if none is a full
         * 40-character commit id.
         */
        public static string? read_head (string root) {
            var git = Path.build_filename (root, ".git");
            string head;
            try { FileUtils.get_contents (Path.build_filename (git, "HEAD"), out head); }
            catch (Error e) { return null; }
            head = head.strip ();
            if (!head.has_prefix ("ref: ")) return is_commit (head) ? head : null;
            var ref_name = head.substring (5).strip ();
            try {
                string id;
                FileUtils.get_contents (Path.build_filename (git, ref_name), out id);
                id = id.strip ();
                if (is_commit (id)) return id;
            } catch (Error e) { /* not loose, try packed-refs */ }
            try {
                string packed;
                FileUtils.get_contents (Path.build_filename (git, "packed-refs"), out packed);
                foreach (var line in packed.split ("\n")) {
                    var parts = line.strip ().split (" ");
                    if (parts.length == 2 && parts[1] == ref_name && is_commit (parts[0])) return parts[0];
                }
            } catch (Error e) { }
            return null;
        }

        private static bool is_commit (string s) {
            if (s.length != 40) return false;
            for (int i = 0; i < s.length; i++) if (!s[i].isxdigit ()) return false;
            return true;
        }

        public bool exists () {
            return FileUtils.test (root, FileTest.IS_DIR);
        }

        public void load () throws Error {
            recipes.remove_all ();
            if (!exists ()) return;
            revision = read_head (root);
            scan (root, 0);
        }

        private void scan (string dir, int depth) throws Error {
            if (depth > 5) return;
            var pspec = Path.build_filename (dir, "pspec.xml");
            if (FileUtils.test (pspec, FileTest.EXISTS)) {
                try {
                    var r = new PspecParser ().parse (pspec);
                    r.pspec_path = pspec;
                    var rel = dir.substring (root.length);
                    r.rel_path = rel.has_prefix ("/") ? rel.substring (1) : rel;
                    if (r.name != "") recipes.insert (r.name, r);
                } catch (Error e) {
                    warning ("3rd-party: bad pspec %s: %s", pspec, e.message);
                }
                return;
            }
            var d = Dir.open (dir);
            string? n;
            while ((n = d.read_name ()) != null) {
                if (n.has_prefix (".") || n == "files" || n == "scripts") continue;
                var sub = Path.build_filename (dir, n);
                if (FileUtils.test (sub, FileTest.IS_DIR)) scan (sub, depth + 1);
            }
        }
    }

    /* Reads the name, summary, dependencies and newest release from a pspec.xml. */
    internal class PspecParser : XmlReader {
        private ThirdPartyRecipe r = new ThirdPartyRecipe ();
        private bool seen_update = false;
        private bool in_first = false;
        private int dep_min = 0;

        public ThirdPartyRecipe parse (string path) throws Error {
            string xml;
            FileUtils.get_contents (path, out xml);
            parse_data (xml);
            return r;
        }

        protected override void start (string el, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) throws MarkupError {
            if (el == "Update" && parent () == "History") {
                in_first = !seen_update;
                seen_update = true;
                if (in_first) r.release = int.parse (attr (names, values, "release") ?? "0");
            } else if (el == "Dependency") {
                dep_min = int.parse (attr (names, values, "releaseFrom") ?? "0");
            }
        }

        protected override void end (string el) throws MarkupError {
            unowned string p = parent ();
            if (el == "Update") { in_first = false; return; }
            // eopkg.py installs the build dependencies itself.
            if (el == "Dependency" && (p == "BuildDependencies" || p == "RuntimeDependencies")) {
                r.depends.add (text ());
                r.depends_min.add (dep_min);
                return;
            }
            if (p == "Source") {
                switch (el) {
                case "Summary":     if (r.summary == "") r.summary = text (); break;
                case "Description": if (r.description == "") r.description = text (); break;
                case "Homepage":    if (r.homepage == "") r.homepage = text (); break;
                case "License":     if (r.license == "") r.license = text (); break;
                }
            } else if (el == "Name" && p == "Package" && parent (2) == "PISI" && r.name == "") {
                r.name = text ();
            } else if (el == "Version" && p == "Update" && in_first) {
                r.version = text ();
            }
        }
    }
}
