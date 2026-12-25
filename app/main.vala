/* The GTK3 app. */
namespace SolSM.App {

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
                        printerr ("sol-sm: UI not responding for over a second…\n");
                        while (AtomicInt.get (ref last_tick) == tick) Thread.usleep (50000);
                        printerr ("sol-sm: UI blocked for %d ms\n", now_ms () - tick);
                    }
                }
                return null;
            });
        }
    }

    public class Application : Gtk.Application {
        public BackendRegistry registry { get; private set; }
        public Settings settings { get; private set; }
        /* To notice that the app itself was updated. */
        public ProgramFile program { get; default = new ProgramFile (); }
        private bool start_again = false;
        public PageRegistry pages { get; default = new PageRegistry (); }

        public Application () {
#if MOCK_BACKENDS
            Object (application_id: "io.github.kubasama.SolSoftwareManager.Mock",
                    flags: ApplicationFlags.NON_UNIQUE | ApplicationFlags.HANDLES_COMMAND_LINE);
#else
            Object (application_id: "io.github.kubasama.SolSoftwareManager",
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
            Gtk.IconTheme.get_default ().add_resource_path ("/io/github/kubasama/SolSoftwareManager/icons");
            Gtk.Window.set_default_icon_name (Util.app_icon_name ());
            // SOL_SM_WATCHDOG=1 reports on stderr when the main loop is blocked.
            if (Environment.get_variable ("SOL_SM_WATCHDOG") != null) Watchdog.start ();
            registry = Backends.create_registry ();
            Backends.register_pages (pages);
            settings = new Settings ();
            settings.apply_catalogs (registry);
            settings.apply_backends (registry);
            settings.catalogs_changed.connect (() => settings.apply_catalogs (registry));

            Images.clean_up_later ();

            var about = new SimpleAction ("about", null);
            about.activate.connect (() => { if (active_window != null) show_about (active_window, registry); });
            add_action (about);

            var quit = new SimpleAction ("quit", null);
            quit.activate.connect (() => {
                var w = active_window as MainWindow;
                if (w == null || w.may_close ()) this.quit ();
            });
            add_action (quit);
            GtkCompat.set_accels (this, "app.quit", { "<Control>q" });
            GtkCompat.set_accels (this, "win.refresh", { "<Control>r", "F5" });
            GtkCompat.set_accels (this, "win.search", { "<Control>f" });
        }

        /* Quits and starts the version that is installed now. */
        public void restart () {
            start_again = true;
            quit ();
        }

        /* After run (): the new version takes this process over if restart () asked for it. */
        public void finish_restart () {
            if (start_again) program.run_installed ({}, get_dbus_connection ());
        }

        protected override void activate () {
            var w = active_window ?? new MainWindow (this);
            w.present ();
        }
    }

    public static int main (string[] args) {
        SolSM.Config.init_i18n ();
#if !MOCK_BACKENDS
        OldName.move ();
#endif
        var app = new Application ();
        int status = app.run (args);
        app.finish_restart ();
        return status;
    }
}
