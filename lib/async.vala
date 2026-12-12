/*
 * Runs blocking work (file parsing, libflatpak calls) off the main loop.
 * The work runs on a shared thread pool and the caller resumes on the main
 * loop once it's done, with its result or its error.
 *
 *   var list = yield Async.run<GenericArray<Thing>> (() => parse (path));
 *   yield Async.exec (() => installation.add_remote (r, false, null));
 */
namespace SolusSM.Async {

    public delegate T Work<T> () throws Error;
    public delegate void VoidWork () throws Error;

    private delegate void JobFunc ();

    [Compact]
    private class Job {
        public JobFunc func;
        public Job (owned JobFunc func) { this.func = (owned) func; }
    }

    private ThreadPool<Job>? pool = null;
    private Mutex pool_mutex;

    private void submit (owned JobFunc func) {
        pool_mutex.lock ();
        {
            if (pool == null) {
                try {
                    // Not exclusive: idle threads are shared and reused.
                    pool = new ThreadPool<Job>.with_owned_data ((job) => job.func (), -1, false);
                } catch (ThreadError e) {
                    error ("cannot create the worker pool: %s", e.message);
                }
            }
            try {
                pool.add (new Job ((owned) func));
            } catch (ThreadError e) {
                error ("cannot queue work: %s", e.message);
            }
        }
        pool_mutex.unlock ();
    }

    /* Returns what work returns, or throws what it throws. */
    public async T run<T> (owned Work<T> work, Cancellable? cancellable = null) throws Error {
        cancellable?.set_error_if_cancelled ();
        T result = null;
        Error? err = null;
        SourceFunc resume = run.callback;
        submit (() => {
            try { result = work (); } catch (Error e) { err = e; }
            Idle.add ((owned) resume);
        });
        yield;
        if (err != null) throw err;
        return result;
    }

    public async void exec (owned VoidWork work, Cancellable? cancellable = null) throws Error {
        cancellable?.set_error_if_cancelled ();
        Error? err = null;
        SourceFunc resume = exec.callback;
        submit (() => {
            try { work (); } catch (Error e) { err = e; }
            Idle.add ((owned) resume);
        });
        yield;
        if (err != null) throw err;
    }
}
