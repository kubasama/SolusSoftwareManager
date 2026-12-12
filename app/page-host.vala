/*
 * What the pages and dialogs may ask of the window. They get this instead
 * of the window itself, so they can't reach into its widgets or each other.
 */
namespace SolusSM.App {

    public interface PageHost : Object {
        public abstract BackendRegistry registry { get; }
        public abstract Settings settings { get; }
        public abstract HistoryModel history_model { get; }
        /* Something is changing the system. */
        public abstract bool working { get; }
        /* A change or an update check is running. */
        public abstract bool busy { get; }

        public abstract async void apply (PackageAction[] actions, Operation op);
        public abstract async void run_task (MaintenanceTask task, TaskEstimate? estimate);
        public abstract async void run_rollback (HistoryProvider hp, HistoryEntry entry);
        /* Installs wait while the backend has pending updates. */
        public abstract bool install_blocked (Package p);

        public abstract async void show_details (Package p, AppGroup? group = null);
        public abstract void show_history ();
        /* Reloads the pages after sources changed. */
        public abstract async void reload_after_sources ();
    }
}
