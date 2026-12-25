/*
 * Pages: extra views in the sidebar, such as a distribution upgrade. A module
 * of its own in pages/. This is the only contract that needs GTK, so it's a
 * library of its own (solsm-gtk): backends, notes and the notifier don't get it.
 *
 * A module registers a PageProvider (PageRegistry.register). The app adds its
 * row to the sidebar and opens its widget.
 */
namespace SolSM {

    /* What a page may ask of the app. */
    public interface PageContext : Object {
        /* The package managers of this system. */
        public abstract BackendRegistry registry { get; }
        /* A change or an update check is running. */
        public abstract bool busy { get; }

        /*
         * Asks for confirmation, then runs the task with the progress screen,
         * the log and Try Again, like the tasks on the Maintenance page. Every
         * page reloads afterwards. Only one change runs at a time. True if the
         * task ran and succeeded. For a restart afterwards: MaintenanceTask.needs_restart ().
         */
        public abstract async bool run_task (MaintenanceTask task, TaskEstimate? estimate = null);
        public abstract void show_error (string message);
        public abstract void show_toast (string message);
        /* Short text next to the page's name in the sidebar, "" for none. */
        public abstract void set_badge (string text);
    }

    public interface PageProvider : Object {
        /* Unique among the page modules: "dist-upgrade". */
        public abstract string id { get; }
        /* The row in the sidebar. An icon of its own can be added with Gtk.IconTheme.add_resource_path. */
        public abstract string title { get; }
        public abstract string icon_name { get; }

        /* Whether the page is for this system. Asked once, at start; look at the system (Environment.get_os_info). */
        public abstract bool is_available ();

        /* The page. Called once, when the window is made: don't load anything here. */
        public abstract Gtk.Widget create (PageContext context);

        /* Fills the page: when the package lists are loaded and after every change. Never throws. */
        public virtual async void reload () {}
    }

    public class PageRegistry : Object {
        private GenericArray<PageProvider> pages = new GenericArray<PageProvider> ();

        /* Adds p if it is for this system. */
        public void register (PageProvider p) {
            foreach (var x in pages) {
                if (x.id != p.id) continue;
                warning ("two pages with the id %s, the second is ignored", p.id);
                return;
            }
            if (p.is_available ()) pages.add (p);
        }

        public PageProvider[] providers () {
            PageProvider[] r = {};
            foreach (var p in pages) r += p;
            return r;
        }
    }
}
