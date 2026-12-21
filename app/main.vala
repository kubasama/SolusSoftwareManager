/* The GTK3 app. The app id is a placeholder until the project has a final name. */
namespace SolusSM.App {

    /*
     * Reports on stderr when the main loop is blocked for over a second.
     * A timer ticks every 100 ms and a thread watches the tick.
     */
    namespace Watchdog {
        private int last_tick = 0;   // ms since start

        private int now_ms () { return (int) (get_monotonic_time () / 1000 - start_ms); }
        private int64 start_ms = 0;

        public void start () {
            start_ms = get_monotonic_time () / 1000;
            Timeout.add (100, () => { AtomicInt.set (ref last_tick, now_ms ()); return Source.CONTINUE; });
            new Thread<void*> ("ui-watchdog", () => {
                int reported_for = -1;
                while (start_ms > 0) {
                    Thread.usleep (250000);
                    int tick = AtomicInt.get (ref last_tick);
                    int stalled = now_ms () - tick;
                    if (stalled > 1000 && reported_for != tick) {
                        // Report once per stall. The total follows when it ends.
                        reported_for = tick;
                        printerr ("solus-sm: UI not responding for over a second…\n");
                        while (AtomicInt.get (ref last_tick) == tick) Thread.usleep (50000);
                        printerr ("solus-sm: UI blocked for %d ms\n", now_ms () - tick);
                    }
                }
                return null;
            });
        }
    }

    public class Application : Gtk.Application {
        public BackendRegistry registry { get; private set; }
        public Settings settings { get; private set; }

        public Application () {
#if MOCK_BACKENDS
            Object (application_id: "org.solus_sm.SoftwareManager.Mock",
                    flags: ApplicationFlags.NON_UNIQUE | ApplicationFlags.HANDLES_COMMAND_LINE);
#else
            Object (application_id: "org.solus_sm.SoftwareManager",
                    flags: ApplicationFlags.HANDLES_COMMAND_LINE);
#endif
            add_main_option ("updates", 'u', OptionFlags.NONE, OptionArg.NONE,
                             _("Open on the Updates page (used by the update notifications)"), null);
        }

        /* Runs in the first instance, also for later launches. Files are opened to install them. */
        protected override int command_line (ApplicationCommandLine cl) {
            activate ();
            var w = active_window as MainWindow;
            if (w == null) return 0;
            if (cl.get_options_dict ().contains ("updates")) w.show_page ("updates");
            var args = cl.get_arguments ();
            for (int i = 1; i < args.length; i++) {
                if (args[i].has_prefix ("-")) continue;
                w.open_file.begin (cl.create_file_for_arg (args[i]));
            }
            return 0;
        }

        protected override void startup () {
            base.startup ();
            // Built-in sidebar icons, so they look the same with any icon theme.
            Gtk.IconTheme.get_default ().add_resource_path ("/org/solus_sm/icons");
            Gtk.Window.set_default_icon_name (Util.app_icon_name ());
            // SOLUS_SM_WATCHDOG=1 reports on stderr when the main loop is blocked.
            if (Environment.get_variable ("SOLUS_SM_WATCHDOG") != null) Watchdog.start ();
            registry = Backends.create_registry ();
            settings = new Settings ();
            settings.apply_catalogs (registry);
            settings.apply_backends (registry);
            settings.catalogs_changed.connect (() => settings.apply_catalogs (registry));

            var about = new SimpleAction ("about", null);
            about.activate.connect (() => { if (active_window != null) show_about (active_window, registry); });
            add_action (about);

            var quit = new SimpleAction ("quit", null);
            quit.activate.connect (() => {
                // Don't quit during an install.
                var w = active_window as MainWindow;
                if (w != null && w.working) {
                    w.show_error (_("Wait until the current operation has finished."));
                    return;
                }
                this.quit ();
            });
            add_action (quit);
            GtkCompat.set_accels (this, "app.quit", { "<Control>q" });
            GtkCompat.set_accels (this, "win.refresh", { "<Control>r", "F5" });
            GtkCompat.set_accels (this, "win.search", { "<Control>f" });
        }

        protected override void activate () {
            var w = active_window ?? new MainWindow (this);
            w.present ();
        }
    }

    public static int main (string[] args) {
        SolusSM.Config.init_i18n ();
        return new Application ().run (args);
    }
}
