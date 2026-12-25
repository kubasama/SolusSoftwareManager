/*
 * One step of the progress screen, made of several Flatpak transactions: each
 * installation (system, user) needs its own, but the user started one update.
 * Counts and bar go on from one transaction to the next, and never back.
 */
namespace SolSM.Fp {

    public class StageProgress : Object {
        private ProgressSink sink;
        private Phase phase;
        private int left;           // requested of the transactions still to come
        private int size = 0;       // operations of the running one
        private double shown = 0;
        /* Operations of the finished transactions. */
        public int done { get; private set; }

        /* requested: packages of all its transactions. before: what is counted as done from the start. */
        public StageProgress (ProgressSink sink, Phase phase, int requested, int before = 0) {
            this.sink = sink;
            this.phase = phase;
            left = requested;
            done = before;
        }

        /* A transaction for this many packages starts. Dependencies can make it more operations. */
        public void begin (int requested) {
            left -= requested;
            size = 0;
        }

        private int total () { return done + size + left; }

        /* `finished` of the transaction's `operations` are done. */
        public void counts (int finished, int operations) {
            size = operations;
            sink.set_phase (phase);
            sink.set_counts (done + finished, total ());
        }

        /* fraction: of the running transaction. */
        public void progress (double fraction) {
            if (total () == 0) return;
            shown = double.max (shown, (done + double.min (fraction, 1.0) * size) / total ());
            sink.set_progress (shown);
        }

        public void end () {
            done += size;
            size = 0;
        }
    }
}
