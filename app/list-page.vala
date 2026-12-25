/*
 * A page with a search box, a source filter and a long list of rows:
 * Browse and Installed. Subclasses say what a search does and how their
 * rows are made, filled in and opened.
 */
namespace SolSM.App {

    public abstract class ListPage : Gtk.Box {
        protected unowned PageHost host;
        protected Gtk.SearchEntry search = new Gtk.SearchEntry ();
        public SourceFilter filter = new SourceFilter ();
        /* The search box and filter; subclasses may add controls. */
        protected Gtk.Box bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        protected Gtk.Label count = Util.dim_label ("");
        protected VirtualList list;
        protected RowColumns cols = new RowColumns (true);
        /* The count and the list, scrolling. */
        protected Gtk.ScrolledWindow results;
        private uint search_id = 0;

        /* delay_ms: how long typing pauses before searching. */
        protected ListPage (PageHost host, string placeholder, uint delay_ms) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.host = host;
            search.width_chars = 8;
            search.placeholder_text = placeholder;
            search.hexpand = true;
            search.search_changed.connect (() => {
                if (search_id != 0) Source.remove (search_id);
                search_id = Timeout.add (delay_ms, () => { search_id = 0; changed (); return Source.REMOVE; });
            });
            filter.changed.connect (() => changed ());
            bar.margin = 18;
            bar.margin_bottom = 12;
            bar.add (search);
            bar.add (filter);
            Responsive.hide_when_compact (filter);

            var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            inner.margin = 18;
            inner.margin_top = 0;
            inner.add (count);
            results = new Gtk.ScrolledWindow (null, null);
            Glide.add_to (results);
            results.hscrollbar_policy = Gtk.PolicyType.NEVER;
            results.vexpand = true;
            list = new VirtualList (results, (i) => make_row (i));
            list.set_binder ((row, i) => bind_row (row, i));
            list.rows_added.connect (() => cols.fit ());
            list.row_activated.connect (open_row);
            inner.add (list);
            results.add (new Clamp (inner));
        }

        public void focus_search () { search.grab_focus (); }

        /* Drops a search still waiting for typing to pause. */
        protected void cancel_pending_search () {
            if (search_id != 0) { Source.remove (search_id); search_id = 0; }
        }

        /* The search text or the filter changed. */
        protected abstract void changed ();
        protected abstract Gtk.ListBoxRow make_row (int index);
        protected abstract void bind_row (Gtk.ListBoxRow row, int index);
        protected abstract void open_row (Gtk.ListBoxRow row);

        /* New contents: fresh columns, then n rows. keep_position after an install or removal. */
        protected void show_rows (int n, bool keep_position) {
            cols = new RowColumns (true);
            list.reset (n, keep_position);
        }
    }
}
