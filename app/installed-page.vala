/* The Installed page: everything installed, from every source. */
namespace SolusSM.App {

    public class InstalledPage : ListPage {
        private GenericArray<Package> all = new GenericArray<Package> ();
        private GenericArray<Package> matching = new GenericArray<Package> ();
        private string? date_kind = null;
        private Gtk.ComboBoxText sort;
        private Gtk.Button dir_button;
        private bool reversed = false;

        /* Default direction of each sort order. */
        private bool ascending () {
            bool asc = sort.active_id == "name" || sort.active_id == "installed";
            return reversed ? !asc : asc;
        }

        private void sync_dir () {
            bool asc = ascending ();
            ((Gtk.Image) dir_button.image).icon_name = asc ? "view-sort-ascending-symbolic" : "view-sort-descending-symbolic";
            switch (sort.active_id) {
            case "size":      dir_button.tooltip_text = asc ? _("Smallest first") : _("Biggest first"); break;
            case "updated":   dir_button.tooltip_text = asc ? _("Least recently updated first") : _("Most recently updated first"); break;
            case "installed": dir_button.tooltip_text = asc ? _("Oldest first") : _("Newest first"); break;
            default:          dir_button.tooltip_text = asc ? _("A to Z") : _("Z to A"); break;
            }
        }

        public InstalledPage (PageHost host) {
            base (host, _("Search installed software"), 150);
            filter.add_kind (SourceKinds.SOLUS, Util.repository_title (host.registry));
            filter.add_kind (SourceKinds.THIRD, _("Third Party"));
            filter.add_kind (SourceKinds.LOCAL, _("Local packages"));
#if HAVE_FLATPAK || MOCK_BACKENDS
            filter.add_kind (SourceKinds.FLATPAK, _("Flatpak apps"));
            filter.add_kind (SourceKinds.RUNTIMES, _("Flatpak runtimes"));
#endif
#if HAVE_SNAP || MOCK_BACKENDS
            filter.add_kind (SourceKinds.SNAP, "Snap");
#endif
            filter.add_toggle ("attention", _("Needs attention"));
            // The arrow button reverses the order.
            sort = new Gtk.ComboBoxText ();
            sort.append ("name", _("By name"));
            sort.append ("updated", _("By last update"));
            sort.append ("installed", _("By install date"));
            sort.append ("size", _("By size"));
            Util.steady_width (sort);
            sort.active_id = "name";
            sort.tooltip_text = _("Sort order");
            sort.changed.connect (() => { reversed = false; sync_dir (); sort_all (); refilter (); });
            dir_button = new Gtk.Button.from_icon_name ("view-sort-ascending-symbolic", Gtk.IconSize.BUTTON);
            dir_button.clicked.connect (() => { reversed = !reversed; sync_dir (); sort_all (); refilter (); });
            var sort_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            sort_box.get_style_context ().add_class ("linked");
            sort_box.add (sort);
            sort_box.add (dir_button);
            bar.add (sort_box);
            Responsive.hide_when_compact (sort_box);
            sync_dir ();
            add (new Clamp (bar));
            add (results);
        }

        protected override void changed () { refilter (); }
        protected override Gtk.ListBoxRow make_row (int i) { return new InstalledRow (matching[i], host, cols, date_kind); }
        protected override void bind_row (Gtk.ListBoxRow row, int i) { ((InstalledRow) row).bind (matching[i], date_kind); }
        protected override void open_row (Gtk.ListBoxRow row) { host.show_details.begin (((InstalledRow) row).package); }


        public async void reload () {
            all = yield host.registry.list_installed ();
            sort_all ();
            refilter (true);
        }

        private void sort_all () {
            int dir = ascending () ? 1 : -1;
            var by = sort.active_id;
            all.sort_with_data ((a, b) => {
                int64 x = 0, y = 0;
                if (by == "size") { x = (int64) a.installed_size; y = (int64) b.installed_size; }
                else if (by == "updated") { x = a.updated_at; y = b.updated_at; }
                else if (by == "installed") { x = a.installed_at; y = b.installed_at; }
                int c = x == y ? 0 : (x < y ? -1 : 1);
                if (c == 0) return strcmp (a.name.down (), b.name.down ()) * (by == "name" ? dir : 1);
                return c * dir;
            });
        }

        private bool matches_filter (Package p) {
            if (!filter.shows (p)) return false;
            if (filter.toggle ("attention")) return p.is_obsolete || p.is_stale || p.missing_deps.length > 0;
            return true;
        }

        /* keep_position: the same list again, after an install or removal; else a new search, filter or order. */
        private void refilter (bool keep_position = false) {
            int64 t0 = get_monotonic_time ();
            var q = search.text.down ().strip ();
            matching = new GenericArray<Package> ();
            uint64 bytes = 0;
            foreach (var p in all) {
                if (!matches_filter (p)) continue;
                if (q != "" && !(q in p.name.down ()) && !(q in p.summary.down ())) continue;
                matching.add (p);
                bytes += p.installed_size;
            }
            int total = (int) matching.length;
            // Nested ?: with temporary strings is unsafe in Vala.
            string text;
            if (total == 0) text = _("Nothing matches.");
            else text = ngettext ("%d package", "%d packages", total).printf (total);
            if (total > 0 && bytes > 0) text += " · " + _("%s on disk").printf (Format.size ((int64) bytes));
            count.label = text;
            list.visible = total > 0;
            date_kind = sort.active_id == "updated" || sort.active_id == "installed" ? sort.active_id : null;
            show_rows ((int) matching.length, keep_position);
            Util.report_slow ("installed: refilter", t0);
        }
    }

    /* A package in the Installed list. Its widgets are made once and filled in by bind (), so the list can reuse it. */
    public class InstalledRow : PackageRow {
        public Package package { get; private set; }

        /* date_kind "updated" or "installed" shows that date instead of the size. */
        public InstalledRow (Package p, PageHost host, RowColumns cols, string? date_kind = null) {
            base (cols);
            button.image = new Gtk.Image.from_icon_name ("user-trash-symbolic", Gtk.IconSize.BUTTON);
            button.get_style_context ().add_class ("flat");
            button.clicked.connect (() => host.apply.begin ({ new PackageAction (ActionKind.REMOVE, package.pkg_ref) }, Operation.REMOVE));
            bind (p, date_kind);
        }

        public void bind (Package p, string? date_kind) {
            bool reused = package != null;
            package = p;
            Util.set_package_icon (icon, p, 32);
            title.label = p.name;
            sum.label = p.summary;

            // Source badge, then problems.
            Util.BadgeSpec[] specs = {};
            var kind = SourceKinds.of (p);
            if (kind == SourceKinds.LOCAL) specs += Util.BadgeSpec () { text = _("local"), css = "src-local", tip = null };
            else specs += Util.BadgeSpec () { text = Format.origin_label (p), css = "src-" + (kind == SourceKinds.RUNTIMES ? "flatpak" : kind), tip = p.origin_detail };
            if (p.is_obsolete) specs += Util.BadgeSpec () { text = _("obsolete"), css = "problem", tip = _("Solus has retired this package.") };
            if (p.is_stale) specs += Util.BadgeSpec () { text = _("stale"), css = "problem",
                                                          tip = _("Not from any source and no new release for over a year.") };
            if (p.missing_deps.length > 0) specs += Util.BadgeSpec () { text = _("broken"), css = "problem",
                tip = _("Needs %s, which is no longer available.").printf (string.joinv (", ", p.missing_deps)) };
            Util.set_badges (badges, specs);

            string? second = p.installed_size > 0 ? Format.size ((int64) p.installed_size) : null;
            int64 t = date_kind == "updated" ? p.updated_at : (date_kind == "installed" ? p.installed_at : 0);
            if (date_kind != null) second = t > 0 ? Format.date (t) : _("date unknown");
            version.set_text (p.installed_version ?? "", second);

            bool can = p.removal_block == RemovalBlock.NONE;
            if (button.sensitive != can) button.sensitive = can;
            button.tooltip_text = can ? _("Remove %s").printf (p.name) : Format.removal_blocked (p);
            button.has_tooltip = true;
            if (reused) refit ();
        }
    }
}
