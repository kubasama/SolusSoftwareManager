/* What a page from pages/ gets of the app (PageContext): the window's functions and its own badge. */
namespace SolSM.App {

    public class ModulePage : Object, PageContext {
        public PageProvider provider { get; construct; }
        /* Its name in the window's stack, apart from the app's own pages. */
        public string name { owned get { return "page-" + provider.id; } }

        private unowned MainWindow window;
        public signal void badge_changed (string text);

        public BackendRegistry registry { get { return window.registry; } }
        public bool busy { get { return window.busy; } }

        public ModulePage (PageProvider provider, MainWindow window) {
            Object (provider: provider);
            this.window = window;
        }

        public async bool run_task (MaintenanceTask task, TaskEstimate? estimate = null) {
            return yield window.run_module_task (task, estimate);
        }
        public void show_error (string message) { window.show_error (message); }
        public void show_toast (string message) { window.show_toast (message); }
        public void set_badge (string text) { badge_changed (text); }
    }
}
