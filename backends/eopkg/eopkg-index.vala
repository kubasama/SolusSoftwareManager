/*
 * Reading eopkg's state from disk, without root:
 *   <root>/var/lib/eopkg/info/repos            repo list, in priority order
 *   <root>/var/lib/eopkg/index/<Repo>/eopkg-index.xml
 *   <root>/var/lib/eopkg/package/<name>-<ver>-<rel>/metadata.xml
 *   <root>/var/lib/eopkg/info/autoinstalled
 *   <root>/etc/eopkg/blacklist                  packages eopkg never updates
 *   <root>/var/lib/eopkg/history/NNN_<type>.xml
 *   <root>/usr/share/swcatalog/xml              Solus's AppStream catalog
 *
 * IndexLoader turns these into an IndexSnapshot. A snapshot is never
 * changed once made, so any thread can read it without a lock; a reload
 * makes a new one. Parsed files are kept between loads and only read again
 * when they change, so the reload after an install doesn't parse the whole
 * repo index again.
 */
namespace SolSM.Eopkg {

    /* eopkg refuses to remove packages of this component. */
    public const string SYSTEM_BASE = "system.base";
    /* The distribution's own repository, by name or by address. */
    public const string OFFICIAL_REPO_NAME = "Solus";
    public const string OFFICIAL_REPO_HOST = "getsol.us/repo/";
    /* eopkg.py, which builds Third Party recipes, comes with this package. */
    public const string BUILD_TOOL_PACKAGE = "python-eopkg";
    /*
     * Updates of these always need a restart, whatever the index says. The
     * index marks most restarts itself (<Action>systemRestart</Action>).
     */
    public const string[] RESTART_PACKAGES = { "glibc", "mesalib", "systemd", "dbus" };
    public const string RESTART_PREFIX = "linux-";
    /* Split packages hidden from search unless searched for. */
    public const string[] SUBPACKAGE_SUFFIXES = { "-devel", "-dbginfo", "-32bit" };

    public bool is_restart_package (string name) {
        if (name.has_prefix (RESTART_PREFIX)) return true;
        foreach (var p in RESTART_PACKAGES) if (p == name) return true;
        return false;
    }

    public bool is_subpackage (string name) {
        foreach (var s in SUBPACKAGE_SUFFIXES) if (name.has_suffix (s)) return true;
        return false;
    }

    public enum Origin {
        REPO,
        LOCAL,          // not in any enabled repo
        LOCAL_OVERRIDE, // in a repo, but the installed build isn't the repo's
        EXTERNAL        // known to an OriginProvider (Third Party)
    }

    /* Everything known about one package name. Read-only once its snapshot is made. */
    public class Entry {
        public PisiRecord? installed = null;
        public PisiRecord? available = null;
        public string? repo = null;     // repo the available record came from
        public Origin origin = Origin.REPO;
        public bool auto_installed = false;
        public ExternalInfo? ext = null;
        public OriginProvider? provider = null;
        public bool obsolete = false;
        /* On eopkg's blacklist, so eopkg skips its updates. */
        public bool held = false;
        public string[] missing_deps = {};
        public int64 installed_at = 0;
        public int64 updated_at = 0;
        /* The menu entry of an app no AppStream catalog has. */
        public string? desktop_id = null;
        public string? desktop_icon = null;
        /* Date of the installed build's newest release entry. */
        public DateTime? last_release = null;

        /* The installed record, or else the available one. Never null in a snapshot. */
        public unowned PisiRecord info { get { return installed ?? available; } }
    }

    /* eopkg's state at one moment. Never changed after it's made. */
    public class IndexSnapshot {
        public HashTable<string, Entry> entries = new HashTable<string, Entry> (str_hash, str_equal);
        /* Installed package -> installed packages that depend on it. */
        public HashTable<string, GenericArray<string>> rdeps = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
        /* Solus's AppStream catalog by package name. */
        public HashTable<string, AppInfo> appinfo = new HashTable<string, AppInfo> (str_hash, str_equal);
        /* The operation history, newest first, and IndexLoader.history_key () when it was read. */
        public GenericArray<HistoryEntry> history = new GenericArray<HistoryEntry> ();
        public string history_key = "";

        public Entry? lookup (string name) { return entries.lookup (name); }

        public bool is_installed (string name) {
            var e = entries.lookup (name);
            return e != null && e.installed != null;
        }
    }

    /* A file's identity for the parse caches: changes when the file does. */
    private string file_key (string path) {
        Posix.Stat st;
        if (Posix.stat (path, out st) != 0) return "";
        return "%s:%s:%s".printf (((uint64) st.st_ino).to_string (), ((int64) st.st_size).to_string (),
                                  ((int64) st.st_mtime).to_string ());
    }

    /* One parsed repo index. */
    private class ParsedIndex {
        public string key;
        public GenericArray<PisiRecord> records = new GenericArray<PisiRecord> ();
        public GenericArray<string> obsoletes = new GenericArray<string> ();
    }

    private class ParsedMetadata {
        public string key;
        public PisiRecord record;
        public ParsedMetadata (string key, PisiRecord record) { this.key = key; this.record = record; }
    }

    /*
     * Reads snapshots. Runs on a worker thread, one load at a time (the
     * backend makes sure of that), so the caches need no lock.
     */
    public class IndexLoader {
        private string root;
        private HashTable<string, ParsedIndex> index_cache = new HashTable<string, ParsedIndex> (str_hash, str_equal);
        /* metadata.xml by package directory. A same-release rebuild reuses the directory, so the file's key is checked too. */
        private HashTable<string, ParsedMetadata> installed_cache = new HashTable<string, ParsedMetadata> (str_hash, str_equal);
        private string appstream_key = "";
        private HashTable<string, AppInfo> appstream_cache = new HashTable<string, AppInfo> (str_hash, str_equal);
        private string history_key_read = "";
        private GenericArray<HistoryEntry> history_cache = new GenericArray<HistoryEntry> ();
        public bool timing = Environment.get_variable ("SOL_SM_TIMING") != null;

        public IndexLoader (string root) {
            this.root = root;
        }

        private string p (string rel) {
            return Path.build_filename (root, rel);
        }

        public IndexSnapshot load (OriginProvider[] providers) throws Error {
            int64 t = get_monotonic_time ();
            var s = new IndexSnapshot ();
            var repos = read_repos ();
            var obsolete = new GenericSet<string> (str_hash, str_equal);

            // 1. Repos in priority order. The first one with a package wins.
            foreach (var repo in repos) {
                if (!repo.enabled) continue;
                var parsed = repo_index (repo.name);
                if (parsed == null) continue;
                foreach (var r in parsed.records) {
                    if (s.entries.contains (r.name)) continue;
                    var e = new Entry ();
                    e.available = r;
                    e.repo = repo.name;
                    s.entries.insert (r.name, e);
                }
                foreach (var o in parsed.obsoletes) obsolete.add (o);
            }
            tick (ref t, "repo index");

            // 2. Installed packages.
            var pkgdir = p ("var/lib/eopkg/package");
            var seen = new GenericSet<string> (str_hash, str_equal);
            var dir = Dir.open (pkgdir);
            string? d;
            while ((d = dir.read_name ()) != null) {
                seen.add (d);
                var r = installed_record (pkgdir, d);
                if (r == null) continue;
                var e = s.entries.lookup (r.name);
                if (e == null) {
                    e = new Entry ();
                    s.entries.insert (r.name, e);
                }
                e.installed = r;
            }
            // Forget packages that are gone.
            foreach (var k in installed_cache.get_keys ()) if (!seen.contains (k)) installed_cache.remove (k);
            tick (ref t, "installed db");

            // 3. History, and from it the install and update dates.
            s.history = history (out s.history_key);
            apply_dates (s, pkgdir);
            tick (ref t, "history");

            // 4. Auto-installed packages, one per line.
            try {
                string contents;
                FileUtils.get_contents (p ("var/lib/eopkg/info/autoinstalled"), out contents);
                foreach (var line in contents.split ("\n")) {
                    var e = s.entries.lookup (line.strip ());
                    if (e != null) e.auto_installed = true;
                }
            } catch (Error e) { /* optional */ }

            s.appinfo = appstream ();
            tick (ref t, "appstream");

            // 5. Origin providers.
            foreach (var prov in providers) {
                try { prov.load (); } catch (Error e) { warning ("%s: %s", prov.id, e.message); }
            }
            tick (ref t, "origin providers");

            classify (s, providers, obsolete);
            hold (s, blacklist ());
            tick (ref t, "classify");

            // Apps the catalog doesn't have.
            var by_name = menu_entries_by_name ();
            foreach (var e in s.entries.get_values ()) {
                if (e.installed == null || s.appinfo.contains (e.installed.name)) continue;
                var id = by_name.lookup (e.installed.name.down ());
                if (e.origin != Origin.REPO) read_menu_entry (e, pkgdir);
                else if (id != null) use_menu_entry (e, id, true);
            }
            tick (ref t, "menu entries");
            return s;
        }

        /* The first visible menu entry among an installed package's files, for its icon and Open button. */
        private void read_menu_entry (Entry e, string pkgdir) {
            var r = e.installed;
            var files = Path.build_filename (pkgdir, "%s-%s-%d".printf (r.name, r.version, r.release), "files.xml");
            try {
                string xml;
                FileUtils.get_contents (files, out xml);
                MatchInfo m;
                for (menu_entry_re.match (xml, 0, out m); m.matches (); m.next ()) {
                    if (use_menu_entry (e, m.fetch (1), false)) return;
                }
            } catch (Error err) { debug ("%s: %s", files, err.message); }
        }

        /* Icon and Open button from a menu entry. A hidden one can't be opened; its icon counts if hidden_too. */
        private bool use_menu_entry (Entry e, string id, bool hidden_too) {
            var kf = new KeyFile ();
            try {
                kf.load_from_file (p ("usr/share/applications/" + id), KeyFileFlags.NONE);
                bool hidden = kf.has_key ("Desktop Entry", "NoDisplay") && kf.get_boolean ("Desktop Entry", "NoDisplay");
                if (hidden && !hidden_too) return false;
                e.desktop_icon = kf.get_string ("Desktop Entry", "Icon");
                if (!hidden) e.desktop_id = id;
                return true;
            } catch (Error err) {
                debug ("%s: %s", id, err.message);
                return false;
            }
        }

        /*
         * Menu entries by the name they share with a package: "caja.desktop" and
         * "org.example.Caja.desktop" as "caja". Reading the file list of every
         * installed package instead would take far too long.
         */
        private HashTable<string, string> menu_entries_by_name () {
            var map = new HashTable<string, string> (str_hash, str_equal);
            try {
                var dir = Dir.open (p ("usr/share/applications"));
                string? f;
                while ((f = dir.read_name ()) != null) {
                    if (!f.has_suffix (".desktop")) continue;
                    var name = f.substring (0, f.length - 8).down ();
                    map.insert (name, f);
                    var last = name.substring (name.last_index_of (".") + 1);
                    if (!map.contains (last)) map.insert (last, f);
                }
            } catch (Error err) { debug ("menu entries: %s", err.message); }
            return map;
        }

        private static Regex menu_entry_re = /usr\/share\/applications\/([^<\/]+\.desktop)/;

        /* Origins, reverse dependencies, obsolete packages, missing dependencies, release dates. */
        private static void classify (IndexSnapshot s, OriginProvider[] providers, GenericSet<string> obsolete) {
            foreach (var e in s.entries.get_values ()) {
                if (e.installed == null) continue;
                if (e.available == null) {
                    e.origin = Origin.LOCAL;
                    foreach (var prov in providers) {
                        var info = prov.lookup (e.installed.name);
                        if (info != null) {
                            e.origin = Origin.EXTERNAL;
                            e.ext = info;
                            e.provider = prov;
                            break;
                        }
                    }
                } else if (e.installed.release > e.available.release ||
                           (e.installed.release == e.available.release &&
                            e.installed.version != e.available.version)) {
                    e.origin = Origin.LOCAL_OVERRIDE;
                }
                foreach (var dep in e.installed.depends) {
                    var list = s.rdeps.lookup (dep);
                    if (list == null) { list = new GenericArray<string> (); s.rdeps.insert (dep, list); }
                    list.add (e.installed.name);
                }
                e.obsolete = obsolete.contains (e.installed.name);
                e.last_release = parse_pisi_date (e.installed.date);
            }
            // Needs every entry, so after the loop above.
            foreach (var e in s.entries.get_values ()) {
                if (e.installed == null) continue;
                string[] missing = {};
                foreach (var dep in e.installed.depends) {
                    var de = s.entries.lookup (dep);
                    if (de == null || (de.installed == null && de.available == null)) missing += dep;
                }
                e.missing_deps = missing;
            }
        }

        /* The patterns in eopkg's blacklist, one per line. */
        private string[] blacklist () {
            string[] r = {};
            try {
                string text;
                FileUtils.get_contents (p ("etc/eopkg/blacklist"), out text);
                foreach (var line in text.split ("\n"))
                    if (!line.has_prefix ("#") && line.strip () != "") r += line.strip ();
            } catch (Error e) { /* optional */ }
            return r;
        }

        /*
         * Marks what eopkg leaves out of updates (pisi.blacklist): a pattern is for package
         * names, or for components and everything below them if no package to update has such a name.
         */
        private static void hold (IndexSnapshot s, string[] patterns) {
            if (patterns.length == 0) return;
            var newer = new GenericArray<Entry> ();
            foreach (var e in s.entries.get_values ())
                if (e.installed != null && e.available != null && e.available.release > e.installed.release) newer.add (e);
            foreach (var pattern in patterns) {
                bool found = false;
                foreach (var e in newer)
                    if (Posix.fnmatch (pattern, e.installed.name) == 0) e.held = found = true;
                if (found) continue;
                foreach (var e in newer) {
                    // "network.web.browser", then "network.web" and "network".
                    for (var c = e.available.part_of; c != ""; c = c.contains (".") ? c.substring (0, c.last_index_of (".")) : "")
                        if (Posix.fnmatch (pattern, c) == 0) e.held = true;
                }
            }
        }

        /* The repo list on its own. Touches no cached state, so it can run next to load (). */
        public GenericArray<PackageSource> read_repos () throws Error {
            string xml;
            FileUtils.get_contents (p ("var/lib/eopkg/info/repos"), out xml);
            return new ReposFileParser ().parse (xml);
        }

        /* A repo's index, parsed again only if the file changed. Null if there is none. */
        private ParsedIndex? repo_index (string repo) {
            var path = p ("var/lib/eopkg/index/%s/eopkg-index.xml".printf (repo));
            var key = file_key (path);
            if (key == "") {
                warning ("eopkg: no index for repo %s (run update-repo)", repo);
                index_cache.remove (path);
                return null;
            }
            var cached = index_cache.lookup (path);
            if (cached != null && cached.key == key) return cached;
            var parsed = new ParsedIndex ();
            parsed.key = key;
            var parser = new PisiParser ((r) => parsed.records.add (r));
            try {
                parser.parse_file (path);
            } catch (Error e) {
                warning ("eopkg: index of %s: %s", repo, e.message);
                return null;
            }
            parsed.obsoletes = parser.obsoletes;
            index_cache.insert (path, parsed);
            return parsed;
        }

        private PisiRecord? installed_record (string pkgdir, string d) {
            var path = Path.build_filename (pkgdir, d, "metadata.xml");
            var key = file_key (path);
            var cached = installed_cache.lookup (d);
            if (cached != null && cached.key == key) return cached.record;
            PisiRecord? found = null;
            try {
                new PisiParser ((x) => found = x).parse_file (path);
            } catch (Error e) {
                warning ("eopkg: skipping %s: %s", d, e.message);
                return null;
            }
            if (found != null) installed_cache.insert (d, new ParsedMetadata (key, found));
            return found;
        }

        /* Changes when an operation is added to the history: the number of files and the newest name. */
        public static string history_key (string hdir) {
            try {
                var dir = Dir.open (hdir);
                int n = 0;
                string last = "";
                string? f;
                while ((f = dir.read_name ()) != null) { n++; if (strcmp (f, last) > 0) last = f; }
                return "%d:%s".printf (n, last);
            } catch (Error e) {
                return "";
            }
        }

        /* The history, read again only when an operation was added. */
        private GenericArray<HistoryEntry> history (out string key) {
            var hdir = p ("var/lib/eopkg/history");
            key = history_key (hdir);
            if (key != history_key_read) {
                history_cache = key != "" ? new HistoryReader (hdir).read_all ("eopkg") : new GenericArray<HistoryEntry> ();
                history_key_read = key;
            }
            return history_cache;
        }

        /*
         * Install and update dates from the history. Packages that came with
         * the system get the date of the first history entry. Without
         * history, the package directory's time.
         */
        private static void apply_dates (IndexSnapshot s, string pkgdir) {
            var installed_on = new HashTable<string, int64?> (str_hash, str_equal);
            var updated_on = new HashTable<string, int64?> (str_hash, str_equal);
            int64 oldest = 0;
            foreach (var h in s.history) {
                if (h.when == null) continue;
                int64 t = h.when.to_unix ();
                if (oldest == 0 || t < oldest) oldest = t;
                if (h.kind == "snapshot") continue;   // changes nothing
                foreach (var c in h.changes) {
                    if (c.after == "") continue;   // removed
                    if (c.before == "") {
                        var was = installed_on.lookup (c.name);
                        if (was == null || t > was) installed_on.insert (c.name, t);
                    }
                    var up = updated_on.lookup (c.name);
                    if (up == null || t > up) updated_on.insert (c.name, t);
                }
            }
            var it = HashTableIter<string, Entry> (s.entries);
            unowned string name;
            unowned Entry e;
            while (it.next (out name, out e)) {
                if (e.installed == null) continue;
                int64 dir_time = 0;
                Posix.Stat st;
                var path = Path.build_filename (pkgdir, "%s-%s-%d".printf (name, e.installed.version, e.installed.release));
                if (Posix.stat (path, out st) == 0) dir_time = (int64) st.st_mtime;
                var up = updated_on.lookup (name);
                var ins = installed_on.lookup (name);
                e.updated_at = up != null ? up : dir_time;
                if (ins != null) e.installed_at = ins;
                else if (up != null && oldest > 0) e.installed_at = oldest;   // installed with the system
                else e.installed_at = dir_time;
            }
        }

        /* /usr/share/swcatalog/xml, or /usr/share/app-info/xmls on older systems. Read again when a file changes. */
        private HashTable<string, AppInfo> appstream () {
            string[,] places = {
                { "usr/share/swcatalog/xml", "usr/share/swcatalog/icons" },
                { "usr/share/app-info/xmls", "usr/share/app-info/icons" }
            };
            var files = new GenericArray<string> ();
            var icon_dirs = new GenericArray<string> ();
            var key = new StringBuilder ();
            for (int i = 0; i < places.length[0]; i++) {
                var dir = p (places[i, 0]);
                Dir d;
                try { d = Dir.open (dir); } catch (Error e) { continue; }
                string? n;
                var names = new GenericArray<string> ();
                while ((n = d.read_name ()) != null)
                    if (n.has_suffix (".xml") || n.has_suffix (".xml.gz")) names.add (n);
                names.sort (strcmp);
                foreach (var name in names) {
                    var path = Path.build_filename (dir, name);
                    files.add (path);
                    icon_dirs.add (p (places[i, 1]));
                    key.append (path).append_c ('=').append (file_key (path)).append_c (';');
                }
            }
            if (key.str == appstream_key) return appstream_cache;
            var map = new HashTable<string, AppInfo> (str_hash, str_equal);
            for (uint i = 0; i < files.length; i++) {
                var icons = icon_dirs[i];
                try {
                    var apps = AppStream.parse (File.new_for_path (files[i]),
                        { Path.build_filename (icons, "@origin@", "%s"), Path.build_filename (icons, "%s") });
                    foreach (var a in apps)
                        if (a.pkgname != null && !map.contains (a.pkgname)) map.insert (a.pkgname, a);
                } catch (Error e) {
                    warning ("eopkg: appstream %s: %s", files[i], e.message);
                }
            }
            appstream_key = key.str;
            appstream_cache = map;
            return map;
        }

        private void tick (ref int64 t, string label) {
            if (!timing) return;
            var now = get_monotonic_time ();
            stderr.printf ("  [load] %-16s %5" + int64.FORMAT + " ms\n", label, (now - t) / 1000);
            t = now;
        }
    }

    /* <REPOS><Repo><Name/><Url/><Status/><Media/></Repo>...</REPOS>, in priority order. */
    internal class ReposFileParser : XmlReader {
        private GenericArray<PackageSource> list = new GenericArray<PackageSource> ();
        private string? name = null;
        private string? url = null;
        private string? status = null;

        public GenericArray<PackageSource> parse (string xml) throws Error {
            parse_data (xml);
            return list;
        }

        protected override void start (string el, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) throws MarkupError {}

        protected override void end (string el) throws MarkupError {
            switch (el) {
            case "Name":   name = text (); break;
            case "Url":    url = text (); break;
            case "Status": status = text (); break;
            case "Repo":
                var s = new PackageSource ("eopkg", name ?? "", url ?? "");
                s.enabled = (status == "active");
                s.priority = list.length;
                s.essential = is_official (s);
                list.add (s);
                name = url = status = null;
                break;
            }
        }

        /* The distribution's own repository, by name or by its address. */
        private static bool is_official (PackageSource s) {
            return s.name == Eopkg.OFFICIAL_REPO_NAME || Eopkg.OFFICIAL_REPO_HOST in s.url;
        }
    }
}
