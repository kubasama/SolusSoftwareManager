/*
 * eopkg's operation history.
 *
 *   /var/lib/eopkg/history/NNN_<type>.xml
 *   <PISI><Operation type="upgrade" date="2026-11-28" time="02:10">
 *     <Package operation="upgrade">
 *       <Name>firefox</Name>
 *       <Before version="139.0" release="301" build=""/>
 *       <After version="140.0" release="302" build=""/>
 *     </Package> …
 *     <Repo><Operation>add</Operation><Name>…</Name><Uri>…</Uri></Repo>
 *   </Operation></PISI>
 *
 * Rolling back is eopkg takeback to the operation before. It needs the older
 * packages from the cache or the mirror.
 */
namespace SolusSM.Eopkg {

    public class HistoryReader : Object {
        private string dir;

        public HistoryReader (string dir) {
            this.dir = dir;
        }

        /* Newest first. Files that don't parse are skipped. */
        public GenericArray<HistoryEntry> read_all (string backend_id) {
            var r = new GenericArray<HistoryEntry> ();
            string[] names = {};
            try {
                var d = Dir.open (dir);
                string? n;
                while ((n = d.read_name ()) != null) if (n.has_suffix (".xml")) names += n;
            } catch (Error e) {
                return r;
            }
            var local = new TimeZone.local ();
            foreach (var n in names) {
                int id = int.parse (n.split ("_")[0]);
                if (id <= 0) continue;
                var entry = new HistoryEntry (backend_id, id);
                var under = n.index_of ("_");
                entry.kind = under > 0 ? n.substring (under + 1, n.length - under - 5) : "";
                try {
                    new OperationParser (entry, local).parse_file (Path.build_filename (dir, n));
                    r.add (entry);
                } catch (Error e) {
                    debug ("history %s: %s", n, e.message);
                }
            }
            r.sort ((a, b) => b.id - a.id);
            int oldest = r.length > 0 ? r[r.length - 1].id : 0;
            foreach (var e in r) e.can_roll_back = e.id > oldest && e.changes.length > 0;
            return r;
        }
    }

    /* One history file into its HistoryEntry. */
    internal class OperationParser : XmlReader {
        private HistoryEntry entry;
        private TimeZone zone;
        /* The <Package> being read. Its name comes last, so the change is made at its end. */
        private bool in_package = false;
        private string name = "";
        private string operation = "";
        private string before = "";
        private string after = "";

        public OperationParser (HistoryEntry entry, TimeZone zone) {
            this.entry = entry;
            this.zone = zone;
        }

        private static string version ([CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) {
            var v = attr (names, values, "version") ?? "";
            var rel = attr (names, values, "release") ?? "";
            if (v == "") return "";
            return rel != "" ? "%s-%s".printf (v, rel) : v;
        }

        protected override void start (string el, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) throws MarkupError {
            unowned string p = parent ();
            if (el == "Operation" && p == "PISI") {
                var kind = attr (names, values, "type");
                if (kind != null) entry.kind = kind;
                var date = attr (names, values, "date") ?? "";
                var time = attr (names, values, "time") ?? "00:00";
                if (date != "")
                    entry.when = new DateTime.from_iso8601 ("%sT%s:00".printf (date, time.length == 5 ? time : "00:00"), zone);
            } else if (el == "Package" && p == "Operation") {
                in_package = true;
                name = before = after = "";
                operation = attr (names, values, "operation") ?? "";
            } else if (el == "Before" && in_package) {
                before = version (names, values);
            } else if (el == "After" && in_package) {
                after = version (names, values);
            }
        }

        protected override void end (string el) throws MarkupError {
            if (!in_package) return;
            if (el == "Name" && parent () == "Package") {
                name = text ();
            } else if (el == "Package") {
                in_package = false;
                if (name == "") return;
                var c = new HistoryChange (name);
                c.before = before;
                c.after = after;
                c.operation = operation != "" ? operation : before == "" ? "install" : after == "" ? "remove" : "upgrade";
                entry.changes.add (c);
            }
        }
    }
}
