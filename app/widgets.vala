/* Layout helpers GTK3 doesn't have. */
namespace SolusSM.App {

    /* Fills the width up to max_width and centers beyond that. 0 for no limit. */
    public class Clamp : Gtk.Bin {
        public int max_width { get; set; default = 0; }

        private int limit (int w) { return max_width > 0 ? int.min (w, max_width) : w; }

        public Clamp (Gtk.Widget child, int max_width = 0) {
            this.max_width = max_width;
            add (child);
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
        }

        public override void get_preferred_width (out int min, out int nat) {
            min = nat = 0;
            var c = get_child ();
            if (c == null || !c.visible) return;
            c.get_preferred_width (out min, out nat);
            if (max_width > 0) nat = int.max (min, max_width);
        }

        public override void get_preferred_height_for_width (int width, out int min, out int nat) {
            min = nat = 0;
            var c = get_child ();
            if (c == null || !c.visible) return;
            c.get_preferred_height_for_width (limit (width), out min, out nat);
        }

        public override void get_preferred_height (out int min, out int nat) {
            int w, nw;
            get_preferred_width (out w, out nw);
            get_preferred_height_for_width (nw, out min, out nat);
        }

        public override void size_allocate (Gtk.Allocation a) {
            set_allocation (a);
            var c = get_child ();
            if (c == null || !c.visible) return;
            int w = limit (a.width);
            Gtk.Allocation ca = { a.x + (a.width - w) / 2, a.y, w, a.height };
            c.size_allocate (ca);
        }
    }

    /* An image that scales down to the available width. */
    public class ScaledImage : Gtk.DrawingArea {
        private Gdk.Pixbuf pixbuf;

        public ScaledImage (Gdk.Pixbuf pixbuf) {
            this.pixbuf = pixbuf;
            hexpand = true;
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
        }

        public override void get_preferred_width (out int min, out int nat) {
            min = 1;
            nat = pixbuf.width;
        }

        public override void get_preferred_height_for_width (int width, out int min, out int nat) {
            int w = int.min (width, pixbuf.width);
            min = nat = (int) ((double) w * pixbuf.height / pixbuf.width);
        }

        /*
         * Some GTK3 containers (Stack, Frame in a scrolled page) ask for a height
         * without a width. Answer for the width the image last got, so the frame
         * isn't as tall as the full-size picture; a new width measures again.
         */
        private int last_width = 0;

        public override void get_preferred_height (out int min, out int nat) {
            get_preferred_height_for_width (last_width > 0 ? last_width : int.min (pixbuf.width, 640), out min, out nat);
        }

        public override void size_allocate (Gtk.Allocation a) {
            base.size_allocate (a);
            if (a.width == last_width) return;
            last_width = a.width;
            Idle.add (() => { queue_resize (); return Source.REMOVE; });   // not during the allocation itself
        }

        public override bool draw (Cairo.Context cr) {
            int aw = get_allocated_width (), ah = get_allocated_height ();
            double scale = double.min (1.0, double.min ((double) aw / pixbuf.width, (double) ah / pixbuf.height));
            double w = pixbuf.width * scale, h = pixbuf.height * scale;
            cr.translate ((aw - w) / 2, (ah - h) / 2);
            cr.scale (scale, scale);
            Gdk.cairo_set_source_pixbuf (cr, pixbuf, 0, 0);
            cr.get_source ().set_filter (Cairo.Filter.GOOD);
            cr.paint ();
            return false;
        }
    }

    /*
     * How wide the window is, for layouts that adapt.
     *   narrow   rows hide badges and versions, Updates hides "Select all/none"
     *   compact  also icon-only sidebar, no row icons, no filter and sort controls
     */
    public class Responsive : Object {
        public const int NARROW_BELOW = 880;
        public const int COMPACT_BELOW = 700;
        private static Responsive? instance = null;
        public bool narrow { get; set; default = false; }
        public bool compact { get; set; default = false; }

        public static Responsive get_default () {
            if (instance == null) instance = new Responsive ();
            return instance;
        }

        /* Hides w while narrow, also on show_all (). */
        public static void hide_when_narrow (Gtk.Widget w) {
            w.show_all ();
            w.no_show_all = true;
            get_default ().bind_property ("narrow", w, "visible", BindingFlags.SYNC_CREATE | BindingFlags.INVERT_BOOLEAN);
        }

        /* Hides w while compact. */
        public static void hide_when_compact (Gtk.Widget w) {
            w.show_all ();
            w.no_show_all = true;
            get_default ().bind_property ("compact", w, "visible", BindingFlags.SYNC_CREATE | BindingFlags.INVERT_BOOLEAN);
        }

        public void update (int width) {
            bool n = width < NARROW_BELOW, c = width < COMPACT_BELOW;
            if (n != narrow) narrow = n;
            if (c != compact) compact = c;
        }
    }

    /*
     * The long lists (Installed, Browse, History).
     *
     * Only rows near the view exist, each at its own place in a container as
     * tall as the whole list. Scrolling makes rows that come into view and
     * drops rows far away; the other rows never move, so GTK repaints only
     * what scrolls in, like a plain list. (A GtkListBox holding just the
     * rows in view has to move as a whole, and every move repainted it all,
     * which made scrolling stutter.)
     *
     * The container's CSS name is "list" and the rows are GtkListBoxRows, so
     * themes draw it like any list. Hover and clicks are handled here since
     * there's no GtkListBox. All rows have the same height; rows that start
     * a section (History's days) get a heading of a fixed height above them.
     *
     * With a binder, rows that scroll away are kept and filled in again for
     * rows that scroll in, so scrolling makes no new widgets, which is what
     * costs most in GTK3 (each new widget is styled).
     */
    public class VirtualList : Gtk.Container {
        public delegate Gtk.ListBoxRow RowFactory (int index);
        public delegate bool HeaderTest (int index);
        public delegate Gtk.Widget HeaderFactory (int index);
        /* Fills an existing row in for another index. */
        public delegate void RowBinder (Gtk.ListBoxRow row, int index);

        /* Rows made beyond each edge of the view. */
        const int BUFFER = 6;

        private unowned Gtk.ScrolledWindow sw;
        private RowFactory factory;
        private HeaderTest? header_test = null;
        private HeaderFactory? header_factory = null;
        private RowBinder? binder = null;
        /* Rows that scrolled away, hidden, for binding again. Still children, so they keep their style. */
        private GenericArray<Gtk.ListBoxRow> spare = new GenericArray<Gtk.ListBoxRow> ();
        const int SPARE_MAX = 2 * BUFFER + 4;
        private int n = 0;
        private int row_h = 0;
        private int header_h = 0;
        private int width_min = 0;
        /* top[i]: where row i (with its heading) starts; top[n]: the total height. */
        private int[] top = { 0 };
        /* Rows first to last, and their headings (null where none). */
        private GenericArray<Gtk.ListBoxRow> rows = new GenericArray<Gtk.ListBoxRow> ();
        private GenericArray<Gtk.Widget?> headings = new GenericArray<Gtk.Widget?> ();
        private int first = 0;
        private uint update_id = 0;
        private Gtk.ListBoxRow? hovered = null;
        private Gtk.ListBoxRow? pressed = null;

        public signal void row_activated (Gtk.ListBoxRow row);
        /* Emitted after rows were made. */
        public signal void rows_added ();

        static construct {
            set_css_name ("list");
        }

        public VirtualList (Gtk.ScrolledWindow sw, owned RowFactory factory) {
            this.sw = sw;
            this.factory = (owned) factory;
            set_has_window (true);
            get_style_context ().add_class ("frame");
            get_style_context ().add_class ("sm-vlist");
            get_style_context ().add_class ("sm-list");
            add_events (Gdk.EventMask.POINTER_MOTION_MASK | Gdk.EventMask.LEAVE_NOTIFY_MASK
                        | Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.BUTTON_RELEASE_MASK);
            sw.vadjustment.value_changed.connect (queue_update);
            sw.vadjustment.changed.connect (queue_update);
        }

        /* Reuse rows: `bind` fills a row in for another index. */
        public void set_binder (owned RowBinder bind) {
            binder = (owned) bind;
        }

        /* Section headings: a heading above every row for which `test` is true. */
        public void set_headers (owned HeaderTest test, owned HeaderFactory make) {
            header_test = (owned) test;
            header_factory = (owned) make;
        }

        /*
         * New contents with count rows. Goes back to the top, unless
         * keep_position: then the view stays where it was (a reload of the
         * same list after an install or removal).
         */
        public void reset (int count, bool keep_position = false) {
            if (!keep_position) sw.vadjustment.value = 0;
            clear ();
            n = count;
            if (n > 0 && row_h == 0) measure ();
            top = new int[n + 1];
            top[0] = 0;
            for (int i = 0; i < n; i++)
                top[i + 1] = top[i] + row_h + (has_heading (i) ? header_h : 0);
            visible = n > 0;
            queue_resize ();
            update ();          // the first rows now
            queue_update ();    // and again after layout
        }

        /* The row at index, if it exists. */
        public Gtk.ListBoxRow? row_at (int index) {
            int k = index - first;
            return k >= 0 && k < rows.length ? rows[k] : null;
        }

        private bool has_heading (int i) {
            return header_test != null && header_test (i);
        }

        /* Drops all rows, spares too: after a reset the rows' data and columns are new. */
        private void clear () {
            hovered = pressed = null;
            while (rows.length > 0) drop_last ();
            foreach (var r in spare) { r.unparent (); r.destroy (); }
            spare.remove_range (0, spare.length);
            first = 0;
        }

        /* Measures one row, and one heading, in a list with the same style. */
        private void measure () {
            var probe = new Gtk.ListBox ();
            probe.get_style_context ().add_class ("sm-vlist");
            probe.add (factory (0));
            probe.show_all ();
            int min, nat;
            probe.get_preferred_height (out min, out nat);
            row_h = int.max (nat, 1);
            probe.get_preferred_width (out width_min, out nat);
            if (header_factory != null) {
                var h = header_factory (0);
                h.show_all ();
                h.get_preferred_height (out min, out nat);
                header_h = nat;
                h.destroy ();
            }
            probe.destroy ();
        }

        /* Rows and headings */

        /* A spare row filled in for index i, or a new one. Parented either way. */
        private Gtk.ListBoxRow make_row (int i) {
            Gtk.ListBoxRow row;
            if (binder != null && spare.length > 0) {
                row = spare[spare.length - 1];
                spare.remove_index (spare.length - 1);
                binder (row, i);
                row.set_child_visible (true);
            } else {
                row = factory (i);
                row.show_all ();
                row.set_parent (this);
            }
            row.set_data<int> ("vl-index", i);
            var ctx = row.get_style_context ();
            if (i == n - 1) ctx.add_class ("sm-vlast"); else if (ctx.has_class ("sm-vlast")) ctx.remove_class ("sm-vlast");
            return row;
        }

        private Gtk.Widget? make_heading (int i) {
            if (!has_heading (i)) return null;
            var h = header_factory (i);
            h.show_all ();
            h.set_parent (this);
            return h;
        }

        private void append () {
            int i = first + (int) rows.length;
            var h = make_heading (i);
            rows.add (make_row (i));
            headings.add (h);
        }

        private void prepend () {
            first--;
            var h = make_heading (first);
            rows.insert (0, make_row (first));
            headings.insert (0, h);
        }

        private void drop_first () {
            forget (rows[0], headings[0]);
            rows.remove_index (0);
            headings.remove_index (0);
            first++;
        }

        private void drop_last () {
            int k = (int) rows.length - 1;
            forget (rows[k], headings[k]);
            rows.remove_index (k);
            headings.remove_index (k);
        }

        private void forget (Gtk.ListBoxRow row, Gtk.Widget? heading) {
            if (row == hovered) hovered = null;
            if (row == pressed) pressed = null;
            row.unset_state_flags (Gtk.StateFlags.PRELIGHT | Gtk.StateFlags.ACTIVE);
            if (binder != null && spare.length < SPARE_MAX) {
                row.set_child_visible (false);
                spare.add (row);
            } else {
                row.unparent ();
                row.destroy ();
            }
            if (heading != null) { heading.unparent (); heading.destroy (); }
        }

        /* Keeping the rows near the view */

        private void queue_update () {
            if (update_id != 0) return;
            // Before drawing (HIGH_IDLE + 20), so new rows are there in the same frame.
            update_id = Idle.add (() => { update_id = 0; update (); return Source.REMOVE; }, Priority.HIGH_IDLE + 15);
        }

        public override void map () {
            base.map ();
            queue_update ();
        }

        /* Where the list starts in the scrolled content. */
        private int offset () {
            Gtk.Widget top_widget = sw.get_child ();
            if (top_widget is Gtk.Viewport) top_widget = ((Gtk.Viewport) top_widget).get_child ();
            int x = 0, y = 0;
            if (top_widget != null && translate_coordinates (top_widget, 0, 0, out x, out y)) return y;
            Gtk.Allocation a;
            get_allocation (out a);
            return int.max (a.y, 0);
        }

        /* The row at height y. */
        private int index_at (double y) {
            int lo = 0, hi = n - 1;
            while (lo < hi) {
                int mid = (lo + hi + 1) / 2;
                if (top[mid] <= y) lo = mid; else hi = mid - 1;
            }
            return lo;
        }

        private void update () {
            if (n == 0 || row_h == 0) return;
            int64 t0 = get_monotonic_time ();
            var adj = sw.vadjustment;
            double page = adj.page_size > 0 ? adj.page_size : 800;   // before layout
            double view_top = adj.value - offset ();
            int want_first = (index_at (double.max (view_top, 0)) - BUFFER).clamp (0, n - 1);
            int want_last = (index_at (double.max (view_top + page, 0)) + BUFFER).clamp (0, n - 1);
            int last = first + (int) rows.length - 1;
            if (want_first == first && want_last == last) return;

            if (want_first > last || want_last < first) {
                // Jumped (the scrollbar was dragged): start over around the view.
                clear ();
                first = want_first;
                last = want_first - 1;
            } else {
                while (first < want_first) drop_first ();
                while (first + (int) rows.length - 1 > want_last) drop_last ();
            }
            int made = 0;
            while (first > want_first) { prepend (); made++; }
            while (first + (int) rows.length - 1 < want_last) { append (); made++; }
            if (made > 0) {
                rows_added ();
                queue_allocate ();   // reused rows move; the others keep their places
            }
            Util.report_slow ("list: rows", t0);
        }

        /* Gtk.Container */

        public override void add (Gtk.Widget w) {
            warning ("VirtualList makes its own rows");
        }

        public override void remove (Gtk.Widget w) {
            for (int k = 0; k < spare.length; k++) if (spare[k] == w) { spare.remove_index (k); break; }
            w.unparent ();
        }

        public override void forall_internal (bool internals, Gtk.Callback cb) {
            // Copies: the callback may remove children.
            var all = new GenericArray<Gtk.Widget> ();
            for (int k = 0; k < rows.length; k++) {
                if (headings[k] != null) all.add (headings[k]);
                all.add (rows[k]);
            }
            foreach (var r in spare) all.add (r);
            foreach (var w in all) cb (w);
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.CONSTANT_SIZE;
        }

        public override void get_preferred_width (out int min, out int nat) {
            min = nat = width_min;
        }

        public override void get_preferred_height (out int min, out int nat) {
            min = nat = top[n];
        }

        /* Rows keep their places, so only new rows get a new allocation. */
        public override void size_allocate (Gtk.Allocation a) {
            set_allocation (a);
            if (get_realized ()) get_window ().move_resize (a.x, a.y, a.width, a.height);
            for (int k = 0; k < rows.length; k++) {
                int i = first + k;
                int y = top[i];
                if (headings[k] != null) {
                    Gtk.Allocation h = { 0, y, a.width, header_h };
                    headings[k].size_allocate (h);
                    y += header_h;
                }
                Gtk.Allocation r = { 0, y, a.width, row_h };
                rows[k].size_allocate (r);
            }
        }

        public override void realize () {
            set_realized (true);
            Gtk.Allocation a;
            get_allocation (out a);
            var attrs = Gdk.WindowAttr ();
            attrs.window_type = Gdk.WindowType.CHILD;
            attrs.x = a.x;
            attrs.y = a.y;
            attrs.width = a.width;
            attrs.height = a.height;
            attrs.wclass = Gdk.WindowWindowClass.INPUT_OUTPUT;
            attrs.visual = get_visual ();
            attrs.event_mask = get_events () | Gdk.EventMask.EXPOSURE_MASK;
            var win = new Gdk.Window (get_parent_window (), attrs,
                                      Gdk.WindowAttributesType.X | Gdk.WindowAttributesType.Y | Gdk.WindowAttributesType.VISUAL);
            set_window (win);
            register_window (win);   // GtkWidget's unrealize unregisters and destroys it
        }

        public override bool draw (Cairo.Context cr) {
            var ctx = get_style_context ();
            int w = get_allocated_width (), h = get_allocated_height ();
            ctx.render_background (cr, 0, 0, w, h);
            ctx.render_frame (cr, 0, 0, w, h);
            // Only children in the area being drawn.
            double x1, y1, x2, y2;
            cr.clip_extents (out x1, out y1, out x2, out y2);
            for (int k = 0; k < rows.length; k++) {
                int i = first + k;
                if (top[i + 1] < y1 || top[i] > y2) continue;
                if (headings[k] != null) propagate_draw (headings[k], cr);
                propagate_draw (rows[k], cr);
            }
            return false;
        }

        /* Hover and clicks, which GtkListBox would handle */

        private Gtk.ListBoxRow? row_at_y (double y) {
            if (n == 0) return null;
            int i = index_at (y);
            if (has_heading (i) && y < top[i] + header_h) return null;   // on a heading
            return row_at (i);
        }

        private void set_hovered (Gtk.ListBoxRow? row) {
            if (row == hovered) return;
            if (hovered != null) hovered.unset_state_flags (Gtk.StateFlags.PRELIGHT);
            hovered = row;
            if (hovered != null && hovered.activatable) hovered.set_state_flags (Gtk.StateFlags.PRELIGHT, false);
        }

        public override bool motion_notify_event (Gdk.EventMotion e) {
            set_hovered (row_at_y (e.y));
            return false;
        }

        public override bool leave_notify_event (Gdk.EventCrossing e) {
            if (e.detail != Gdk.NotifyType.INFERIOR) set_hovered (null);
            return false;
        }

        public override bool button_press_event (Gdk.EventButton e) {
            if (e.button != 1 || e.type != Gdk.EventType.BUTTON_PRESS) return false;
            pressed = row_at_y (e.y);
            if (pressed != null && pressed.activatable) pressed.set_state_flags (Gtk.StateFlags.ACTIVE, false);
            return false;
        }

        public override bool button_release_event (Gdk.EventButton e) {
            if (e.button != 1) return false;
            var was = pressed;
            pressed = null;
            if (was == null) return false;
            was.unset_state_flags (Gtk.StateFlags.ACTIVE);
            if (was.activatable && was == row_at_y (e.y)) row_activated (was);
            return false;
        }

        public override void destroy () {
            if (update_id != 0) { Source.remove (update_id); update_id = 0; }
            clear ();
            base.destroy ();
        }
    }

    /*
     * Lines up the badge, version and button columns of a list. Long lists
     * don't use size groups, which get slow with many widgets. Instead each
     * widget is measured once and the column only grows.
     */
    public class RowColumns : Object {
        public Gtk.SizeGroup badges = new Gtk.SizeGroup (Gtk.SizeGroupMode.HORIZONTAL);
        public Gtk.SizeGroup version = new Gtk.SizeGroup (Gtk.SizeGroupMode.HORIZONTAL);
        public Gtk.SizeGroup button = new Gtk.SizeGroup (Gtk.SizeGroupMode.HORIZONTAL);
        public bool long_list { get; construct; default = false; }

        private class Column {
            public GenericArray<Gtk.Widget> members = new GenericArray<Gtk.Widget> ();
            public int done = 0;     // members measured so far
            public int width = 0;
            public void forget (Gtk.Widget w) {
                for (int i = 0; i < members.length; i++) {
                    if (members[i] == w) {
                        members.remove_index (i);
                        if (i < done) done--;
                        return;
                    }
                }
            }
            public bool has (Gtk.Widget w) {
                foreach (var m in members) if (m == w) return true;
                return false;
            }

            public void grow (int to) {
                width = to;
                for (int i = 0; i < members.length; i++) members[i].width_request = width;
            }

            public void fit () {
                int widest = width;
                for (int i = done; i < members.length; i++) {
                    int min, nat;
                    members[i].get_preferred_width (out min, out nat);
                    widest = int.max (widest, nat);
                }
                if (widest > width) {
                    width = widest;
                    for (int i = 0; i < members.length; i++) members[i].width_request = width;
                } else {
                    for (int i = done; i < members.length; i++) members[i].width_request = width;
                }
                done = members.length;
            }
        }
        private Column c_badges = new Column ();
        private Column c_version = new Column ();
        private Column c_button = new Column ();

        public RowColumns (bool long_list = false) {
            Object (long_list: long_list);
        }

        private void join (Gtk.SizeGroup g, Column c, Gtk.Widget w) {
            if (!long_list) { g.add_widget (w); return; }
            c.members.add (w);
            // Virtual lists drop rows, so forget them here too.
            w.destroy.connect (() => c.forget (w));
        }

        /* Sizes the columns of new rows in long lists. */
        public void fit () {
            if (!long_list) return;
            c_badges.fit ();
            c_version.fit ();
            c_button.fit ();
        }

        /* A reused row's cells changed: widen their columns if they need it.
         * A cell already asks for its column's width, so it only reports more
         * when its content really grew; nothing is reset, so GTK's cached
         * sizes stay valid. */
        public void refit (Gtk.Widget[] cells) {
            if (!long_list) return;
            foreach (var w in cells) {
                int min, nat;
                w.get_preferred_width (out min, out nat);
                if (nat <= w.width_request) continue;
                foreach (var c in new Column[] { c_badges, c_version, c_button })
                    if (c.has (w)) { c.grow (nat); break; }
            }
        }

        /* A right-aligned box for badges. */
        public Gtk.Box badge_box () {
            var b = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            b.halign = Gtk.Align.END;
            b.valign = Gtk.Align.CENTER;
            var wrap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            wrap.pack_end (b, false, false, 0);
            join (badges, c_badges, wrap);
            wrap.set_data<Gtk.Box> ("inner", b);
            wrap.show_all ();
            wrap.no_show_all = true;   // skipped by show_all (), so badges show themselves
            b.add.connect_after ((w) => w.show_all ());
            Responsive.get_default ().bind_property ("narrow", wrap, "visible",
                                                    BindingFlags.SYNC_CREATE | BindingFlags.INVERT_BOOLEAN);
            return wrap;
        }

        public static Gtk.Box inner (Gtk.Box wrap) {
            return wrap.get_data<Gtk.Box> ("inner");
        }

        public Gtk.Widget version_label (string text, string? second = null) {
            var cell = version_cell ();
            cell.set_text (text, second);
            return cell;
        }

        /* An empty version cell, for rows that are filled in and reused. */
        public VersionCell version_cell () {
            var cell = new VersionCell ();
            join (version, c_version, cell);
            Responsive.hide_when_narrow (cell);
            return cell;
        }

        public Gtk.Widget sized_button (Gtk.Widget b) {
            b.valign = Gtk.Align.CENTER;
            join (button, c_button, b);
            return b;
        }
    }

    /*
     * A package in a long list: icon, name and summary, badges, version and
     * one button. Built once; subclasses fill it in with bind (), so the list
     * can reuse it, and set up the button.
     */
    public abstract class PackageRow : Gtk.ListBoxRow {
        protected RowColumns cols;
        protected Gtk.Image icon = new Gtk.Image ();
        protected Gtk.Label title = new Gtk.Label ("");
        protected Gtk.Label sum = Util.dim_label ("");
        protected Gtk.Box badges;
        protected VersionCell version;
        protected Gtk.Button button = new Gtk.Button ();
        private Gtk.Box badge_wrap;
        private Gtk.Widget button_cell;

        protected PackageRow (RowColumns cols) {
            this.cols = cols;
            activatable = true;
            var box = Util.row_box (8);
            box.add (icon);
            Responsive.hide_when_compact (icon);

            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text.hexpand = true;
            title.xalign = 0;
            title.ellipsize = Pango.EllipsizeMode.END;
            title.width_chars = 10;   // other columns are hidden first
            title.get_style_context ().add_class ("sm-pkg-name");
            text.add (title);
            sum.ellipsize = Pango.EllipsizeMode.END;
            text.add (sum);
            box.add (text);

            badge_wrap = cols.badge_box ();
            badges = RowColumns.inner (badge_wrap);
            box.add (badge_wrap);
            version = cols.version_cell ();
            box.add (version);
            button_cell = cols.sized_button (button);
            box.add (button_cell);
            add (box);
        }

        /* After a reused row was filled in: widens the columns its new content needs. */
        protected void refit () {
            cols.refit ({ badge_wrap, version, button_cell });
        }
    }

    /* A version, and below it a size or date. Its text can change when the row is reused. */
    public class VersionCell : Gtk.Box {
        private Gtk.Label main;
        private Gtk.Label second;

        public VersionCell () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 2);
            valign = Gtk.Align.CENTER;
            main = Util.dim_label ("");
            main.xalign = 1;
            main.ellipsize = Pango.EllipsizeMode.END;   // the full version shows on hover
            main.max_width_chars = 16;
            add (main);
            second = Util.dim_label ("");
            second.xalign = 1;
            second.no_show_all = true;
            add (second);
        }

        public void set_text (string text, string? below = null) {
            if (main.label != text) main.label = text;
            main.tooltip_text = text.length > 16 ? text : null;
            second.visible = below != null;
            if (below != null && second.label != below) second.label = below;
        }
    }

    /* Screenshots, cached on disk. Fetched with GIO, or curl as a fallback. */
    namespace Images {
        public async Gdk.Pixbuf? load (string url, int max_width, Cancellable? c = null) {
            var dir = Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", "screenshots");
            DirUtils.create_with_parents (dir, 0755);
            var path = Path.build_filename (dir, Checksum.compute_for_string (ChecksumType.SHA1, url));
            if (!FileUtils.test (path, FileTest.EXISTS)) {
                bool ok = false;
                try {
                    var src = File.new_for_uri (url);
                    yield src.copy_async (File.new_for_path (path), FileCopyFlags.OVERWRITE,
                                          Priority.LOW, c, null);
                    ok = true;
                } catch (Error e) {
                    debug ("GIO fetch failed (%s), trying curl", e.message);
                }
                if (!ok && (url.has_prefix ("https://") || url.has_prefix ("http://"))) {
                    try {
                        var p = new Subprocess (SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE,
                                                "curl", "-sfL", "--max-time", "20", "-o", path + ".part", url);
                        yield p.wait_async (c);
                        if (p.get_successful ()) FileUtils.rename (path + ".part", path);
                    } catch (Error e) {
                        debug ("curl failed: %s", e.message);
                    }
                }
            }
            try {
                return new Gdk.Pixbuf.from_file_at_scale (path, max_width, -1, true);
            } catch (Error e) {
                return null;
            }
        }
    }
}
