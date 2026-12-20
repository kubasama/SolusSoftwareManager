/*
 * Runs ubuntu-sm-helper as root through pkexec and turns its JSON events into
 * ProgressSink calls. The request goes to its stdin; nothing goes on the command line.
 *
 * Permission: every run asks the user through polkit. The policy (data/) pins the helper's
 * path and requires an administrator's password each time, and there is no second helper
 * or action that skips it, refreshing the package lists included.
 *
 * Wayland: the helper is headless, so no display variable is passed or needed. Under
 * pkexec the helper gets a minimal environment, and not WAYLAND_DISPLAY, XDG_RUNTIME_DIR,
 * DISPLAY or XAUTHORITY; only the polkit action annotation allow_gui keeps the last two,
 * and polkit discourages it. The usual workaround, pkexec env WAYLAND_DISPLAY=... prog,
 * makes /usr/bin/env the program polkit authorizes, which then runs anything as root.
 * The password dialog is drawn by the session's polkit agent, which polkit finds through
 * the session and not through this process's environment, so it works on Wayland as it is.
 * The helper makes dpkg non-interactive itself, so no maintainer script needs a screen.
 *
 * For development and tests (nothing here can reach root):
 *   SOLUS_SM_PRETEND=1                 no pkexec; the helper only reports what it would do
 *   SOLUS_SM_UBUNTU_HELPER=/path       another helper, honoured with SOLUS_SM_PRETEND only
 */
namespace SolusSM.Ubuntu {

    public class HelperClient : Object {
        public string helper_path { get; private set; }
        /* Every line the helper printed. */
        public GenericArray<string> transcript { get; default = new GenericArray<string> (); }
        /* The variables the helper reported it runs with (names only). For tests. */
        public string[] helper_env { get; private set; default = {}; }

        private Error? reported = null;
        private bool finished_ok = false;
        private double last_fraction = -2;

        public HelperClient () {
            helper_path = Config.HELPER_PATH;
            var other = Environment.get_variable ("SOLUS_SM_UBUNTU_HELPER");
            if (other != null && pretend_mode ()) helper_path = other;
        }

        public static bool pretend_mode () {
            return Environment.get_variable ("SOLUS_SM_PRETEND") != null;
        }

        public async void run (Json.Node request, ProgressSink sink, Cancellable? c = null) throws Error {
            bool pretend = pretend_mode ();
            string[] argv = {};
            if (!pretend) argv += "pkexec";
            argv += helper_path;
            if (pretend) argv += "--pretend";

            c?.set_error_if_cancelled ();
            if (!FileUtils.test (helper_path, FileTest.IS_EXECUTABLE)) {
                throw new BackendError.FAILED ("Helper not found or not executable at %s", helper_path);
            }
            sink.set_phase (pretend ? Phase.QUEUED : Phase.AUTHORIZING);
            sink.log_line ("$ " + string.joinv (" ", argv));

            var proc = Compat.subprocess_newv (argv,
                SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);

            var gen = new Json.Generator ();
            gen.set_root (request);
            var req = gen.to_data (null);
            sink.log_line ("request: " + req);
            try {
                yield proc.get_stdin_pipe ().write_all_async (req.data, Priority.DEFAULT, null, null);
            } catch (Error e) {
                // The helper may have refused to start (pkexec dismissed): the exit code says why.
                debug ("writing the request: %s", e.message);
            }
            try { yield proc.get_stdin_pipe ().close_async (); } catch (Error e) { }

            reported = null;
            finished_ok = false;
            last_fraction = -2;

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
                // pkexec: 126 the dialog was dismissed, 127 not authorized
                if (!pretend && (code == 126 || code == 127)) {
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
                    if (line.strip () != "") sink.log_line (line);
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
            case "env":
                string[] names = {};
                var arr = ev.get_array_member ("names");
                if (arr != null) arr.foreach_element ((a, i, n) => names += n.get_string ());
                helper_env = names;
                break;

            case "phase":
                sink.set_phase (phase_for (ev.get_string_member_with_default ("op", "")));
                sink.set_progress (-1.0);
                last_fraction = -2;
                break;

            case "progress":
                var f = ev.get_double_member_with_default ("fraction", -1.0);
                // Events are throttled by the helper; a repeated value is not worth a redraw.
                if (f != last_fraction) {
                    last_fraction = f;
                    sink.set_progress (f < 0 ? -1.0 : double.min (f, 1.0));
                }
                break;

            case "item":
                sink.set_current_item (ev.get_string_member_with_default ("name", ""));
                break;

            case "label":
                var msg = ev.get_string_member_with_default ("msg", "");
                sink.set_current_item (msg);
                sink.log_line (msg);
                break;

            case "count":
                sink.set_counts ((int) ev.get_int_member_with_default ("done", 0),
                                 (int) ev.get_int_member_with_default ("total", 0));
                break;

            case "warning":
                sink.log_line (ev.get_string_member_with_default ("msg", ""));
                break;

            case "plan":
                sink.log_line ("plan accepted by the helper");
                break;

            case "done":
                finished_ok = true;
                break;

            case "error":
                reported = error_for (ev.get_string_member_with_default ("kind", "failed"),
                                      ev.get_string_member_with_default ("msg", ""));
                break;

            default:
                sink.log_line (line);
                break;
            }
        }

        private static Phase phase_for (string op) {
            switch (op) {
            case "install":  return Phase.INSTALLING;
            case "remove":   return Phase.REMOVING;
            default:         return Phase.DOWNLOADING;   // download and update
            }
        }

        private static Error error_for (string kind, string msg) {
            switch (kind) {
            case "locked":       return new BackendError.LOCKED ("%s", msg);
            case "network":      return new BackendError.NETWORK ("%s", msg);
            case "plan_changed":
            case "conflict":     return new BackendError.CONFLICT ("%s", msg);
            case "cancelled":    return new IOError.CANCELLED ("%s", msg);
            default:             return new BackendError.FAILED ("%s", msg);
            }
        }
    }
}
