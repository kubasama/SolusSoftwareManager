/*
 * The example package manager's data: repository files, what is installed,
 * the list of sources and the history. A real backend asks its package
 * manager for these; here they are small JSON files, so the whole backend
 * can be read and run without touching the system.
 *
 *   <repo_dir>/main.json     the distribution's repository (a source)
 *   <repo_dir>/extras.json   an optional catalog, switched on in Preferences
 *   <state_dir>/sources.json, installed.json, history.json, cache/
 */
namespace SolusSM.Example {

    /* A package as a repository file describes it. */
    public class RepoPackage : Object {
        public string name = "";
        public string title = "";
        public string version = "";
        public int release = 0;
        public string summary = "";
        public string description = "";
        public string homepage = "";
        public string license = "";
        public string appstream_id = "";
        public uint64 size = 0;
        public uint64 installed_size = 0;
        public string[] depends = {};
        public bool security = false;
        public bool reboot = false;
        /* Part of the base system: the package manager refuses to remove it. */
        public bool essential = false;
        /* Which source or catalog it is from: a source name, "extras" or "file". */
        public string from = "";
        public GenericArray<ChangelogEntry> changelog = new GenericArray<ChangelogEntry> ();

        public static RepoPackage from_json (Json.Object o, string from) {
            var p = new RepoPackage ();
            p.name = JsonUtil.str (o, "name");
            p.title = JsonUtil.str (o, "title", p.name);
            p.version = JsonUtil.str (o, "version");
            p.release = (int) JsonUtil.num (o, "release");
            p.summary = JsonUtil.str (o, "summary");
            p.description = JsonUtil.str (o, "description");
            p.homepage = JsonUtil.str (o, "homepage");
            p.license = JsonUtil.str (o, "license");
            p.appstream_id = JsonUtil.str (o, "appstream-id");
            p.size = JsonUtil.num (o, "size");
            p.installed_size = JsonUtil.num (o, "installed-size");
            p.depends = JsonUtil.strings (o, "depends");
            p.security = JsonUtil.boolean (o, "security");
            p.reboot = JsonUtil.boolean (o, "reboot");
            p.essential = JsonUtil.boolean (o, "essential");
            p.from = from;
            foreach (var c in JsonUtil.objects (o, "changelog")) {
                var e = new ChangelogEntry ();
                e.version = JsonUtil.str (c, "version");
                e.release = JsonUtil.str (c, "release");
                e.text = JsonUtil.str (c, "text");
                var when = JsonUtil.str (c, "date");
                if (when != "") e.date = new DateTime.from_iso8601 (when + "T00:00:00Z", null);
                p.changelog.add (e);
            }
            return p;
        }

        /* The same object a repository file has, for the download cache. */
        public string to_json () {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("name").add_string_value (name);
            b.set_member_name ("title").add_string_value (title);
            b.set_member_name ("version").add_string_value (version);
            b.set_member_name ("release").add_int_value (release);
            b.set_member_name ("summary").add_string_value (summary);
            b.set_member_name ("size").add_int_value ((int64) size);
            b.set_member_name ("installed-size").add_int_value ((int64) installed_size);
            b.set_member_name ("depends").begin_array ();
            foreach (var d in depends) b.add_string_value (d);
            b.end_array ();
            b.end_object ();
            var g = new Json.Generator ();
            g.set_root (b.get_root ());
            return g.to_data (null);
        }
    }

    /* An installed package. */
    public class InstalledPackage : Object {
        public string name = "";
        public string version = "";
        public int release = 0;
        public string from = "";
        public bool automatic = false;
        public int64 installed_at = 0;
        public int64 updated_at = 0;
    }

    public class Store : Object {
        public string repo_dir { get; construct; }
        public string state_dir { get; construct; }

        /* The newest of each name from the enabled sources, by priority. */
        public HashTable<string, RepoPackage> available = new HashTable<string, RepoPackage> (str_hash, str_equal);
        public HashTable<string, RepoPackage> extras = new HashTable<string, RepoPackage> (str_hash, str_equal);
        /* Packages opened from files, by package id ("file:<path>"). */
        public HashTable<string, RepoPackage> files = new HashTable<string, RepoPackage> (str_hash, str_equal);
        public HashTable<string, InstalledPackage> installed = new HashTable<string, InstalledPackage> (str_hash, str_equal);
        public GenericArray<PackageSource> sources = new GenericArray<PackageSource> ();
        public GenericArray<HistoryEntry> history = new GenericArray<HistoryEntry> ();
        /* Names the repository has retired. */
        public string[] obsoletes = {};

        public Store (string repo_dir, string state_dir) {
            Object (repo_dir: repo_dir, state_dir: state_dir);
        }

        public string cache_dir () { return Path.build_filename (state_dir, "cache"); }
        public string cache_file (string name, string version, int release) {
            return Path.build_filename (cache_dir (), "%s-%s-%d.expkg".printf (name, version, release));
        }

        /* Reads everything again. */
        public void load () throws Error {
            DirUtils.create_with_parents (cache_dir (), 0755);
            load_sources ();
            load_repositories ();
            load_installed ();
            load_history ();
        }

        private Json.Node? read (string path) throws Error {
            if (!FileUtils.test (path, FileTest.EXISTS)) return null;
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            return parser.get_root ();
        }

        private void write (string path, Json.Node root) throws Error {
            var g = new Json.Generator ();
            g.pretty = true;
            g.set_root (root);
            FileUtils.set_contents (path, g.to_data (null));
        }

        /* Sources */

        private void load_sources () throws Error {
            sources = new GenericArray<PackageSource> ();
            var root = read (Path.build_filename (state_dir, "sources.json"));
            if (root == null) {
                // First run: the distribution's repository.
                var main = new PackageSource (ExampleBackend.ID, "main", Path.build_filename (repo_dir, "main.json"));
                main.title = "Example OS";
                main.essential = true;
                sources.add (main);
                save_sources ();
                return;
            }
            foreach (var n in root.get_array ().get_elements ()) {
                var o = n.get_object ();
                var s = new PackageSource (ExampleBackend.ID, JsonUtil.str (o, "name"), JsonUtil.str (o, "url"));
                s.title = JsonUtil.str (o, "title") != "" ? JsonUtil.str (o, "title") : null;
                s.enabled = JsonUtil.boolean (o, "enabled", true);
                s.priority = (int) JsonUtil.num (o, "priority");
                s.essential = JsonUtil.boolean (o, "essential");
                var refreshed = (int64) JsonUtil.num (o, "refreshed");
                if (refreshed > 0) s.last_refreshed = new DateTime.from_unix_local (refreshed);
                sources.add (s);
            }
            sources.sort ((a, b) => a.priority - b.priority);
        }

        public void save_sources () throws Error {
            var b = new Json.Builder ();
            b.begin_array ();
            foreach (var s in sources) {
                b.begin_object ();
                b.set_member_name ("name").add_string_value (s.name);
                b.set_member_name ("url").add_string_value (s.url);
                if (s.title != null) b.set_member_name ("title").add_string_value (s.title);
                b.set_member_name ("enabled").add_boolean_value (s.enabled);
                b.set_member_name ("priority").add_int_value (s.priority);
                b.set_member_name ("essential").add_boolean_value (s.essential);
                if (s.last_refreshed != null) b.set_member_name ("refreshed").add_int_value (s.last_refreshed.to_unix ());
                b.end_object ();
            }
            b.end_array ();
            write (Path.build_filename (state_dir, "sources.json"), b.get_root ());
        }

        public PackageSource? source (string name) {
            foreach (var s in sources) if (s.name == name) return s;
            return null;
        }

        /* Repositories */

        /* A source's address: a path or a file:// URL. Real backends download here. */
        private static string local_path (string url) {
            return url.has_prefix ("file://") ? File.new_for_uri (url).get_path () : url;
        }

        private void load_repositories () throws Error {
            available.remove_all ();
            string[] retired = {};
            // Lowest priority number wins, so read the others first and let it overwrite them.
            for (int i = (int) sources.length - 1; i >= 0; i--) {
                var s = sources[i];
                if (!s.enabled) continue;
                var root = read (local_path (s.url));
                if (root == null) continue;
                foreach (var o in JsonUtil.objects (root.get_object (), "packages")) {
                    var p = RepoPackage.from_json (o, s.name);
                    available.insert (p.name, p);
                }
                foreach (var n in JsonUtil.strings (root.get_object (), "obsoletes")) retired += n;
            }
            obsoletes = retired;
            extras.remove_all ();
            var root = read (Path.build_filename (repo_dir, "extras.json"));
            if (root != null)
                foreach (var o in JsonUtil.objects (root.get_object (), "packages")) {
                    var p = RepoPackage.from_json (o, ExampleBackend.CATALOG_EXTRAS);
                    extras.insert (p.name, p);
                }
        }

        /* Installed */

        private void load_installed () throws Error {
            installed.remove_all ();
            var root = read (Path.build_filename (state_dir, "installed.json"));
            if (root == null) return;
            foreach (var o in JsonUtil.objects (root.get_object (), "packages")) {
                var i = new InstalledPackage ();
                i.name = JsonUtil.str (o, "name");
                i.version = JsonUtil.str (o, "version");
                i.release = (int) JsonUtil.num (o, "release");
                i.from = JsonUtil.str (o, "from");
                i.automatic = JsonUtil.boolean (o, "auto");
                i.installed_at = (int64) JsonUtil.num (o, "installed-at");
                i.updated_at = (int64) JsonUtil.num (o, "updated-at");
                installed.insert (i.name, i);
            }
        }

        public void save_installed () throws Error {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("packages").begin_array ();
            foreach (var i in installed.get_values ()) {
                b.begin_object ();
                b.set_member_name ("name").add_string_value (i.name);
                b.set_member_name ("version").add_string_value (i.version);
                b.set_member_name ("release").add_int_value (i.release);
                b.set_member_name ("from").add_string_value (i.from);
                b.set_member_name ("auto").add_boolean_value (i.automatic);
                b.set_member_name ("installed-at").add_int_value (i.installed_at);
                b.set_member_name ("updated-at").add_int_value (i.updated_at);
                b.end_object ();
            }
            b.end_array ().end_object ();
            write (Path.build_filename (state_dir, "installed.json"), b.get_root ());
        }

        /* History */

        private void load_history () throws Error {
            history = new GenericArray<HistoryEntry> ();
            var root = read (Path.build_filename (state_dir, "history.json"));
            if (root == null) return;
            foreach (var n in root.get_array ().get_elements ()) {
                var o = n.get_object ();
                var e = new HistoryEntry (ExampleBackend.ID, (int) JsonUtil.num (o, "id"));
                e.kind = JsonUtil.str (o, "kind");
                e.when = new DateTime.from_unix_local ((int64) JsonUtil.num (o, "when"));
                foreach (var c in JsonUtil.objects (o, "changes")) {
                    var ch = new HistoryChange (JsonUtil.str (c, "name"));
                    ch.operation = JsonUtil.str (c, "operation");
                    ch.before = JsonUtil.str (c, "before");
                    ch.after = JsonUtil.str (c, "after");
                    e.changes.add (ch);
                }
                history.add (e);
            }
        }

        /* Adds an entry, newest first, and saves. */
        public void record (string kind, GenericArray<HistoryChange> changes) throws Error {
            var e = new HistoryEntry (ExampleBackend.ID, history.length > 0 ? history[0].id + 1 : 1);
            e.kind = kind;
            e.when = new DateTime.now_local ();
            e.changes = changes;
            history.insert (0, e);
            var b = new Json.Builder ();
            b.begin_array ();
            foreach (var h in history) {
                b.begin_object ();
                b.set_member_name ("id").add_int_value (h.id);
                b.set_member_name ("kind").add_string_value (h.kind);
                b.set_member_name ("when").add_int_value (h.when.to_unix ());
                b.set_member_name ("changes").begin_array ();
                foreach (var c in h.changes) {
                    b.begin_object ();
                    b.set_member_name ("name").add_string_value (c.name);
                    b.set_member_name ("operation").add_string_value (c.operation);
                    b.set_member_name ("before").add_string_value (c.before);
                    b.set_member_name ("after").add_string_value (c.after);
                    b.end_object ();
                }
                b.end_array ();
                b.end_object ();
            }
            b.end_array ();
            write (Path.build_filename (state_dir, "history.json"), b.get_root ());
        }

        /* Opens a package file: one package object as in a repository file. */
        public RepoPackage open_file (string path) throws Error {
            var root = read (path);
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                throw new BackendError.FAILED (_("Not an Example OS package"));
            var p = RepoPackage.from_json (root.get_object (), ExampleBackend.FROM_FILE);
            if (p.name == "" || p.version == "") throw new BackendError.FAILED (_("Not an Example OS package"));
            return p;
        }
    }
}
