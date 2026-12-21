/* The sources menu of Browse and Installed, with a checkbox per kind of source and extra toggles. */
namespace SolusSM.App {

    public class SourceFilter : Gtk.MenuButton {
        private HashTable<string, Gtk.CheckButton> kinds = new HashTable<string, Gtk.CheckButton> (str_hash, str_equal);
        private HashTable<string, Gtk.CheckButton> toggles = new HashTable<string, Gtk.CheckButton> (str_hash, str_equal);
        private string[] order = {};
        private Gtk.Box box;
        private Gtk.Label caption;
        private bool has_toggles = false;

        public signal void changed ();

        public SourceFilter () {
            box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            box.margin = 10;
            var pop = new Gtk.Popover (this);
            pop.add (box);
            GtkCompat.set_popover (this, pop);
            var inner = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            caption = new Gtk.Label (_("All sources"));
            // Fixed width, so the search box doesn't move.
            caption.width_chars = caption.max_width_chars = 14;
            caption.ellipsize = Pango.EllipsizeMode.END;
            caption.xalign = 0;
            inner.add (caption);
            inner.add (new Gtk.Image.from_icon_name ("pan-down-symbolic", Gtk.IconSize.BUTTON));
            add (inner);
            tooltip_text = _("Which sources to show");
        }

        public void add_kind (string id, string title, bool on = true) {
            var c = new Gtk.CheckButton.with_label (title);
            c.active = on;
            c.toggled.connect (() => { update_label (); changed (); });
            kinds.insert (id, c);
            order += id;
            box.add (c);
            box.show_all ();
            update_label ();
        }

        /* Puts the kinds in this order; ones it doesn't name go last. */
        public void arrange (string[] ids) {
            string[] o = {};
            foreach (var id in ids) if (kinds.contains (id)) o += id;
            foreach (var id in order) if (!(id in o)) o += id;
            for (int i = 0; i < o.length; i++) box.reorder_child (kinds.lookup (o[i]), i);
            order = o;
            update_label ();
        }

        private string[] switched_off = {};

        /* A kind whose source is disabled is hidden from the menu and the list. */
        public void set_offered (string id, bool on) {
            string[] o = {};
            foreach (var x in switched_off) if (x != id) o += x;
            if (!on) o += id;
            switched_off = o;
            var c = kinds.lookup (id);
            if (c == null) return;
            c.visible = on;
            c.no_show_all = !on;
            if (!on) c.active = true;   // keeps the label "All sources"
            update_label ();
        }

        public void add_toggle (string id, string title) {
            if (!has_toggles) {
                var sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);
                sep.margin_top = sep.margin_bottom = 4;
                box.add (sep);
                has_toggles = true;
            }
            var c = new Gtk.CheckButton.with_label (title);
            c.toggled.connect (() => { update_label (); changed (); });
            toggles.insert (id, c);
            box.add (c);
            box.show_all ();
        }

        public bool shows (Package p) {
            var k = SourceKinds.of (p);
            if (k in switched_off) return false;
            var c = kinds.lookup (k);
            return c == null || c.active;
        }

        public bool toggle (string id) {
            var c = toggles.lookup (id);
            return c != null && c.active;
        }

        private void update_label () {
            int on = 0;
            string? only = null;
            int offered = 0;
            foreach (var id in order) {
                var c = kinds.lookup (id);
                if (!c.visible) continue;
                offered++;
                if (c.active) { on++; only = c.label; }
            }
            string text;
            if (on == offered) text = _("All sources");
            else if (on == 0) text = _("No sources");
            else if (on == 1) text = only;
            else text = ngettext ("%d of %d source", "%d of %d sources", offered).printf (on, offered);
            foreach (var t in toggles.get_values ()) if (t.active) text += " · " + t.label.down ();
            caption.label = text;
            tooltip_text = text == _("All sources") ? _("Which sources to show") : text;
        }
    }
}
