/*
 * What snapd's changes report, as the two steps the other backends have:
 * Downloading, then Installing.
 *
 * snapd runs a change as many small tasks, several at once, and one snap can
 * be set up while another is still downloading. Downloading lasts until every
 * download is done; what is set up meanwhile only goes to the log. It never
 * goes back from Installing, also not for the next change of the same plan.
 */
namespace SolSM.Snap {

    internal class ChangeProgress : Object {
        private ProgressSink sink;
        private HashTable<string, string> names;      // snap -> what the app calls it
        private HashTable<string, uint64?> sizes;     // snap -> download size from the store
        private bool removing;
        /* Changes that run one after another, and which one this is. */
        public int parts = 1;
        public int part = 0;

        private Phase phase = Phase.QUEUED;
        private double shown = 0;                     // in this phase, never backwards
        private GenericSet<string> logged = new GenericSet<string> (str_hash, str_equal);
        private HashTable<string, bool> downloading = new HashTable<string, bool> (str_hash, str_equal);

        public ChangeProgress (ProgressSink sink, bool removing, GenericArray<Package> packages) {
            this.sink = sink;
            this.removing = removing;
            names = new HashTable<string, string> (str_hash, str_equal);
            sizes = new HashTable<string, uint64?> (str_hash, str_equal);
            foreach (var p in packages) {
                names.insert (p.pkg_ref.id, p.name);
                sizes.insert (p.pkg_ref.id, p.download_size);
            }
        }

        private void enter (Phase p) {
            if (phase == p || phase == Phase.INSTALLING) return;
            phase = p;
            shown = 0;
            sink.set_phase (p);
        }

        /* The snap a task's summary names ('Download snap "core24" ...'), "" for none. */
        private static string snap_in (string summary) {
            int a = summary.index_of ("\"");
            int b = a >= 0 ? summary.index_of ("\"", a + 1) : -1;
            return b > a + 1 ? summary.substring (a + 1, b - a - 1) : "";
        }

        private string name_of (string snap) {
            return names.lookup (snap) ?? snap;
        }

        /* One poll of a change. */
        public void update (string change_id, Json.Object change) {
            if (!change.has_member ("tasks") || change.get_null_member ("tasks")) return;
            // Not before there is a change: until then snapd may still be asking for the password.
            if (phase == Phase.QUEUED) enter (removing ? Phase.REMOVING : Phase.DOWNLOADING);
            int downloads = 0, downloaded = 0, linked = 0, to_link = 0, others = 0, others_done = 0;
            double bytes = 0, all_bytes = 0;
            string? doing = null, doing_download = null, starting = null;   // starting: no size yet

            var tasks = change.get_array_member ("tasks");
            for (uint i = 0; i < tasks.get_length (); i++) {
                var t = tasks.get_object_element (i);
                var id = change_id + ":" + t.get_string_member_with_default ("id", i.to_string ());
                var kind = t.get_string_member_with_default ("kind", "");
                var status = t.get_string_member_with_default ("status", "");
                var summary = t.get_string_member_with_default ("summary", "");
                var snap = snap_in (summary);
                bool finished = status == "Done";

                if ((status == "Doing" || finished) && !logged.contains (id)) {
                    logged.add (id);
                    sink.log_line (summary);
                }
                if (status == "Doing" && doing == null) doing = summary;

                if (kind != "download-snap" && kind != "download-component") {
                    others++;
                    if (finished) others_done++;
                    if (kind == "link-snap") { to_link++; if (finished) linked++; }
                    continue;
                }

                downloads++;
                if (finished) downloaded++;
                // snapd knows a size only once a download runs. Until then: the store's.
                int64 done = 0, total = 1;
                if (t.has_member ("progress")) {
                    var pr = t.get_object_member ("progress");
                    done = pr.get_int_member_with_default ("done", 0);
                    total = pr.get_int_member_with_default ("total", 1);
                }
                bool known = total > 1;
                double size = known ? (double) total : (double) (sizes.lookup (snap) ?? 0);
                size = double.max (size, 1);
                all_bytes += size;
                bytes += finished ? size : (known ? double.min ((double) done, size) : 0);

                if (status == "Doing" && !known && starting == null && snap != "") starting = name_of (snap);
                if (status == "Doing" && known) {
                    var name = name_of (snap);
                    if (!downloading.contains (id)) {
                        downloading.insert (id, true);
                        sink.item_started (name, total);
                    }
                    sink.item_progress (name, done);
                    if (doing_download == null)
                        doing_download = "%s  %s".printf (name, _("%s of %s").printf (format_size (done), format_size (total)));
                } else if (finished && downloading.contains (id) && downloading.lookup (id)) {
                    downloading.insert (id, false);
                    sink.item_finished (name_of (snap));
                }
            }

            if (!removing && downloaded == downloads && downloads + others_done > 0) enter (Phase.INSTALLING);
            double f;
            if (phase == Phase.DOWNLOADING) {
                f = all_bytes > 0 ? bytes / all_bytes : 0;
                if (parts == 1) sink.set_counts (downloaded, downloads);
            } else {
                int n = others + downloads;
                f = n > 0 ? (double) (others_done + downloaded) / n : 0;
                if (parts > 1) sink.set_counts (part, parts);
                else if (to_link > 0 && !removing) sink.set_counts (linked, to_link);
            }
            string? item = doing;
            if (phase == Phase.DOWNLOADING && starting != null) item = starting;
            if (doing_download != null) item = doing_download;
            if (item != null) sink.set_current_item (item);
            if (phase == Phase.DOWNLOADING && starting != null && doing_download == null && shown == 0 && f == 0) {
                sink.set_progress (-1);   // waiting for the store: moving, but no number
                return;
            }
            shown = double.max (shown, (part + f) / parts);
            sink.set_progress (double.min (shown, 1));
        }
    }
}
