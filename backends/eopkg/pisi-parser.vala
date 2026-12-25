/*
 * Streaming parser for eopkg's XML, for both package metadata.xml files and
 * the repo index (about 70 MB). Only <PISI>/<Package> is a record, the
 * index also has <Obsoletes><Package> lists.
 */
namespace SolSM.Eopkg {

    public class PisiRecord {
        public string   name = "";
        public string   summary = "";
        /* Lowercase summary, made once for searching. */
        public string   summary_down = "";
        public string   description = "";
        public string   part_of = "";
        public string   version = "";
        public int      release = 0;
        public string   date = "";
        public string   comment = "";
        public string   homepage = "";
        public string   packager_email = "";
        public string   packager_name = "";
        public GenericArray<string> licenses = new GenericArray<string> ();
        public GenericArray<string> depends = new GenericArray<string> ();
        /* Minimum release for each dependency, 0 if none. */
        public GenericArray<int> depends_min = new GenericArray<int> ();
        /* Installed packages this one takes the place of (index only, if the rule is by release or name). */
        public GenericArray<Replaced> replaces = new GenericArray<Replaced> ();
        public uint64   installed_size = 0;
        public uint64   package_size = 0;   // index only
        public string   package_hash = "";  // index only
        public string   package_uri = "";   // index only
        /* Newest security release in <History>, 0 if none. */
        public int      security_release = 0;
        /* Newest release that requires a restart. */
        public int      restart_release = 0;
    }

    /* <Replaces>: a package, and which of its releases. */
    public class Replaced {
        public string name = "";
        public int from = 0;
        public int to = int.MAX;
    }

    public delegate void RecordFunc (PisiRecord r);

    public class PisiParser : XmlReader {
        private RecordFunc on_record;
        private PisiRecord? cur = null;
        private bool capture = false;
        private bool lang_ok = true;
        private bool seen_update = false;   // first <Update> is the newest
        private bool in_first_update = false;
        private bool capture_obsolete = false;
        private int dep_min = 0;
        private Replaced? replaced = null;
        private int update_release = 0;     // release of the current <Update>

        /* Packages retired by Solus (<Obsoletes>). */
        public GenericArray<string> obsoletes = new GenericArray<string> ();

        public PisiParser (owned RecordFunc on_record) {
            this.on_record = (owned) on_record;
            collect_text = false;
        }

        protected override void start (string el, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) throws MarkupError {
            unowned string p = parent ();
            if (el == "Package" && p == "Obsoletes") {
                capture_obsolete = true;
                collect_text = true;
                return;
            }
            if (el == "Package" && p == "PISI") {
                cur = new PisiRecord ();
                seen_update = false;
                return;
            }
            if (cur == null) return;

            capture = false;
            if (p == "Package") {
                switch (el) {
                case "Name": case "Summary": case "Description": case "PartOf": case "License":
                case "InstalledSize": case "PackageSize": case "PackageHash": case "PackageURI":
                    capture = true;
                    break;
                }
                var lang = attr (names, values, "xml:lang");
                lang_ok = lang == null || lang == "en";
            } else if (el == "Update" && p == "History") {
                in_first_update = !seen_update;
                seen_update = true;
                update_release = int.parse (attr (names, values, "release") ?? "0");
                bool security = attr (names, values, "type") == "security";
                if (in_first_update) cur.release = update_release;
                if (security && update_release > cur.security_release) cur.security_release = update_release;
            } else if (el == "Action" && p == "Requires" && parent (2) == "Update") {
                capture = true;
            } else if (p == "Update" && in_first_update) {
                capture = (el == "Version" || el == "Date" || el == "Comment");
            } else if (p == "RuntimeDependencies" && el == "Dependency") {
                capture = true;
                dep_min = int.parse (attr (names, values, "releaseFrom") ?? "0");
            } else if (p == "Replaces" && el == "Package") {
                // By version is rare; the helper finds those when it asks eopkg.
                if (attr (names, values, "version") == null && attr (names, values, "versionFrom") == null
                    && attr (names, values, "versionTo") == null) {
                    capture = true;
                    var only = attr (names, values, "release");
                    replaced = new Replaced ();
                    replaced.from = int.parse (only ?? attr (names, values, "releaseFrom") ?? "0");
                    replaced.to = int.parse (only ?? attr (names, values, "releaseTo") ?? int.MAX.to_string ());
                }
            } else if (p == "Source" && parent (2) == "Package" && el == "Homepage") {
                capture = true;
            } else if (p == "Packager" && parent (3) == "Package" && (el == "Email" || el == "Name")) {
                capture = true;
            }
            collect_text = capture;
        }

        protected override void end (string el) throws MarkupError {
            if (capture_obsolete && el == "Package") {
                var n = text ();
                if (n != "") obsoletes.add (n);
                capture_obsolete = false;
                collect_text = false;
                return;
            }
            if (cur == null) return;

            if (el == "Package" && depth == 2) {   // closing <PISI>/<Package>
                on_record (cur);
                cur = null;
                return;
            }
            if (el == "Update") in_first_update = false;
            if (!capture) return;
            capture = false;
            collect_text = false;

            string v = text ();
            unowned string p = parent ();
            if (p == "Package") {
                switch (el) {
                case "Name":          cur.name = v; break;
                case "Summary":
                    if (lang_ok && cur.summary == "") { cur.summary = v; cur.summary_down = v.down (); }
                    break;
                case "Description":   if (lang_ok && cur.description == "") cur.description = v; break;
                case "PartOf":        cur.part_of = v; break;
                case "License":       cur.licenses.add (v); break;
                case "InstalledSize": cur.installed_size = uint64.parse (v); break;
                case "PackageSize":   cur.package_size = uint64.parse (v); break;
                case "PackageHash":   cur.package_hash = v; break;
                case "PackageURI":    cur.package_uri = v; break;
                }
            } else if (p == "Replaces" && replaced != null) {
                replaced.name = v;
                if (v != "") cur.replaces.add (replaced);
                replaced = null;
            } else if (p == "Update") {
                switch (el) {
                case "Version": cur.version = v; break;
                case "Date":    cur.date = v; break;
                case "Comment": cur.comment = v; break;
                }
            } else if (el == "Action") {
                if (v == "systemRestart" && update_release > cur.restart_release) cur.restart_release = update_release;
            } else if (el == "Dependency") {
                cur.depends.add (v);
                cur.depends_min.add (dep_min);
            } else if (el == "Homepage") {
                cur.homepage = v;
            } else if (el == "Email") {
                cur.packager_email = v;
            } else if (el == "Name" && p == "Packager") {
                cur.packager_name = v;
            }
        }
    }

    /* Repo builds use YYYY-MM-DD, some older recipes MM-DD-YYYY. Null if neither parses. */
    public DateTime? parse_pisi_date (string d) {
        // Any separator. Single-digit days and months are allowed.
        string[] parts = {};
        var cur = new StringBuilder ();
        unichar c;
        int i = 0;
        string src = d.strip () + " ";
        while (src.get_next_char (ref i, out c)) {
            if (c.isdigit ()) {
                cur.append_unichar (c);
            } else if (cur.len > 0) {
                parts += cur.str;
                cur.truncate ();
            }
        }
        int y, m, day;
        if (parts.length == 1 && parts[0].length == 8) {          // 20160725
            y = int.parse (parts[0].substring (0, 4));
            m = int.parse (parts[0].substring (4, 2));
            day = int.parse (parts[0].substring (6, 2));
        } else if (parts.length == 3 && parts[0].length == 4) {   // 2016-07-25
            y = int.parse (parts[0]); m = int.parse (parts[1]); day = int.parse (parts[2]);
        } else if (parts.length == 3 && parts[2].length == 4) {   // 07-25-2016
            m = int.parse (parts[0]); day = int.parse (parts[1]); y = int.parse (parts[2]);
            if (m > 12 && day <= 12) { var tmp = m; m = day; day = tmp; }  // 25-07-2016
        } else {
            return null;
        }
        if (y < 1990 || m < 1 || m > 12 || day < 1 || day > 31) return null;
        return new DateTime.utc (y, m, day, 0, 0, 0);
    }
}
