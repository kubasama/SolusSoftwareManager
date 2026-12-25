/*
 * Runs sol-sm-helper through pkexec and turns its JSON events into
 * ProgressSink calls. The request goes to its stdin.
 *
 * Repository changes, Third Party builds and package files go through sol-sm-trust, whose
 * polkit action asks for the password every time.
 *
 * For development and tests:
 *   SOL_SM_HELPER=/path/to/helper   use another helper (sol-sm-refresh and
 *                                   sol-sm-trust are expected next to it)
 *   SOL_SM_PRETEND=1                no pkexec, the helper only reports what it would do
 *   SOL_SM_DRY_RUN=1                eopkg resolves but changes nothing (needs root)
 *   SOL_SM_HELPER_DIRECT=1          skip pkexec
 */
namespace SolSM.Eopkg {

    public class HelperClient : Object {
        public const string DEFAULT_PATH = Eopkg.Config.HELPER_PATH;

        public string helper_path { get; set; }
        /* Every line the helper printed. */
        public GenericArray<string> transcript { get; default = new GenericArray<string> (); }

        // Progress within the current phase
        private int64 phase_total = 0;     // 0 if eopkg gave no total
        private int   phase_items = 0;
        private string phase_op = "";
        private HashTable<string, int64?> item_total = new HashTable<string, int64?> (str_hash, str_equal);
        private GenericArray<string> active = new GenericArray<string> ();   // files downloading now, in start order
        /* Bytes the plan expects to download. When known, the download bar follows the bytes. */
        public int64 download_total = 0;   // the file whose bytes are shown while downloading
        private double bytes_fraction = 0;   // never goes backwards in a phase
        private int   items_done = 0;
        private HashTable<string, int64?> item_completed = new HashTable<string, int64?> (str_hash, str_equal);
        /* Sum of item_completed, kept up to date instead of added up per event. */
        private int64 completed_sum = 0;
        private Error? reported = null;
        private bool finished_ok = false;
        /* With PLAN_CHANGED: what eopkg would do that the request didn't expect. */
        public string[] unplanned_install { get; private set; default = {}; }
        public string[] unplanned_upgrade { get; private set; default = {}; }
        public string[] unplanned_remove { get; private set; default = {}; }
        /* The helper's verify report. */
        public Json.Object? verify_report { get; private set; default = null; }

        public HelperClient () {
            helper_path = Environment.get_variable ("SOL_SM_HELPER") ?? DEFAULT_PATH;
        }

        public static bool pretend_mode () {
            return Environment.get_variable ("SOL_SM_PRETEND") != null;
        }

        static bool direct_mode () {
            return pretend_mode () || Environment.get_variable ("SOL_SM_HELPER_DIRECT") != null;
        }

        /* The refresh-only helper sits next to the full one. */
        public string refresh_path () {
            var env = Environment.get_variable ("SOL_SM_REFRESH");
            if (env != null) return env;
            return sibling ("sol-sm-refresh", Config.REFRESH_PATH);
        }

        /* The helper for repository and Third Party requests. */
        public string trust_path () {
            return sibling ("sol-sm-trust", Config.TRUST_PATH);
        }

        private string sibling (string name, string installed) {
            if (Environment.get_variable ("SOL_SM_HELPER") != null)
                return Path.build_filename (Path.get_dirname (helper_path), name);
            return installed;
        }

        /* Requests that bring in software from outside the repository. */
        public static bool needs_trust (Json.Node? request) {
            if (request == null || request.get_node_type () != Json.NodeType.OBJECT) return false;
            var o = request.get_object ();
            return o.has_member ("repo") || o.has_member ("third_party") || o.has_member ("install_files");
        }

        /*
         * What the helper says about the installed eopkg, without root: "version",
         * "state" ("tested", "untested" or "unknown") and "unfinished", whether the
         * last change was interrupted. Empty if there is no answer.
         */
        public async Json.Object eopkg_state () {
            try {
                var r = yield Command.run ({ helper_path, "--eopkg-version" });
                if (r.status == 0) return JsonUtil.parse_object (r.output);
            } catch (Error e) {
                debug ("eopkg version: %s", e.message);
            }
            return new Json.Object ();
        }

        /* Whether a refresh runs without a password prompt (the refresh helper's polkit policy allows it). */
        public bool refresh_is_silent () {
            if (direct_mode ()) return true;
            return refresh_path () == Config.REFRESH_PATH
                && FileUtils.test (Config.POLICY_PATH, FileTest.EXISTS)
                && FileUtils.test (Config.REFRESH_PATH, FileTest.IS_EXECUTABLE);
        }

        /* Updates the repo index through the refresh helper. */
        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            if (pretend_mode ()) {
                var b = new Json.Builder ();
                b.begin_object ().set_member_name ("maintenance").begin_array ()
                 .add_string_value ("update-repo").end_array ().end_object ();
                yield run (b.get_root (), sink, c);
            } else {
                yield run (null, sink, c, true);
            }
        }

        /* refresh_only runs sol-sm-refresh, which takes no request. */
        public async void run (Json.Node? request, ProgressSink sink, Cancellable? c = null,
                               bool refresh_only = false) throws Error {
            string[] argv = {};
            bool pretend = pretend_mode ();
            bool direct = direct_mode ();
            string program = needs_trust (request) ? trust_path () : helper_path;
            if (refresh_only && !direct) program = refresh_path ();
            if (!direct) argv += "pkexec";
            argv += program;
            if (pretend) argv += "--pretend";
            if (refresh_only && direct) argv += "--refresh-only";
            if (!refresh_only && Environment.get_variable ("SOL_SM_DRY_RUN") != null) argv += "--dry-run";

            c?.set_error_if_cancelled ();
            if (!FileUtils.test (program, FileTest.IS_EXECUTABLE)) {
                throw new BackendError.FAILED ("Helper not found or not executable at %s (set SOL_SM_HELPER or install it)",
                                               program);
            }
            sink.set_phase (direct ? Phase.QUEUED : Phase.AUTHORIZING);
            sink.log_line ("$ " + string.joinv (" ", argv));

            var proc = Compat.subprocess_newv (argv,
                SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);

            // Send the request and close stdin so the helper starts.
            if (request != null) {
                var gen = new Json.Generator ();
                gen.set_root (request);
                var req = gen.to_data (null);
                sink.log_line ("request: " + req);
                yield proc.get_stdin_pipe ().write_all_async (req.data, Priority.DEFAULT, null, null);
            }
            yield proc.get_stdin_pipe ().close_async ();

            reset ();
            // stdout has the events, stderr goes to the log only.
            bool events_done = false, waiting = false;
            SourceFunc resume = run.callback;
            read_events.begin (new DataInputStream (proc.get_stdout_pipe ()), sink, (o, r) => {
                read_events.end (r);
                events_done = true;
                if (waiting) Idle.add ((owned) resume);
            });
            yield read_stderr (new DataInputStream (proc.get_stderr_pipe ()), sink);
            if (!events_done) {
                waiting = true;
                yield;
            }
            yield proc.wait_async (null);

            if (reported != null) throw reported;

            if (proc.get_if_exited ()) {
                int code = proc.get_exit_status ();
                // pkexec: 126 dialog dismissed, 127 not authorized
                if (!direct && (code == 126 || code == 127)) {
                    throw new BackendError.NOT_AUTHORIZED (_("Authorization was canceled or denied"));
                }
                if (code != 0 || !finished_ok) {
                    throw new BackendError.FAILED ("Helper exited with code %d without finishing", code);
                }
            } else {
                throw new BackendError.FAILED ("Helper was killed");
            }
        }

        private async void read_stderr (DataInputStream s, ProgressSink sink) {
            try {
                string? line;
                while ((line = yield s.read_line_utf8_async ()) != null) {
                    transcript.add ("stderr: " + line);
                    var clean = plain (line);
                    if (clean.strip () != "") sink.log_line (clean);
                }
            } catch (Error e) { /* pipe closed */ }
        }

        private async void read_events (DataInputStream s, ProgressSink sink) {
            try {
                string? line;
                while ((line = yield s.read_line_utf8_async ()) != null) {
                    transcript.add (line);
                    handle_line (line, sink);
                }
            } catch (Error e) {
                reported = new BackendError.FAILED ("Reading helper output failed: %s", e.message);
            }
        }

        /* Compiled once: plain () runs for every line of output. */
        private static Regex? esc_re = null;
        private static Regex? ctl_re = null;

        /* Removes terminal escapes and control characters, which show up as junk like "(B". */
        public static string plain (string s) {
            if (!("\x1b" in s) && !has_control (s)) return s;
            try {
                if (esc_re == null) {
                    esc_re = new Regex ("\\x1b(?:\\[[0-?]*[ -/]*[@-~]|\\][^\\x07\\x1b]*(?:\\x07|\\x1b\\\\)|[()*+][0-9A-Za-z]|[@-Z\\\\-_])",
                                       RegexCompileFlags.OPTIMIZE);
                    ctl_re = new Regex ("[\\x00-\\x08\\x0b-\\x1f\\x7f]", RegexCompileFlags.OPTIMIZE);
                }
                var esc = esc_re;
                var ctl = ctl_re;
                var t = esc.replace (s, -1, 0, "");
                var parts = t.split ("\r");
                if (parts.length > 1) {   // a redrawn line, keep the last version
                    t = "";
                    for (int i = parts.length - 1; i >= 0 && t == ""; i--) t = parts[i];
                }
                return ctl.replace (t, -1, 0, "");
            } catch (RegexError e) {
                return s;
            }
        }

        private static bool has_control (string s) {
            for (int i = 0; i < s.length; i++) {
                var c = (uint8) s[i];
                if ((c < 0x20 && c != '\t' && c != '\n') || c == 0x7f) return true;
            }
            return false;
        }

        /* State from a previous run must not leak into the next one. */
        private void reset () {
            reported = null;
            finished_ok = false;
            phase_total = 0;
            phase_items = 0;
            phase_op = "";
            items_done = 0;
            completed_sum = 0;
            bytes_fraction = 0;
            item_total.remove_all ();
            item_completed.remove_all ();
            active.remove_range (0, active.length);
        }

        /* Sets an item's byte count and keeps completed_sum in step. */
        private void set_completed (string name, int64 bytes) {
            int64? old = item_completed.lookup (name);
            completed_sum += bytes - (old ?? 0);
            item_completed.insert (name, bytes);
        }

        /* Handles one event line. Public for tests. */
        public void handle_line (string line, ProgressSink sink) {
            Json.Object ev;
            try {
                var p = new Json.Parser ();
                p.load_from_data (line);
                ev = p.get_root ().get_object ();
                if (ev == null) throw new BackendError.FAILED ("not an object");
            } catch (Error e) {
                sink.log_line (line);   // not JSON, plain output
                return;
            }

            switch (ev.get_string_member_with_default ("ev", "")) {
            case "step":
                var pk = ev.get_array_member ("packages");
                string[] n = {};
                if (pk != null) pk.foreach_element ((a, i, node) => n += node.get_string ());
                var step = ev.get_string_member_with_default ("step", "");
                string item = step;
                if (n.length > 0) item = "%s: %s".printf (step, string.joinv (", ", n));
                sink.set_current_item (item);
                sink.log_line ("== " + step + (n.length > 0 ? " " + string.joinv (" ", n) : ""));
                break;

            case "phase":
                var op = ev.get_string_member_with_default ("op", "");
                phase_op = op;
                sink.set_phase (phase_for (op));
                phase_items = (int) ev.get_int_member_with_default ("items", 0);
                phase_total = ev.get_null_member ("total") ? 0 : ev.get_int_member_with_default ("total", 0);
                items_done = 0;
                item_completed.remove_all ();
                completed_sum = 0;
                item_total.remove_all ();
                bytes_fraction = 0;
                active.remove_range (0, active.length);
                sink.set_progress (phase_items > 0 || phase_total > 0 ? 0.0 : -1.0);
                sink.set_counts (0, op == "download" || op == "build" || op == "verify" ? phase_items : 0);
                break;

            case "item":
                var name = ev.get_string_member_with_default ("name", "");
                if (!item_completed.contains (name)) set_completed (name, 0);
                var t = ev.get_null_member ("total") ? 0 : ev.get_int_member_with_default ("total", 0);
                if (t > 0) item_total.insert (name, t);
                if (phase_op != "download") sink.set_current_item (name);
                sink.item_started (name, t);
                break;

            case "progress":
                var pname = ev.get_string_member_with_default ("name", "");
                var done = ev.get_int_member_with_default ("completed", 0);
                set_completed (pname, done);
                sink.item_progress (pname, done);
                if (phase_op == "download") {
                    bool known = false;
                    for (uint i = 0; i < active.length; i++) if (active[i] == pname) { known = true; break; }
                    if (!known) active.add (pname);
                    show_downloads (sink);
                    if (bytes_total () > 0) { download_bytes (sink); break; }
                }
                // Overall progress from units (bytes, files) when eopkg gave a total.
                if (phase_total > 0) update_fraction (sink);
                break;

            case "label":      // what's happening now, e.g. "Updating icon theme cache"
                sink.set_current_item (plain (ev.get_string_member_with_default ("msg", "")));
                break;

            case "count":      // items done in this phase, total 0 if unknown
                sink.set_counts ((int) ev.get_int_member_with_default ("done", 0),
                                 (int) ev.get_int_member_with_default ("total", 0));
                break;

            case "fetch":      // a Third Party build downloading the vendor's file
                var file = plain (ev.get_string_member_with_default ("file", ""));
                var pct = (int) ev.get_int_member_with_default ("percent", -1);
                if (pct < 0 || pct > 100) {
                    /* Translators: a file a Third Party app is built from, being downloaded. */
                    sink.set_current_item (_("Downloading %s").printf (file));
                    break;
                }
                /* Translators: the vendor's file a Third Party app is built from, and how much of it is downloaded. */
                sink.set_current_item (_("Downloading %s · %d%%").printf (file, pct));
                if (phase_items > 0) sink.set_progress (double.min (1.0, (items_done + pct / 100.0) / phase_items));
                break;

            case "fraction":   // progress of a phase without items (verify)
                sink.set_progress (double.min (1.0, double.max (0.0, ev.get_double_member_with_default ("value", 0.0))));
                break;

            case "item_done":
                items_done++;
                if (phase_items > 0 && phase_op != "install") sink.set_counts (items_done, phase_items);
                var fname = ev.get_string_member_with_default ("name", "");
                sink.item_finished (fname);
                if (phase_op == "download") {
                    for (uint i = 0; i < active.length; i++) if (active[i] == fname) { active.remove_index (i); break; }
                    var ft = item_total.lookup (fname);
                    if (ft != null) set_completed (fname, ft);
                    show_downloads (sink);
                    if (bytes_total () > 0) { download_bytes (sink); break; }
                }
                update_fraction (sink);
                break;

            case "log":
                var lvl = ev.get_string_member_with_default ("level", "info");
                var msg = ev.get_string_member_with_default ("msg", "");
                string text = plain (msg);
                if (lvl != "info") text = "[%s] %s".printf (lvl, text);
                sink.log_line (text);
                break;

            case "verify":
                verify_report = ev;
                break;

            case "pretend":
                sink.log_line ("[pretend] " + ev.get_string_member_with_default ("call", ""));
                break;

            case "error":
                var kind = ev.get_string_member_with_default ("kind", "");
                var msg = ev.get_string_member_with_default ("msg", "unknown error");
                sink.log_line ("[error] " + msg);
                switch (kind) {
                case "locked":   reported = new BackendError.LOCKED ("%s", msg); break;
                case "unsure":   reported = new BackendError.UNSURE ("%s", msg); break;
                case "unplanned":
                    unplanned_install = JsonUtil.strings (ev, "install");
                    unplanned_upgrade = JsonUtil.strings (ev, "upgrade");
                    unplanned_remove = JsonUtil.strings (ev, "remove");
                    reported = new BackendError.PLAN_CHANGED ("%s", msg);
                    break;
                case "not_root": reported = new BackendError.NOT_AUTHORIZED ("%s", msg); break;
                default:         reported = new BackendError.FAILED ("%s", msg); break;
                }
                break;

            case "done":
                finished_ok = ev.get_boolean_member_with_default ("ok", false);
                sink.set_progress (1.0);
                break;
            }
        }


        /* Total bytes of the download phase: eopkg's own, else the plan's. 0 if unknown. */
        private int64 bytes_total () {
            return phase_total > 0 ? phase_total : download_total;
        }

        /*
         * One line for the whole download: the oldest file still downloading,
         * how many others run with it, and the bytes of the whole phase, as
         * "firefox 146.0-1 + 3 more  119.6 MB of 693.1 MB".
         */
        private void show_downloads (ProgressSink sink) {
            if (active.length == 0) return;
            var what = short_name (active[0]);
            if (active.length > 1) what = ngettext ("%s + %d more", "%s + %d more", active.length - 1)
                                          .printf (what, (int) active.length - 1);
            int64 got = completed_sum;
            var bytes = bytes_total () > 0 ? _("%s of %s").printf (format_size (got), format_size (bytes_total ()))
                                           : format_size (got);
            sink.set_current_item ("%s  %s".printf (what, bytes));
        }

        /* "(Solus) firefox 146.0-1" -> "firefox 146.0-1" */
        private static string short_name (string item) {
            if (item.has_prefix ("(")) {
                int close = item.index_of (") ");
                if (close > 0) return item.substring (close + 2);
            }
            return item;
        }

        /* Download progress as bytes so far over the total. */
        private void download_bytes (ProgressSink sink) {
            double f = double.min (1.0, (double) completed_sum / bytes_total ());
            if (f > bytes_fraction) { bytes_fraction = f; sink.set_progress (f); }
        }

        private void update_fraction (ProgressSink sink) {
            if (phase_total > 0) {
                sink.set_progress (double.min (1.0, (double) completed_sum / phase_total));
            } else if (phase_items > 0) {
                sink.set_progress (double.min (1.0, (double) items_done / phase_items));
            }
        }

        private static Phase phase_for (string op) {
            switch (op) {
            case "download": case "update-repo":
                return Phase.DOWNLOADING;
            case "build":
                return Phase.BUILDING;
            case "verify":
                return Phase.CHECKING;
            case "remove":
                return Phase.REMOVING;
            case "configure": case "system-conf":
                return Phase.CONFIGURING;
            default:  // install, reinstall, upgrade, downgrade, snapshot
                return Phase.INSTALLING;
            }
        }
    }
}
