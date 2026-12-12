/*
 * Runs a backend's load work one at a time. A load asked for while one runs
 * waits for a fresh run after it, so a reload after a change never ends
 * with data older than the change. Several requests meanwhile share that
 * one extra run.
 */
namespace SolusSM {

    public class LoadGate : Object {
        private Async.VoidWork work;
        private bool running = false;
        private bool wanted = false;
        private Error? last_error = null;
        private signal void finished ();

        public LoadGate (owned Async.VoidWork work) {
            this.work = (owned) work;
        }

        public bool is_running () { return running; }

        public async void load (Cancellable? c = null) throws Error {
            c?.set_error_if_cancelled ();
            if (running) {
                wanted = true;
                SourceFunc resume = load.callback;
                ulong id = finished.connect (() => Idle.add ((owned) resume));
                yield;
                disconnect (id);
                if (last_error != null) throw last_error.copy ();
                return;
            }
            running = true;
            do {
                wanted = false;
                try {
                    yield Async.exec (() => work ());
                    last_error = null;
                } catch (Error e) {
                    last_error = e;
                }
            } while (wanted);
            running = false;
            finished ();
            if (last_error != null) throw last_error.copy ();
        }
    }
}
