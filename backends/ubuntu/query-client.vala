/*
 * Talks to ubuntu-sm-query, one process for the whole session.
 *
 * It is started on first use, runs as the user, and answers one JSON line per request
 * (see helper/ubuntu-sm-query). A new process per request would pay half a second
 * to a second to open apt's cache every time; the running one searches in milliseconds.
 *
 * Requests are answered in order, one at a time. A request that is canceled after it
 * was sent still has its answer read, otherwise the next caller would get it.
 */
namespace SolusSM.Ubuntu {

    /* A caller waiting its turn. Vala can't hold a closure in a Queue directly. */
    private class Waiter {
        public SourceFunc resume;
        public Waiter (owned SourceFunc resume) { this.resume = (owned) resume; }
    }

    internal class QueryClient : Object {
        private string path;
        private Subprocess? proc = null;
        private DataInputStream? replies = null;
        private int next_id = 1;
        private bool in_use = false;
        private Queue<Waiter> waiting = new Queue<Waiter> ();

        public QueryClient (string path) {
            this.path = path;
        }

        private void ensure_running () throws Error {
            // A process that died is dropped by stop() when a call finds out, so a live one is reused.
            if (proc != null) return;
            if (!FileUtils.test (path, FileTest.IS_EXECUTABLE)) {
                throw new BackendError.FAILED ("Query helper not found or not executable at %s", path);
            }
            // stderr is inherited: Python's complaints show up where the app was started.
            proc = Compat.subprocess_newv ({ path, "serve" }, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE);
            replies = new DataInputStream (proc.get_stdout_pipe ());
        }

        /* Ends the process; the next call starts a new one. */
        public void stop () {
            if (proc != null) proc.force_exit ();
            proc = null;
            replies = null;
        }

        /* Runs one command and returns its result. */
        public async Json.Node call (string cmd, string[] args = {}, Cancellable? c = null) throws Error {
            while (in_use) {
                waiting.push_tail (new Waiter (call.callback));
                yield;
            }
            in_use = true;
            try {
                c?.set_error_if_cancelled ();
                ensure_running ();

                int id = next_id++;
                var b = new Json.Builder ();
                b.begin_object ();
                b.set_member_name ("id").add_int_value (id);
                b.set_member_name ("cmd").add_string_value (cmd);
                b.set_member_name ("args").begin_array ();
                foreach (var a in args) b.add_string_value (a);
                b.end_array ().end_object ();
                var gen = new Json.Generator ();
                gen.set_root (b.get_root ());
                var line = gen.to_data (null) + "\n";

                string? reply = null;
                try {
                    yield proc.get_stdin_pipe ().write_all_async (line.data, Priority.DEFAULT, null, null);
                    reply = yield replies.read_line_utf8_async ();
                } catch (Error e) {
                    stop ();
                    throw new BackendError.FAILED ("Query helper failed: %s", e.message);
                }
                if (reply == null) {
                    stop ();
                    throw new BackendError.FAILED ("Query helper ended without answering %s", cmd);
                }

                var parser = new Json.Parser ();
                parser.load_from_data (reply);
                var root = parser.get_root ().get_object ();
                if (!root.get_boolean_member_with_default ("ok", false)) {
                    throw new BackendError.FAILED ("%s", root.get_string_member_with_default ("error", "query failed"));
                }
                if (root.get_int_member_with_default ("id", -1) != id) {
                    stop ();
                    throw new BackendError.FAILED ("Query helper answered out of order");
                }
                return root.get_member ("result").copy ();
            } finally {
                in_use = false;
                var next = waiting.pop_head ();
                if (next != null) {
                    SourceFunc go = (owned) next.resume;
                    Idle.add ((owned) go);
                }
            }
        }
    }
}
