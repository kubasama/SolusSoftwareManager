/* Past package operations and rolling back to them. */
namespace SolusSM {

    public class HistoryChange : Object {
        public string name { get; construct; }
        public string operation { get; set; default = ""; }   // install, upgrade, remove, downgrade, reinstall
        public string before { get; set; default = ""; }      // "" if newly installed
        public string after  { get; set; default = ""; }      // "" if removed

        public HistoryChange (string name) {
            Object (name: name);
        }
    }

    public class HistoryEntry : Object {
        public string backend_id { get; construct; }
        public int    id         { get; construct; }           // eopkg operation number
        public string kind       { get; set; default = ""; }   // upgrade, install, remove, takeback, snapshot, repo
        public DateTime? when    { get; set; default = null; }
        public GenericArray<HistoryChange> changes = new GenericArray<HistoryChange> ();
        /* Whether it's possible to go back to before this entry. */
        public bool can_roll_back { get; set; default = false; }

        public HistoryEntry (string backend_id, int id) {
            Object (backend_id: backend_id, id: id);
        }
    }

    /* What rolling back needs: older packages, and how many are already on disk. */
    public class RollbackCheck : Object {
        public int needed = 0;
        public int cached = 0;
        public GenericArray<HistoryChange> undone = new GenericArray<HistoryChange> ();
    }

    public interface HistoryProvider : Object {
        /* Newest first. */
        public abstract async GenericArray<HistoryEntry> list_history (Cancellable? c = null) throws Error;
        /* Returns the system to how it was before `entry`. */
        public abstract async RollbackCheck check_rollback (HistoryEntry entry, Cancellable? c = null) throws Error;
        public abstract async void roll_back (HistoryEntry entry, ProgressSink sink, Cancellable? c = null) throws Error;
    }
}
