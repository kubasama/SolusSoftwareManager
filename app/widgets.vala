/* Layout helpers GTK3 doesn't have. */
namespace SolSM.App {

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

    /*
     * A vertical box for wrapped text that may be added later. GTK3 remembers
     * that an empty box has a fixed size, also once there is text in it. The
     * text then gets the height it has unwrapped and is drawn over what follows.
     */
    public class TextBox : Gtk.Box {
        public TextBox (int spacing = 0) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: spacing);
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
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
     * Makes the mouse wheel and the scrollbar glide. GTK3 jumps a whole step at
     * once, and in a long list a pixel of the scrollbar is several rows. Here
     * the view closes in on where it was sent, a bit each frame. Touchpads
     * scroll smoothly by themselves and are left to GTK, as is everything when
     * the desktop's animations are off.
     */
    public class Glide : Object {
        /* Time to cover 63 % of what is left, in seconds. The scrollbar has to keep up with the pointer. */
        const double WHEEL_TIME = 0.027;
        const double SCROLLBAR_TIME = 0.008;

        /* The view moved, just before the frame is laid out and drawn. */
        public signal void moved ();

        private double time = WHEEL_TIME;

        private unowned Gtk.ScrolledWindow sw;
        private double target = 0;
        private double at = 0;         // where the view is, with fractions
        private double shown = 0;      // the value set last
        private int64 last_frame = 0;
        private uint tick = 0;

        private Glide (Gtk.ScrolledWindow sw) {
            this.sw = sw;
            sw.scroll_event.connect (on_scroll);
            ((Gtk.Range) sw.get_vscrollbar ()).change_value.connect (on_scrollbar);
            sw.unmap.connect (stop);
        }

        public static void add_to (Gtk.ScrolledWindow sw) {
            sw.set_data<Glide> ("glide", new Glide (sw));   // lives as long as sw
        }

        private bool on_scroll (Gdk.EventScroll e) {
            unowned Gdk.Event ev = (Gdk.Event) e;
            var dev = ev.get_source_device ();
            bool wheel = dev == null || dev.input_source == Gdk.InputSource.MOUSE;
            if (!wheel || (e.state & (Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.CONTROL_MASK)) != 0
                || !Gtk.Settings.get_default ().gtk_enable_animations) {
                stop ();
                return false;
            }
            double notches;
            switch (e.direction) {
            case Gdk.ScrollDirection.UP: notches = -1; break;
            case Gdk.ScrollDirection.DOWN: notches = 1; break;
            case Gdk.ScrollDirection.SMOOTH: notches = e.delta_y; break;
            default: return false;
            }
            if (notches == 0) return false;

            var adj = sw.vadjustment;
            // The same distance per notch as GTK, on top of what is still to go.
            double from = tick != 0 && adj.value == shown ? target : adj.value;
            go (from + notches * Math.pow (adj.page_size, 2.0 / 3.0), WHEEL_TIME);
            return true;
        }

        /* Dragging the scrollbar, or a click beside its handle that moves it there. */
        private bool on_scrollbar (Gtk.ScrollType how, double value) {
            if (how != Gtk.ScrollType.JUMP || !Gtk.Settings.get_default ().gtk_enable_animations) {
                stop ();
                return false;
            }
            go (value, SCROLLBAR_TIME);
            return true;
        }

        private void go (double to, double time) {
            var adj = sw.vadjustment;
            this.time = time;
            if (tick == 0 || adj.value != shown) at = shown = adj.value;
            target = to.clamp (adj.lower, double.max (adj.lower, adj.upper - adj.page_size));
            if (tick == 0 && target != at) {
                last_frame = 0;
                tick = sw.add_tick_callback (on_frame);
            }
        }

        private bool on_frame (Gtk.Widget w, Gdk.FrameClock clock) {
            var adj = sw.vadjustment;
            if (adj.value != shown) { tick = 0; return Source.REMOVE; }   // moved by something else, e.g. the scrollbar
            int64 now = clock.get_frame_time ();
            // A late frame moves as far as the time that passed, within reason.
            double dt = last_frame == 0 ? 1 / 60.0 : ((now - last_frame) / 1000000.0).clamp (0, 0.05);
            last_frame = now;
            target = target.clamp (adj.lower, double.max (adj.lower, adj.upper - adj.page_size));   // the list may have changed
            at += (target - at) * (1 - Math.exp (-dt / time));
            bool done = Math.fabs (target - at) < 0.5;
            if (done) at = target;
            adj.value = Math.round (at);
            shown = adj.value;
            moved ();
            if (done) tick = 0;
            return done ? Source.REMOVE : Source.CONTINUE;
        }

        private void stop () {
            if (tick != 0) { sw.remove_tick_callback (tick); tick = 0; }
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
            // A glide moves the view while a frame is being made. The rows have to be
            // there in that same frame, or a fast drag of the scrollbar shows an empty list.
            var glide = sw.get_data<Glide> ("glide");
            if (glide != null) glide.moved.connect (update);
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
            place (row, i);
            return row;
        }

        /* Notes that row shows index i. */
        private void place (Gtk.ListBoxRow row, int i) {
            row.set_data<int> ("vl-index", i);
            var ctx = row.get_style_context ();
            if (i == n - 1) ctx.add_class ("sm-vlast"); else if (ctx.has_class ("sm-vlast")) ctx.remove_class ("sm-vlast");
        }

        /*
         * After a jump (the scrollbar was dragged) few rows on screen are still
         * needed. They all stay and are filled in for the new place, as making
         * new ones takes longer than a frame.
         */
        private void refill (int new_first, int new_last) {
            set_hovered (null);
            pressed = null;
            while (rows.length > new_last - new_first + 1) drop_last ();
            first = new_first;
            for (int k = 0; k < rows.length; k++) {
                if (headings[k] != null) { headings[k].unparent (); headings[k].destroy (); }
                headings[k] = make_heading (first + k);
                rows[k].unset_state_flags (Gtk.StateFlags.ACTIVE);
                binder (rows[k], first + k);
                place (rows[k], first + k);
            }
            queue_allocate ();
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

            // Rows on screen now that are still needed. With few, filling all in again is quicker than swapping.
            int kept = int.min (last, want_last) - int.max (first, want_first) + 1;
            if (kept <= 0 || (binder != null && kept < (int) rows.length / 2)) {
                if (binder != null && rows.length > 0) {
                    refill (want_first, want_last);
                } else {
                    clear ();
                    first = want_first;
                }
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

        /* For the Updates page, where the column fits its longest "old → new". */
        public Gtk.Widget version_label (string text, string? second = null) {
            var cell = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            cell.valign = Gtk.Align.CENTER;
            foreach (var line in new string?[] { text, second }) {
                if (line == null) continue;
                var l = Util.dim_label (line);
                l.xalign = 1;
                l.ellipsize = Pango.EllipsizeMode.END;
                l.max_width_chars = 16;
                l.has_tooltip = true;
                l.query_tooltip.connect ((x, y, keyboard, tip) => {
                    tip.set_text (l.label);
                    return l.get_layout ().is_ellipsized ();
                });
                cell.add (l);
            }
            join (version, c_version, cell);
            Responsive.hide_when_narrow (cell);
            return cell;
        }

        /* An empty version cell, for rows that are filled in and reused. */
        public VersionCell version_cell () {
            var cell = new VersionCell (12);   // a date fits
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
        protected TextLine title = new TextLine (10);   // other columns are hidden first
        protected TextLine sum = new TextLine ();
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
            title.get_style_context ().add_class ("sm-pkg-name");
            text.add (title);
            sum.get_style_context ().add_class ("dim-label");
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

    /*
     * One line of text in a list row, cut with "…" at the end. Unlike a
     * Gtk.Label it always asks for the same size, whatever its text, so filling
     * a reused row in lays nothing out again, and the text is shaped once, when
     * it is drawn. In a fast scroll that is most of the work of a frame.
     */
    public class TextLine : Gtk.Widget {
        private string text = "";
        private int chars;
        private bool at_end;
        private Pango.Layout? layout = null;
        private int line_h = 0;
        private int char_w = 0;

        /* chars: the width it asks for, in average characters. at_end: aligned to the end instead of the start. */
        public TextLine (int chars = 0, bool at_end = false) {
            this.chars = chars;
            this.at_end = at_end;
            set_has_window (false);
            visible = true;
        }

        static construct {
            set_css_name ("label");
        }

        public string label {
            get { return text; }
            set {
                if (value == text) return;
                text = value;
                if (layout != null) layout.set_text (one_line (text), -1);
                get_accessible ().set_name (text);
                queue_draw ();
            }
        }

        private static string one_line (string s) {
            return "\n" in s ? s.replace ("\n", " ") : s;
        }

        /* Whether the text is cut at its present width. */
        public bool is_cut () {
            make_layout ();
            layout.set_width (get_allocated_width () * Pango.SCALE);
            return layout.is_ellipsized ();
        }

        private void make_layout () {
            if (layout != null) return;
            layout = create_pango_layout (one_line (text));
            layout.set_ellipsize (Pango.EllipsizeMode.END);
            layout.set_single_paragraph_mode (true);
            var m = layout.get_context ().get_metrics (null, null);
            line_h = (m.get_ascent () + m.get_descent () + Pango.SCALE - 1) / Pango.SCALE;
            char_w = int.max (m.get_approximate_char_width (), m.get_approximate_digit_width ());
        }

        public override void style_updated () {
            layout = null;   // the font may have changed
            base.style_updated ();
        }

        public override void screen_changed (Gdk.Screen? before) {
            layout = null;
        }

        public override void direction_changed (Gtk.TextDirection before) {
            layout = null;
            base.direction_changed (before);
        }

        public override Gtk.SizeRequestMode get_request_mode () { return Gtk.SizeRequestMode.CONSTANT_SIZE; }

        public override void get_preferred_width (out int min, out int nat) {
            make_layout ();
            min = nat = (chars * char_w + Pango.SCALE - 1) / Pango.SCALE;
        }

        public override void get_preferred_height (out int min, out int nat) {
            make_layout ();
            min = nat = line_h;
        }

        public override bool draw (Cairo.Context cr) {
            if (text == "") return false;
            make_layout ();
            int w = get_allocated_width ();
            layout.set_width (w * Pango.SCALE);
            bool right = at_end != (get_direction () == Gtk.TextDirection.RTL);
            // With a width set Pango aligns the line itself, by the direction of its text.
            layout.set_alignment (Pango.Alignment.LEFT);
            Pango.Rectangle ink, box;
            layout.get_pixel_extents (out ink, out box);
            int x = (right ? w - box.width : 0) - box.x;
            int y = (get_allocated_height () - box.height) / 2;
            get_style_context ().render_layout (cr, x, y, layout);
            return false;
        }
    }

    /*
     * A version, and below it a size or date. Its text can change when the row
     * is reused. In the long lists it always has the same width, whatever the
     * versions and the window, so nothing moves between searches, pages and
     * window sizes. A longer version is cut and shown whole on hover.
     */
    public class VersionCell : Gtk.Box {
        private TextLine main;
        private TextLine second;

        public VersionCell (int chars) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 2);
            valign = Gtk.Align.CENTER;
            main = new TextLine (chars, true);
            main.get_style_context ().add_class ("dim-label");
            add (main);
            second = new TextLine (0, true);
            second.get_style_context ().add_class ("dim-label");
            second.no_show_all = true;
            second.visible = false;
            add (second);
            second.has_tooltip = true;
            second.query_tooltip.connect ((x, y, keyboard, tip) => {
                tip.set_text (second.label);
                return second.is_cut ();
            });
            main.has_tooltip = true;
            main.query_tooltip.connect ((x, y, keyboard, tip) => {
                tip.set_text (main.label);
                return main.is_cut ();
            });
        }

        public void set_text (string text, string? below = null) {
            main.label = text;
            if (second.visible != (below != null)) second.visible = below != null;
            if (below != null) second.label = below;
        }
    }

    namespace Images {
        /* A screenshot, null if it can't be had. */
        public async Gdk.Pixbuf? load (string url, int max_width) {
            var path = yield fetch (url, screenshots ());
            try {
                return new Gdk.Pixbuf.from_file_at_scale (path, max_width, -1, true);
            } catch (Error e) {
                return null;
            }
        }
    }
}
