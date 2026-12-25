/*
 * The update history page. A list of operations by day, newest first, and
 * an entry view with the changes of one operation and Roll Back.
 */
namespace SolSM.App {

    public class HistoryView : Gtk.Box {
        private unowned PageHost host;
        private HistoryProvider? provider = null;
        private GenericArray<HistoryEntry> all = new GenericArray<HistoryEntry> ();

        private Gtk.Stack stack;
        private VirtualList list;
        private Gtk.Label empty;
        private Gtk.ScrolledWindow list_scroll;
        private Gtk.Box entry_box;
        private Gtk.ScrolledWindow entry_scroll;
        private HistoryEntry? current = null;

        private HistoryModel model;

        public HistoryView (PageHost host) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.host = host;
            model = host.history_model;
            stack = new Gtk.Stack ();
            stack.transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT;
            stack.vexpand = true;

            var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            inner.margin = 18;
            inner.margin_top = 6;
            var title = new Gtk.Label (_("Update history"));
            title.xalign = 0;
            title.get_style_context ().add_class ("sm-section");
            title.get_style_context ().add_class ("sm-section-title");
            inner.add (title);
            title.margin_bottom = 8;
            list_scroll = new Gtk.ScrolledWindow (null, null);
            Glide.add_to (list_scroll);
            list_scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            // The whole history in one list, like Installed and Browse.
            list = new VirtualList (list_scroll, (i) => new OperationRow (all[i]));
            list.set_binder ((row, i) => ((OperationRow) row).bind (all[i]));
            // A heading above the first operation of each day.
            list.set_headers ((i) => i == 0 || day_of (all[i - 1]) != day_of (all[i]),
                              (i) => day_heading (all[i]));
            list.row_activated.connect ((row) => {
                var r = row as OperationRow;
                if (r != null) open_entry (r.entry);
            });
            inner.add (list);
            empty = Util.dim_label ("");
            empty.margin = 12;
            empty.no_show_all = true;
            inner.add (empty);
            list_scroll.add (new Clamp (inner));
            stack.add_named (list_scroll, "list");

            entry_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            entry_box.margin = 18;
            entry_box.margin_top = 6;
            entry_scroll = new Gtk.ScrolledWindow (null, null);
            Glide.add_to (entry_scroll);
            entry_scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            entry_scroll.add (new Clamp (entry_box));
            stack.add_named (entry_scroll, "entry");
            add (stack);
            model.changed.connect (on_changed);
        }

        public bool available () { return model.available (); }

        /* Goes back from an entry to the list. False if already at the list. */
        public bool go_back () {
            if (stack.visible_child_name != "entry") return false;
            stack.visible_child_name = "list";
            current = null;
            return true;
        }

        public void show_list () {
            stack.visible_child_name = "list";
            current = null;
            list_scroll.vadjustment.value = 0;
        }

        public async void reload () {
            yield model.reload ();
        }

        /* The model changed: refill, and keep the open entry open. */
        private void on_changed () {
            provider = model.provider;
            all = model.entries;
            fill_list ();
            if (current != null) {
                var again = model.find (current.id);
                if (again != null) open_entry (again); else show_list ();
            }
        }

        private void fill_list () {
            list.reset ((int) all.length);
            empty.label = provider == null ? _("No history for these package systems.") : _("No history recorded yet.");
            empty.visible = all.length == 0;
        }

        private static string day_of (HistoryEntry e) {
            return e.when != null ? e.when.to_local ().format ("%Y-%m-%d") : "";
        }

        private static Gtk.Widget day_heading (HistoryEntry e) {
            string text;
            if (e.when == null) {
                text = _("Unknown date");
            } else {
                var d = e.when.to_local ();
                var today = new DateTime.now_local ();
                var yesterday = today.add_days (-1);
                if (d.format ("%F") == today.format ("%F")) text = _("Today");
                else if (d.format ("%F") == yesterday.format ("%F")) text = _("Yesterday");
                else if (d.get_year () == today.get_year ()) text = d.format (_("%A, %B %-d"));
                else text = d.format (_("%B %-d, %Y"));
            }
            var l = new Gtk.Label (text);
            l.xalign = 0;
            l.margin = 8;
            l.margin_start = 12;
            l.get_style_context ().add_class ("sm-day");
            return l;
        }

        private void open_entry (HistoryEntry e) {
            current = e;
            foreach (var c in entry_box.get_children ()) c.destroy ();

            var head = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            head.get_style_context ().add_class ("sm-section");
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text.hexpand = true;
            var t = new Gtk.Label (OperationRow.kind_title (e));
            t.xalign = 0;
            t.get_style_context ().add_class ("sm-section-title");
            text.add (t);
            text.add (Util.dim_label (OperationRow.summary (e)));
            head.add (text);
            if (e.can_roll_back && provider != null) {
                var rb = new Gtk.Button.with_label (_("Roll Back…"));
                rb.valign = Gtk.Align.CENTER;
                rb.tooltip_text = _("Undo this change and everything after it");
                var hp = provider;
                rb.clicked.connect (() => host.run_rollback.begin (hp, e));
                head.add (rb);
            }
            entry_box.add (head);

            var filter = new Gtk.SearchEntry ();
            filter.placeholder_text = ngettext ("Filter %d package", "Filter %d packages", e.changes.length).printf (e.changes.length);
            filter.margin_bottom = 8;
            if (e.changes.length > 8) entry_box.add (filter);

            var lb = Util.framed_list (false);
            var sorted = new GenericArray<HistoryChange> ();
            foreach (var c in e.changes) sorted.add (c);
            sorted.sort ((a, b) => strcmp (a.name, b.name));
            foreach (var c in sorted) lb.add (change_row (c));
            lb.set_filter_func ((row) => {
                var q = filter.text.strip ().down ();
                return q == "" || q in row.get_data<string> ("name").down ();
            });
            filter.search_changed.connect (() => lb.invalidate_filter ());
            entry_box.add (lb);
            entry_box.show_all ();
            entry_scroll.vadjustment.value = 0;
            stack.visible_child_name = "entry";
        }

        private static Gtk.ListBoxRow change_row (HistoryChange c) {
            var row = new Gtk.ListBoxRow ();
            row.activatable = false;
            row.set_data<string> ("name", c.name);
            var box = Util.row_box (6);
            var n = new Gtk.Label (c.name);
            n.xalign = 0;
            n.hexpand = true;
            n.selectable = true;
            n.ellipsize = Pango.EllipsizeMode.END;
            box.add (n);
            string v;
            if (c.before == "") v = _("installed %s").printf (c.after);
            else if (c.after == "") v = _("removed %s").printf (c.before);
            else v = "%s → %s".printf (c.before, c.after);
            box.add (Util.dim_label (v));
            row.add (box);
            return row;
        }
    }

    /* One operation in the list. */
    /* One operation in the history list. Made once and filled in by bind (), so the list can reuse it. */
    public class OperationRow : Gtk.ListBoxRow {
        public HistoryEntry entry { get; private set; }
        private Gtk.Image icon;
        private Gtk.Label title;
        private Gtk.Label names;
        private Gtk.Label count;

        public OperationRow (HistoryEntry e) {
            var box = Util.row_box ();
            icon = new Gtk.Image ();
            icon.get_style_context ().add_class ("dim-label");
            box.add (icon);
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text.hexpand = true;
            title = new Gtk.Label ("");
            title.xalign = 0;
            title.get_style_context ().add_class ("sm-pkg-name");
            text.add (title);
            names = Util.dim_label ("");
            names.ellipsize = Pango.EllipsizeMode.END;
            text.add (names);
            box.add (text);
            count = Util.dim_label ("");
            box.add (count);
            box.add (new Gtk.Image.from_icon_name ("go-next-symbolic", Gtk.IconSize.BUTTON));
            add (box);
            bind (e);
        }

        public void bind (HistoryEntry e) {
            entry = e;
            icon.set_from_icon_name (icon_for (e), Gtk.IconSize.LARGE_TOOLBAR);
            title.label = "%s · %s".printf (kind_title (e), e.when != null ? e.when.to_local ().format ("%H:%M") : "?");
            names.label = preview (e);
            count.label = ngettext ("%d package", "%d packages", e.changes.length).printf (e.changes.length);
        }

        private static string icon_for (HistoryEntry e) {
            switch (e.kind) {
            case "remove":   return "list-remove-symbolic";
            case "install":  return "list-add-symbolic";
            case "takeback": return "edit-undo-symbolic";
            default:         return "software-update-available-symbolic";
            }
        }

        /* For example "firefox, mesalib, glibc and 274 more". */
        private static string preview (HistoryEntry e) {
            string[] n = {};
            for (uint i = 0; i < e.changes.length && i < 4; i++) n += e.changes[i].name;
            var s = string.joinv (", ", n);
            if (e.changes.length > 4) s += " " + ngettext ("and %d more", "and %d more", e.changes.length - 4).printf (e.changes.length - 4);
            return s;
        }

        public static string kind_title (HistoryEntry e) {
            switch (e.kind) {
            case "upgrade":   return _("Update");
            case "install":   return _("Install");
            case "remove":    return _("Removal");
            case "takeback":  return _("Roll back");
            case "snapshot":  return _("Snapshot");
            case "downgrade": return _("Downgrade");
            default:          return e.kind != "" ? e.kind.substring (0, 1).up () + e.kind.substring (1) : _("Change");
            }
        }

        /* The date, time and number of packages. */
        public static string summary (HistoryEntry e) {
            string when = e.when != null ? e.when.to_local ().format (_("%A, %b %-d, %Y, %H:%M")) : _("unknown date");
            string what;
            if (e.changes.length == 1) {
                var c = e.changes[0];
                what = c.name + (c.after != "" ? " " + c.after : "");
            } else {
                what = ngettext ("%d package", "%d packages", e.changes.length).printf (e.changes.length);
            }
            return "%s · %s".printf (when, what);
        }
    }
}
