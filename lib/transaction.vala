/*
 * A queued plan with its live state, and the queue that runs them. The UI
 * binds to the properties and listens to `log` for the details view.
 */
namespace SolusSM {

    public class Transaction : Object, ProgressSink {
        private static uint next_id = 1;

        public uint    id           { get; private set; }
        public Plan    plan         { get; construct; }
        public Backend backend      { get; construct; }
        public Phase   phase        { get; private set; default = Phase.QUEUED; }
        public double  fraction     { get; private set; default = -1.0; }
        public string? current_item { get; private set; default = null; }
        public Error?  error        { get; private set; default = null; }
        public Cancellable cancellable { get; default = new Cancellable (); }

        /* Raw output lines for the details view. */
        public signal void log (string line);
        /* Everything logged so far, for views that subscribe late. */
        public GenericArray<string> log_history { get; default = new GenericArray<string> (); }
        /* Emitted once when the transaction ends. */
        public signal void done ();

        public Transaction (Backend backend, Plan plan) {
            Object (backend: backend, plan: plan);
            id = next_id++;
        }

        public void cancel () {
            cancellable.cancel ();
        }

        /* ProgressSink */
        public void set_phase (Phase p)          { phase = p; }
        public void set_progress (double f)      { fraction = f; }
        public void set_current_item (string? s) { current_item = s; }
        public void log_line (string line)       { log_history.add (line); log (line); }

        /* Per-file progress, passed on to the UI. */
        public signal void file_started (string name, int64 total);
        public signal void file_progress (string name, int64 completed);
        public signal void file_finished (string name);
        public void item_started (string name, int64 total)   { file_started (name, total); }
        public void item_progress (string name, int64 completed) { file_progress (name, completed); }
        public void item_finished (string name)               { file_finished (name); }

        public signal void counts_changed (int done, int total);
        public int counts_done  { get; private set; default = 0; }
        public int counts_total { get; private set; default = 0; }
        public void set_counts (int done, int total) {
            counts_done = done;
            counts_total = total;
            counts_changed (done, total);
        }

        internal void finish (Error? e) {
            if (e == null) {
                phase = Phase.FINISHED;
            } else if (e is IOError.CANCELLED) {
                phase = Phase.CANCELLED;
            } else {
                error = e;
                phase = Phase.FAILED;
            }
            fraction = 1.0;
            current_item = null;
            done ();
        }
    }

    /*
     * Runs transactions one at a time. If the package manager is locked by
     * another program, the transaction waits and retries.
     */
    public class TransactionQueue : Object {
        public uint lock_retry_seconds { get; set; default = 3; }
        public uint lock_max_retries   { get; set; default = 100; } // ~5 min

        private Queue<Transaction> pending = new Queue<Transaction> ();
        public Transaction? current { get; private set; default = null; }

        public signal void added (Transaction t);
        public signal void started (Transaction t);
        public signal void finished (Transaction t);
        /* Emitted when the queue is empty again. */
        public signal void idle ();

        public Transaction enqueue (Backend backend, Plan plan) {
            var t = new Transaction (backend, plan);
            pending.push_tail (t);
            added (t);
            if (current == null) {
                run_next.begin ();
            }
            return t;
        }

        private async void run_next () {
            while ((current = pending.pop_head ()) != null) {
                var t = current;
                started (t);
                Error? err = null;
                try {
                    yield run_with_lock_retry (t);
                } catch (Error e) {
                    err = e;
                }
                t.finish (err);
                finished (t);
            }
            idle ();
        }

        private async void run_with_lock_retry (Transaction t) throws Error {
            for (uint attempt = 0; ; attempt++) {
                if (t.cancellable.is_cancelled ()) {
                    throw new IOError.CANCELLED ("Cancelled");
                }
                try {
                    yield t.backend.execute (t.plan, t, t.cancellable);
                    return;
                } catch (BackendError.LOCKED e) {
                    if (attempt >= lock_max_retries) {
                        throw e;
                    }
                    t.set_phase (Phase.WAITING_FOR_LOCK);
                    t.set_current_item (_("Waiting for another package manager to finish…"));
                    yield sleep_cancellable (lock_retry_seconds, t.cancellable);
                }
            }
        }

        private static async void sleep_cancellable (uint seconds, Cancellable c) throws Error {
            uint src = 0;
            ulong handler = 0;
            SourceFunc cb = sleep_cancellable.callback;
            src = Timeout.add_seconds (seconds, () => { src = 0; cb (); return Source.REMOVE; });
            handler = c.connect (() => {
                Idle.add (() => {
                    if (src != 0) { Source.remove (src); src = 0; cb (); }
                    return Source.REMOVE;
                });
            });
            yield;
            c.disconnect (handler);
            c.set_error_if_cancelled ();
        }
    }
}
