/* The Browse page: search every source and install. */
namespace SolSM.App {

    public class BrowsePage : ListPage {
        private Gtk.Stack states;
        private uint generation = 0;
        private GenericArray<AppGroup> results_found = new GenericArray<AppGroup> ();

        public BrowsePage (PageHost host) {
            base (host, Util.search_hint (host.settings), 250);
            // In the order of Preferences → Sources. Kinds no backend offers are hidden (MainWindow.offer_sources).
            foreach (var k in SourceKinds.all ())
                if (k.in_browse) filter.add_kind (k.key, k.browse_label ());
            Util.follow_source_order (filter, host.settings);
            host.settings.backends_changed.connect (() => search.placeholder_text = Util.search_hint (host.settings));
            add (new Clamp (bar));

            states = new Gtk.Stack ();
            states.vexpand = true;
            states.add_named (Util.status_page ("system-search-symbolic", _("Find software"),
                _("Search by name or what it does, e.g. \"image editor\".")), "start");
            states.add_named (Util.status_page ("edit-find-symbolic", _("Nothing found"), _("Try another word.")), "none");
            states.add_named (results, "results");
            add (states);
        }

        protected override void changed () { run_search.begin (); }
        protected override Gtk.ListBoxRow make_row (int i) { return new BrowseRow (results_found[i], host, cols); }
        protected override void bind_row (Gtk.ListBoxRow row, int i) { ((BrowseRow) row).bind (results_found[i]); }
        protected override void open_row (Gtk.ListBoxRow row) {
            var g = ((BrowseRow) row).group;
            host.show_details.begin (g.primary, g);
        }

        /* Searches and waits for the results. Used by the smoke test. */
        public async void search_now (string text) {
            search.text = text;
            cancel_pending_search ();
            yield run_search ();
        }

        public AppGroup? first_result () {
            var row = list.row_at (0) as BrowseRow;
            return row != null ? row.group : null;
        }

        /* Runs the current search again after installs or removals. */
        private bool order_hooked = false;

        public async void reload () {
            if (!order_hooked) {
                order_hooked = true;
                host.settings.source_order_changed.connect (() => run_search.begin ());
            }
            if (search.text.strip () != "") yield run_search (true);
        }

        /* keep_position: the same search again, after an install or removal. */
        private async void run_search (bool keep_position = false) {
            var q = search.text.strip ();
            var gen = ++generation;
            if (q.length < 2) {
                states.visible_child_name = "start";
                return;
            }
            var found = yield host.registry.search (q);
            if (gen != generation) return;   // a newer search started
            // The same app from several sources is one row.
            var shown = new GenericArray<Package> ();
            foreach (var p in found) if (filter.shows (p)) shown.add (p);
            results_found = AppGroup.group (shown, host.settings.source_order ());
            int n = (int) results_found.length;
            count.label = ngettext ("%d result", "%d results", n).printf (n);
            show_rows (n, keep_position);
            states.visible_child_name = n == 0 ? "none" : "results";
        }
    }

    /* An app in Browse, with its sources. Made once and filled in by bind (), so the list can reuse it. */
    public class BrowseRow : PackageRow {
        public AppGroup group { get; private set; }
        private unowned PageHost host;

        public BrowseRow (AppGroup g, PageHost host, RowColumns cols) {
            base (cols);
            this.host = host;
            // Install or Remove, depending on the app; bind () sets which.
            button.clicked.connect (on_button);
            bind (g);
        }

        private void on_button () {
            var installed = group.installed_member ();
            if (installed == null)
                host.apply.begin ({ new PackageAction (ActionKind.INSTALL, group.primary.pkg_ref) }, Operation.INSTALL);
            else
                host.apply.begin ({ new PackageAction (ActionKind.REMOVE, installed.pkg_ref) }, Operation.REMOVE);
        }

        public void bind (AppGroup g) {
            bool reused = group != null;
            group = g;
            var p = g.primary;
            var installed = g.installed_member ();
            Util.set_package_icon (icon, g.icon_source (), Util.LIST_ICON_SIZE);
            title.label = g.display_name;
            sum.label = g.summary;
            Util.BadgeSpec[] specs = {};
            foreach (var m in g.members) specs += Util.source_badge_spec (m);
            Util.set_badges (badges, specs);
            version.set_text (p.available_version ?? p.installed_version ?? "");

            // Change only what differs: a new label or style class restyles and resizes the button.
            bool install = installed == null;
            string label = install ? _("Install") : _("Remove");
            if (button.label != label) button.label = label;
            var ctx = button.get_style_context ();
            if (ctx.has_class ("suggested-action") != install) {
                if (install) ctx.add_class ("suggested-action"); else ctx.remove_class ("suggested-action");
            }
            bool blocked = install ? host.install_blocked (p) : installed.removal_block != RemovalBlock.NONE;
            if (button.sensitive == blocked) button.sensitive = !blocked;
            string tip;
            if (install) tip = blocked ? _("Blocked by pending %s updates").printf (host.registry.get_backend (p.pkg_ref.backend_id).short_name ())
                                       : _("Install from %s").printf (Format.origin_label (p));
            else tip = blocked ? Format.removal_blocked (installed)
                               : _("Remove the %s version").printf (Format.origin_label (installed));
            if (button.tooltip_text != tip) button.tooltip_text = tip;
            if (reused) refit ();
        }
    }
}
