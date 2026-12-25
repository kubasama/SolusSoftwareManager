/*
 * A page that upgrades the made-up Example OS. A real one would ask its
 * distribution for the next release in reload () and start its own root helper
 * in the task's run (). This one changes nothing.
 */
namespace SolSM.ExampleUpgrade {

    public class Provider : Object, PageProvider {
        public string id { get { return "example-upgrade"; } }
        public string title { get { return _("Upgrade"); } }
        public string icon_name { get { return "software-update-available-symbolic"; } }

        /* What is installed. The next release is always one more, up to 3. */
        public int release { get; set; default = 2; }

        private PageContext context;
        private Gtk.Label text;
        private Gtk.Button button;

        /* A real page checks Environment.get_os_info (OsInfoKey.ID). Examples are only built when asked for. */
        public bool is_available () { return true; }

        public Gtk.Widget create (PageContext context) {
            this.context = context;
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            box.valign = Gtk.Align.CENTER;
            box.halign = Gtk.Align.CENTER;
            text = new Gtk.Label ("");
            box.add (text);
            button = new Gtk.Button.with_label (_("Upgrade"));
            button.get_style_context ().add_class ("suggested-action");
            button.halign = Gtk.Align.CENTER;
            button.clicked.connect (() => upgrade.begin ());
            box.add (button);
            return box;
        }

        public async void reload () {
            bool next = release < 3;
            text.label = next ? _("Example OS %d is available.").printf (release + 1)
                              : _("Example OS %d is the newest release.").printf (release);
            button.visible = next;
            context.set_badge (next ? (release + 1).to_string () : "");
        }

        public async void upgrade () {
            yield context.run_task (new UpgradeTask (this));
        }
    }

    public class UpgradeTask : Object, MaintenanceTask {
        private Provider page;
        public string id { get { return "example.upgrade"; } }
        public string title { get { return _("Upgrade Example OS"); } }
        public string description { get { return _("Installs the next release. Nothing is really changed."); } }
        public TaskImpact impact { get { return TaskImpact.RUN; } }
        public TaskCategory category { get { return TaskCategory.REPAIR; } }
        public bool needs_root { get { return false; } }
        public bool needs_restart () { return true; }

        public UpgradeTask (Provider page) { this.page = page; }

        public async TaskEstimate estimate (Cancellable? c = null) throws Error { return new TaskEstimate (); }

        public async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            foreach (var phase in new Phase[] { Phase.DOWNLOADING, Phase.INSTALLING }) {
                sink.set_phase (phase);
                for (int i = 1; i <= 5; i++) {
                    sink.set_progress (i / 5.0);
                    Timeout.add (60, run.callback);
                    yield;
                }
            }
            page.release++;
        }
    }
}
