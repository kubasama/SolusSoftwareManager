/* Like Gtk.StackSidebar, with counts next to page names. Pages in `bottom` go at the bottom. */
namespace SolusSM.App {

    public class Sidebar : Gtk.Box {
        private Gtk.ListBox top_list;
        private Gtk.ListBox bottom_list;
        private Gtk.Stack stack;
        private HashTable<string, Gtk.Label> counts = new HashTable<string, Gtk.Label> (str_hash, str_equal);
        private GenericArray<Gtk.Label> titles = new GenericArray<Gtk.Label> ();
        private bool compact = false;
        private bool syncing = false;

        /* A page was clicked, even the current one. */
        public signal void page_activated (string page);

        public Sidebar (Gtk.Stack stack, string[] bottom = {}) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.stack = stack;
                        hexpand = false;   // otherwise the labels make it expand
            get_style_context ().add_class ("sidebar");

            top_list = make_list ();
            bottom_list = make_list ();
            foreach (var child in stack.get_children ()) {
                string name, title, icon;
                stack.child_get (child, "name", out name, "title", out title, "icon-name", out icon);
                var row = make_row (name, title, icon);
                row.show_all ();
                row.no_show_all = true;
                (name in bottom ? bottom_list : top_list).add (row);
                // The row is only visible while its page is.
                child.bind_property ("visible", row, "visible", BindingFlags.SYNC_CREATE);
            }
            var scroll = Util.vscroll (top_list);
            add (scroll);
            // A separator, then the bottom pages.
            if (bottom_list.get_children ().length () > 0) {
                add (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
                bottom_list.margin_top = bottom_list.margin_bottom = 4;
                add (bottom_list);
            }

            stack.notify["visible-child-name"].connect (sync);
            sync ();
            // Icons only in a small window.
            Responsive.get_default ().notify["compact"].connect (() => set_compact (Responsive.get_default ().compact));
        }

        private void set_compact (bool on) {
            compact = on;
            foreach (var l in titles) {
                l.visible = !on;
                // The name as a tooltip when hidden.
                l.get_ancestor (typeof (Gtk.ListBoxRow)).tooltip_text = on ? l.label : null;
            }
            foreach (var k in counts.get_keys ()) {
                var c = counts.lookup (k);
                c.visible = !on && c.label != "";
            }
            fixed_width = -1;
            queue_resize ();
        }

        private Gtk.ListBox make_list () {
            var l = new Gtk.ListBox ();
            l.selection_mode = Gtk.SelectionMode.SINGLE;
            l.get_style_context ().add_class ("sidebar");
            // Navigate on activation only. Selection also changes when the list gets
            // focus, and sync () undoes that.
            l.row_selected.connect ((row) => { if (!syncing) Idle.add (() => { sync (); return Source.REMOVE; }); });
            l.row_activated.connect ((row) => {
                stack.visible_child_name = row.get_data<string> ("page");
                sync ();
                page_activated (row.get_data<string> ("page"));
            });
            return l;
        }

        private Gtk.ListBoxRow make_row (string name, string title, string? icon) {
            var row = new Gtk.ListBoxRow ();
            row.set_data<string> ("page", name);
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            box.margin = 10;
            box.margin_start = 12;
            if (icon != null) {
                var img = new Gtk.Image.from_icon_name (icon, Gtk.IconSize.MENU);
                img.pixel_size = 16;
                img.valign = Gtk.Align.CENTER;
                box.add (img);
            }
            var l = new Gtk.Label (title);
            l.xalign = 0;
            l.ellipsize = Pango.EllipsizeMode.END;
            l.valign = Gtk.Align.CENTER;
            l.hexpand = true;
            box.add (l);
            titles.add (l);
            var c = new Gtk.Label ("");
            c.get_style_context ().add_class ("sm-count");
            c.no_show_all = true;
            c.valign = Gtk.Align.CENTER;
            box.add (c);
            counts.insert (name, c);
            row.add (box);
            return row;
        }

        private int fixed_width = -1;

        /* Measured once with a long count on every row, so counts never change the width. */
        private int width () {
            if (fixed_width > 0) return fixed_width;
            if (compact) {
                int cmin, cnat;
                base.get_preferred_width (out cmin, out cnat);
                fixed_width = cnat;
                return fixed_width;
            }
            var saved = new HashTable<string, string> (str_hash, str_equal);
            foreach (var k in counts.get_keys ()) {
                var c = counts.lookup (k);
                saved.insert (k, c.visible ? c.label : "");
                c.label = "888.8 MB";
                c.visible = true;
            }
            int min, nat;
            base.get_preferred_width (out min, out nat);
            foreach (var k in counts.get_keys ()) set_badge (k, saved.lookup (k));
            fixed_width = int.max (200, nat);
            return fixed_width;
        }

        public override void get_preferred_width (out int min, out int nat) {
            min = nat = width ();
        }
        /* Used during allocation, so it must match. */
        public override void get_preferred_width_for_height (int height, out int min, out int nat) {
            min = nat = width ();
        }

        public override void style_updated () {
            base.style_updated ();
            fixed_width = -1;   // measure again
        }

        /* Highlights the current page. */
        private void sync () {
            syncing = true;
            foreach (var list in new Gtk.ListBox[] { top_list, bottom_list }) {
                Gtk.ListBoxRow? hit = null;
                foreach (var r in list.get_children ()) {
                    var row = (Gtk.ListBoxRow) r;
                    if (row.get_data<string> ("page") == stack.visible_child_name) hit = row;
                }
                if (hit != null) list.select_row (hit); else list.unselect_all ();
            }
            syncing = false;
        }

        /* 0 hides the count. */
        public void set_count (string page, int n) {
            set_badge (page, n > 0 ? n.to_string () : "");
        }

        /* Short text next to a page name, "" to hide it. */
        public void set_badge (string page, string text) {
            var c = counts.lookup (page);
            if (c == null) return;
            c.label = text;
            c.visible = text != "" && !compact;
        }
    }
}
