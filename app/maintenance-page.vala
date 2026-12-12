/* The Maintenance page: cleanup tasks, system checks and a link to the update history. */
namespace SolusSM.App {

    public class MaintenancePage : Gtk.Box {
        private unowned PageHost host;
        private Gtk.Box content;
        /* One section per task category that has tasks, in category order. */
        private Gtk.Box sections;
        private Gtk.Box history_box;
        private Gtk.Label history_summary;
        private RowColumns cols = new RowColumns ();

        /* The total that could be freed, for the sidebar. */
        public signal void reclaimable_changed (uint64 bytes);

        public MaintenancePage (PageHost host) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.host = host;
            content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            content.margin = 18;
            content.margin_top = 6;

            sections = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            content.add (sections);

            // Opens the history page.
            history_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            history_box.add (heading (_("History")));
            var hl = Util.framed_list ();
            var hrow = new Gtk.ListBoxRow ();
            var hb = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            hb.margin = 12;
            hb.margin_start = hb.margin_end = 14;
            var htext = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            htext.hexpand = true;
            var ht = new Gtk.Label (_("Update history"));
            ht.xalign = 0;
            ht.get_style_context ().add_class ("sm-pkg-name");
            htext.add (ht);
            history_summary = Util.dim_label ("");
            history_summary.xalign = 0;
            htext.add (history_summary);
            hb.add (htext);
            hb.add (new Gtk.Image.from_icon_name ("go-next-symbolic", Gtk.IconSize.BUTTON));
            hrow.add (hb);
            hl.add (hrow);
            hl.row_activated.connect (() => host.show_history ());
            history_box.add (hl);
            history_box.no_show_all = true;
            content.add (history_box);

            var sw = Util.vscroll (new Clamp (content));
            add (sw);
        }

        private static Gtk.Widget heading (string text) {
            var h = new Gtk.Label (text);
            h.xalign = 0;
            h.get_style_context ().add_class ("sm-section");
            h.get_style_context ().add_class ("sm-section-title");
            return h;
        }

        /* Adds the rows right away and fills in the sizes as estimates finish. */
        private uint generation = 0;

        public async void reload () {
            var gen = ++generation;
            var t0 = get_monotonic_time ();
            foreach (var c in sections.get_children ()) c.destroy ();
            var tasks = host.registry.get_maintenance_tasks ();
            var rows = new GenericArray<TaskRow> ();

            // Group by category; within one, tasks keep their providers' order.
            var cats = (EnumClass) typeof (TaskCategory).class_ref ();
            for (int v = cats.minimum; v <= cats.maximum; v++) {
                var cat = (TaskCategory) v;
                Gtk.ListBox? lb = null;
                foreach (var t in tasks) {
                    if (t.category != cat) continue;
                    if (lb == null) {
                        sections.add (heading (Format.task_category (cat)));
                        lb = Util.framed_list ();
                        sections.add (lb);
                    }
                    var row = new TaskRow (t, host.registry.provider_of (t), host, cols);
                    lb.add (row);
                    rows.add (row);
                }
                // Free up space is always there, to say there's nothing to do.
                if (lb == null && cat == TaskCategory.FREE_SPACE) {
                    sections.add (heading (Format.task_category (cat)));
                    lb = Util.framed_list ();
                    var l = Util.dim_label (_("Nothing to clean up here."));
                    l.margin = 12;
                    lb.add (l);
                    sections.add (lb);
                }
            }
            sections.show_all ();
            reload_history.begin ();
            int pending = (int) rows.length;
            foreach (var r in rows) {
                r.estimate.begin ((o, res) => {
                    r.estimate.end (res);
                    if (--pending > 0 || gen != generation) return;
                    uint64 total = 0;
                    foreach (var x in rows) total += x.reclaimable;
                    reclaimable_changed (total);
                    Util.report_slow ("maintenance estimates", t0);
                });
            }
        }

        private async void reload_history () {
            var history = host.history_model;
            history_box.no_show_all = !history.available ();
            history_box.visible = history.available ();
            if (!history.available ()) return;
            history_box.show_all ();
            yield history.reload ();
            history_summary.label = history.summary ();
        }
    }

    /* A cleanup task with what it would free. */
    public class TaskRow : Gtk.ListBoxRow {
        private MaintenanceTask task;
        private Gtk.Label size;
        private Gtk.Label detail;
        private Gtk.Button button;
        private TaskEstimate? est = null;
        public uint64 reclaimable { get { return est != null ? est.reclaimable_bytes : 0; } }

        public TaskRow (MaintenanceTask task, Backend? provider, PageHost host, RowColumns cols) {
            this.task = task;
            activatable = false;
            var box = Util.row_box ();
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text.hexpand = true;
            var t = new Gtk.Label (task.title);
            t.xalign = 0;
            t.ellipsize = Pango.EllipsizeMode.END;
            t.get_style_context ().add_class ("sm-pkg-name");
            text.add (t);
            // The longer description is the tooltip.
            tooltip_text = task.description;
            detail = Util.dim_label (_("Checking…"));
            detail.xalign = 0;
            detail.ellipsize = Pango.EllipsizeMode.END;
            text.add (detail);
            box.add (text);

            // Which tool the task belongs to, since a section can mix them.
            if (provider != null) {
                var badge = Util.badge (Format.provider_label (provider), "src-" + provider_css (provider));
                badge.tooltip_text = provider.display_name;
                box.add (badge);
            }

            size = new Gtk.Label ("");
            size.xalign = 1;
            size.valign = Gtk.Align.CENTER;
            size.width_chars = 9;
            box.add (size);
            button = new Gtk.Button.with_label (Format.task_action (task.impact));
            button.valign = Gtk.Align.CENTER;
            button.sensitive = false;
            button.clicked.connect (() => host.run_task.begin (task, est));
            box.add (cols.sized_button (button));
            add (box);
        }

        private static string provider_css (Backend b) {
            switch (b.source) {
            case SourceKind.SYSTEM: return SourceKinds.SOLUS;
            case SourceKind.FLATPAK: return SourceKinds.FLATPAK;
            case SourceKind.SNAP: return SourceKinds.SNAP;
            default: return SourceKinds.OTHER;
            }
        }

        public async void estimate () {
            try {
                est = yield task.estimate ();
                detail.label = est.summary;
                size.label = est.reclaimable_bytes > 0 ? Format.size ((int64) est.reclaimable_bytes) : "";
                button.sensitive = task.category != TaskCategory.FREE_SPACE || est.reclaimable_bytes > 0 || est.items.length > 0;
            } catch (Error e) {
                detail.label = _("Couldn't check: %s").printf (e.message);
            }
        }
    }
}
