/* The Updates page, grouped by source. Flatpak runtimes are shown as one row. */
namespace SolSM.App {

    public class UpdatesPage : Gtk.Box {
        private unowned PageHost host;
        private Gtk.Stack states;
        private Gtk.Box list_box;        // the notes, then the groups
        private Gtk.Box groups_box;
        private Gtk.Box empty_box;       // the notes, then "Everything is up to date"
        private Gtk.Box notes_box;       // in one of the two, see place_notes
        private Gtk.Box? notes_page = null;
        private Gtk.Label summary;
        private Gtk.Button update_button;
        private Gtk.ActionBar action_bar;
        private Gtk.Revealer bar_revealer;   // ActionBar's own animation is unreliable
        private UpdateModel? model = null;
        private RowColumns cols;
        private Gtk.Button check_again;
        private Gtk.Image empty_icon;
        private Gtk.Label empty_title;
        private Gtk.Label empty_sub;
        private bool checking = false;

        public UpdatesPage (PageHost host) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.host = host;

            states = new Gtk.Stack ();
            states.transition_type = Gtk.StackTransitionType.CROSSFADE;
            states.vexpand = true;


            // Shown when there are no updates, see set_checking.
            check_again = new Gtk.Button.with_label (_("Check Again"));
            check_again.halign = Gtk.Align.CENTER;
            check_again.action_name = "win.refresh";
            var empty = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            empty.valign = Gtk.Align.CENTER;
            empty.halign = Gtk.Align.CENTER;
            empty_icon = new Gtk.Image.from_icon_name ("emblem-ok-symbolic", Gtk.IconSize.DIALOG);
            empty_icon.pixel_size = 96;
            empty_icon.get_style_context ().add_class ("dim-label");
            empty.add (empty_icon);
            empty_title = new Gtk.Label ("");
            empty_title.get_style_context ().add_class ("sm-title");
            empty.add (empty_title);
            empty_sub = new Gtk.Label ("");
            empty_sub.get_style_context ().add_class ("dim-label");
            empty_sub.justify = Gtk.Justification.CENTER;
            empty_sub.wrap = true;
            empty_sub.max_width_chars = 50;
            empty.add (empty_sub);
            empty.add (check_again);
            empty.vexpand = true;
            empty_box = new TextBox ();
            empty_box.margin = 18;
            empty_box.margin_top = 6;
            empty_box.add (empty);
            var empty_sw = new Gtk.ScrolledWindow (null, null);
            Glide.add_to (empty_sw);
            empty_sw.hscrollbar_policy = Gtk.PolicyType.NEVER;
            empty_sw.add (new Clamp (empty_box));
            states.add_named (empty_sw, "empty");
            states.add_named (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), "blank");

            list_box = new TextBox ();
            list_box.margin = 18;
            list_box.margin_top = 6;
            groups_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            list_box.add (groups_box);
            notes_box = new TextBox ();
            var sw = new Gtk.ScrolledWindow (null, null);
            Glide.add_to (sw);
            sw.hscrollbar_policy = Gtk.PolicyType.NEVER;
            sw.add (new Clamp (list_box));
            states.add_named (sw, "list");

            add (states);

            action_bar = new Gtk.ActionBar ();
            summary = new Gtk.Label ("");
            summary.ellipsize = Pango.EllipsizeMode.END;
            action_bar.pack_start (summary);
            update_button = new Gtk.Button.with_label (_("Update"));
            update_button.get_style_context ().add_class ("suggested-action");
            update_button.clicked.connect (on_update);
            action_bar.pack_end (update_button);
            var none = new Gtk.Button.with_label (_("Select none"));
            none.get_style_context ().add_class ("flat");
            none.clicked.connect (() => model.set_all (false));
            action_bar.pack_end (none);
            var all = new Gtk.Button.with_label (_("Select all"));
            all.get_style_context ().add_class ("flat");
            all.clicked.connect (() => model.set_all (true));
            action_bar.pack_end (all);
            Responsive.hide_when_narrow (none);
            Responsive.hide_when_narrow (all);
            bar_revealer = new Gtk.Revealer ();
            bar_revealer.transition_type = Gtk.RevealerTransitionType.SLIDE_UP;
            bar_revealer.add (action_bar);
            add (bar_revealer);
            host.settings.notes_changed.connect (() => { if (model != null && live) add_notes (); });
        }

        /* Shown at startup until the data is loaded. */
        public bool holding { get; private set; default = false; }

        public void show_loading (bool checking_too) {
            holding = true;
            if (checking_too) {
                set_checking (true);
                states.visible_child_name = "empty";
            } else {
                states.visible_child_name = "blank";
            }
            bar_revealer.reveal_child = false;
        }

        public void release () {
            if (!holding) return;
            holding = false;
            show_state ();
        }

        public signal void count_changed (int n);
        /* Pending updates of backends whose installs need a current system (eopkg), by backend id. */
        private HashTable<string, int> pending = new HashTable<string, int> (str_hash, str_equal);

        public int pending_for (string backend_id) {
            return pending.contains (backend_id) ? pending.lookup (backend_id) : 0;
        }

        /* The busy bar belongs to the window. This only changes the empty state. */
        public void set_checking (bool on) {
            checking = on;
            update_empty ();
        }

        /* The empty state: checking, or up to date with the time of the last check. */
        private void update_empty () {
            if (checking) {
                empty_icon.icon_name = "software-update-available-symbolic";
                empty_title.label = _("Checking for updates…");
                empty_sub.label = "";
                empty_sub.visible = false;
                check_again.visible = false;
                return;
            }
            empty_icon.icon_name = "emblem-ok-symbolic";
            empty_title.label = _("Everything is up to date");
            var last = host.settings.last_check;
            empty_sub.label = last > 0 ? _("Last checked %s.").printf (Format.when (new DateTime.from_unix_local (last)))
                                       : _("Not checked online yet.");
            empty_sub.visible = true;
            check_again.visible = true;
        }

        public async void reload () {
            var updates = yield host.registry.list_updates ();
            Snapshot.save (updates);
            show_updates (updates, true);
        }

        /* The last session's list, read-only until reload (). */
        public void show_snapshot (GenericArray<Package> updates) {
            show_updates (updates, false);
        }

        /* False while showing the last session's list. */
        private bool live = true;

        private void show_updates (GenericArray<Package> updates, bool live) {
            this.live = live;
            foreach (var c in groups_box.get_children ()) c.destroy ();
            cols = new RowColumns ();
            model = new UpdateModel (updates, host.registry.update_groups ());
            model.changed.connect (update_summary);

            foreach (var g in model.groups) groups_box.add (new UpdateSection (g, cols, host));
            groups_box.show_all ();
            if (live) add_notes ();

            count_changed (model.count ());
            pending.remove_all ();
            foreach (var g in model.groups) {
                var b = host.registry.get_backend (g.id);
                if (b != null && b.installs_need_current_system ()) pending.insert (g.id, (int) g.items.length);
            }
            show_state ();
        }

        private void show_state () {
            if (holding) return;
            if (model == null || model.groups.length == 0) {
                states.visible_child_name = "empty";
                update_empty ();
                bar_revealer.reveal_child = false;
                place_notes (empty_box);
            } else {
                states.visible_child_name = "list";
                place_notes (list_box);
                bar_revealer.reveal_child = true;
                update_summary ();
            }
        }

        /* The notes go above what the page shows: the list, or that there are no updates. */
        private void place_notes (Gtk.Box page) {
            if (notes_page != page) {
                if (notes_page != null) notes_page.remove (notes_box);
                notes_page = page;
                page.pack_start (notes_box, false, false, 0);
                page.reorder_child (notes_box, 0);
            }
            notes_box.show ();
        }

        private int notes_gen = 0;

        /* A card for each provider that is switched on and has something to say now, in the order they registered. */
        private void add_notes () {
            notes_gen++;
            foreach (var c in notes_box.get_children ()) c.destroy ();
            foreach (var n in host.registry.notes_providers ()) {
                if (!host.settings.notes_enabled (n.id)) continue;
                if (!model.wants_notes (n, host.registry)) continue;
                add_card.begin (n, new_place (), notes_gen);
            }
        }

        private Gtk.Box new_place () {
            var place = new TextBox ();
            notes_box.add (place);
            return place;
        }

        private async void add_card (NotesProvider provider, Gtk.Box place, int gen) {
            var notes = yield provider.fetch_notes ();
            if (gen != notes_gen || notes == null) return;   // the page was rebuilt, or there are none
            place.add (new NotesCard (notes));
            place.show_all ();
        }

        private void update_summary () {
            var sel = model.selected_packages ();
            uint64 size = 0;
            bool reboot = false, unknown = false, maximum = false;
            foreach (var p in sel) {
                size += p.download_size;
                reboot |= p.needs_reboot;
                unknown |= p.size_unknown;
                maximum |= p.size_is_maximum;
            }
            string text;
            if (sel.length == 0) {
                text = _("Nothing selected");
            } else {
                string sz;
                sz = Format.download_size (size, unknown, maximum);
                text = ngettext ("%d selected", "%d selected", model.selected_count ()).printf (model.selected_count ())
                       + " · " + sz + (reboot ? " · " + _("restart needed") : "");
            }
            summary.label = text;
            update_button.sensitive = live && sel.length > 0;
            update_button.label = model.all_selected () ? _("Update All") : _("Update");
        }

        /* Notes from the network come after the page is drawn. True if they get the height they need. */
        public async bool smoke_late_notes () {
            notes_gen++;
            // A new box, as GTK decides at the first measuring.
            notes_page.remove (notes_box);
            notes_page = null;
            notes_box = new TextBox ();
            place_notes (list_box);
            var place = new_place ();
            Timeout.add (300, smoke_late_notes.callback); yield;
            var n = new Notes ();
            n.title = "Late";
            n.excerpt = string.nfill (60, 'x').replace ("x", "wrapped text ");
            var card = new NotesCard (n);
            place.add (card);
            place.show_all ();
            Timeout.add (300, smoke_late_notes.callback); yield;
            int needs, nat;
            card.get_preferred_height_for_width (card.get_allocated_width (), out needs, out nat);
            bool fits = card.get_mapped () && notes_box.get_allocated_height () >= needs;
            add_notes ();
            return fits;
        }

        public PackageAction[] smoke_actions () {
            PackageAction[] acts = {};
            foreach (var p in model.selected_packages ()) acts += new PackageAction (ActionKind.UPGRADE, p.pkg_ref);
            return acts;
        }

        private void on_update () {
            PackageAction[] acts = {};
            foreach (var p in model.selected_packages ()) acts += new PackageAction (ActionKind.UPGRADE, p.pkg_ref);
            host.apply.begin (acts, Operation.UPDATE);
        }
    }

    /* One source with a header and its rows. All-or-nothing groups have no row checkboxes. */
    public class UpdateSection : Gtk.Box {
        private UpdateGroup group;
        private Gtk.CheckButton check;
        private bool syncing = false;

        public UpdateSection (UpdateGroup g, RowColumns cols, PageHost host) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            group = g;

            var head = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            head.get_style_context ().add_class ("sm-section");
            // A plain arrow, since some themes draw a circle around focused flat buttons.
            var arrow = new Gtk.Image.from_icon_name ("pan-down-symbolic", Gtk.IconSize.BUTTON);
            var arrow_box = new Gtk.EventBox ();
            arrow_box.add (arrow);
            arrow_box.tooltip_text = _("Show or hide");
            arrow_box.valign = Gtk.Align.CENTER;
            head.add (arrow_box);
            check = new Gtk.CheckButton ();
            check.valign = Gtk.Align.CENTER;
            check.tooltip_text = g.all_or_none ? _("Update all %s packages").printf (g.title) : _("Select all in %s").printf (g.title);
            check.toggled.connect (() => {
                if (syncing) return;
                g.set_all (check.inconsistent ? true : check.active);
            });
            head.add (check);
            g.changed.connect (sync_check);
            sync_check ();
            var title = new Gtk.Label (g.title);
            title.get_style_context ().add_class ("sm-section-title");
            var title_box = new Gtk.EventBox ();
            title_box.add (title);
            head.add (title_box);
            var totals = Util.dim_label (totals_text (g));
            totals.hexpand = true;
            totals.xalign = 1;
            totals.ellipsize = Pango.EllipsizeMode.START;   // keeps the size readable
            totals.tooltip_text = totals.label;
            totals.ellipsize = Pango.EllipsizeMode.END;
            head.add (totals);
            add (head);

            var body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            if (g.subtitle != "") title_box.tooltip_text = g.subtitle;
            body.margin_top = 4;
            var lb = Util.framed_list ();
            lb.row_activated.connect ((row) => {
                var r = row as UpdateRow;
                if (r != null && r.package != null) host.show_details.begin (r.package);
            });

            foreach (var p in g.items) lb.add (new UpdateRow (p, g, cols));
            var loose = g.unclaimed_companions ();
            if (loose.length > 0) lb.add (new UpdateRow.companions (loose, g, cols));

            // Long lists show the first rows and "Show all".
            Gtk.ListBoxRow? more = null;
            if (g.items.length > PREVIEW) {
                more = new Gtk.ListBoxRow ();
                more_label = new Gtk.Label ("");
                more_label.margin = 10;
                more_label.get_style_context ().add_class ("sm-more");
                more.add (more_label);
                lb.add (more);
                lb.set_filter_func ((row) => {
                    if (expanded || row == more) return true;
                    var r = row as UpdateRow;
                    return r == null || r.package == null || row.get_index () < PREVIEW;
                });
                update_more_label ();
            }
            lb.row_activated.connect ((row) => {
                if (row != more) return;
                expanded = !expanded;
                update_more_label ();
                lb.invalidate_filter ();
            });
            body.add (lb);

            var rev = new Gtk.Revealer ();
            rev.add (body);
            rev.reveal_child = true;
            rev.margin_bottom = 6;
            add (rev);
            var toggle = new Gtk.GestureMultiPress (arrow_box);
            toggle.released.connect (() => rev.reveal_child = !rev.reveal_child);
            var toggle2 = new Gtk.GestureMultiPress (title_box);
            toggle2.released.connect (() => rev.reveal_child = !rev.reveal_child);
            gestures = { toggle, toggle2 };
            rev.notify["reveal-child"].connect (() =>
                arrow.icon_name = rev.reveal_child ? "pan-down-symbolic" : "pan-end-symbolic");
        }

        const int PREVIEW = 6;
        private bool expanded = false;
        private Gtk.Label? more_label = null;
        private Gtk.Gesture[] gestures;   // GTK3 widgets don't own their gestures

        private void update_more_label () {
            if (more_label == null) return;
            if (expanded) more_label.label = _("Show fewer");
            else more_label.label = ngettext ("Show all %d update", "Show all %d updates", group.items.length).printf (group.items.length);
        }

        private void sync_check () {
            syncing = true;
            var st = group.state ();
            check.inconsistent = st == CheckState.SOME;
            check.active = st == CheckState.ALL;
            syncing = false;
        }

        private static string totals_text (UpdateGroup g) {
            int sec = 0;
            bool reboot = false, maximum = false;
            uint64 size = 0;
            foreach (var p in g.items) {
                if (p.is_security) sec++;
                reboot |= p.needs_reboot;
                maximum |= p.size_is_maximum;
                size += p.download_size;
            }
            string[] parts = { ngettext ("%d update", "%d updates", g.count ()).printf (g.count ()) };
            if (sec > 0) parts += ngettext ("%d security", "%d security", sec).printf (sec);
            if (reboot) parts += _("restart needed");
            if (size > 0) parts += Format.download_size (size, false, maximum);
            return string.joinv (" · ", parts);
        }
    }

    /* One update, or the Flatpak runtimes that no listed app uses. */
    public class UpdateRow : Gtk.ListBoxRow {
        public Package? package = null;
        private Gtk.Box badge_wrap;

        public UpdateRow (Package p, UpdateGroup g, RowColumns cols) {
            package = p;
            string? extra = null;
            var rts = g.companions_for (p);
            if (rts.length > 0) {
                string[] names = {};
                foreach (var r in rts) names += Format.runtime_label (r);
                extra = _("Also updates %s").printf (string.joinv (", ", names));
            }
            build (p.name, p.summary, extra, Util.package_icon (p, 32), cols,
                   Format.version_change (p),
                   p.download_size > 0 ? Format.size ((int64) p.download_size) : null,
                   g, p);
            var badges = RowColumns.inner (badge_wrap);
            if (p.is_security) badges.add (Util.badge (_("security"), "problem"));
            if (p.needs_reboot) badges.add (Util.badge (_("restart"), "reboot"));
        }

        public UpdateRow.companions (GenericArray<Package> runtimes, UpdateGroup g, RowColumns cols) {
            string[] names = {};
            foreach (var p in runtimes) names += Format.runtime_label (p);
            var icon = new Gtk.Image.from_icon_name ("application-x-addon-symbolic", Gtk.IconSize.DND);
            icon.pixel_size = 28;
            icon.get_style_context ().add_class ("dim-label");
            build (_("Runtimes and extensions"), string.joinv (", ", names),
                   g.items.length > 0 ? _("Updated together with the apps") : null, icon, cols, "", null, g, null);
            tooltip_text = string.joinv ("\n", names);
            activatable = false;
        }

        private void build (string title, string subtitle, string? extra, Gtk.Widget icon, RowColumns cols,
                            string version, string? size, UpdateGroup g, Package? p) {
            activatable = p != null;
            var box = Util.row_box ();

            // Checkboxes only where items can be picked one by one.
            if (p != null && !g.all_or_none) {
                var check = new Gtk.CheckButton ();
                check.valign = Gtk.Align.CENTER;
                check.active = g.is_selected (p);
                check.toggled.connect (() => g.set_selected (p, check.active));
                g.changed.connect (() => { if (check.active != g.is_selected (p)) check.active = g.is_selected (p); });
                box.add (check);
            }
            box.add (icon);
            Responsive.hide_when_compact (icon);

            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text.hexpand = true;
            var name = new Gtk.Label (title);
            name.xalign = 0;
            name.ellipsize = Pango.EllipsizeMode.END;
            name.width_chars = 10;   // other columns are hidden first
            name.get_style_context ().add_class ("sm-pkg-name");
            text.add (name);
            var sum = Util.dim_label (subtitle);
            sum.ellipsize = Pango.EllipsizeMode.END;
            text.add (sum);
            if (extra != null) {
                var e = Util.dim_label (extra);
                e.ellipsize = Pango.EllipsizeMode.END;
                e.get_style_context ().add_class ("sm-small");
                text.add (e);
            }
            box.add (text);

            badge_wrap = cols.badge_box ();
            box.add (badge_wrap);
            box.add (cols.version_label (version, size));
            add (box);
        }
    }
}

namespace SolSM.App {
    /* Update notes: an excerpt that expands, and a link. */
    public class NotesCard : Gtk.Box {
        private bool expanded = false;

        public NotesCard (Notes n) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            var frame = new Gtk.Frame (null);
            frame.get_style_context ().add_class ("sm-list");
            frame.margin_top = 10;
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            box.margin = 12;
            var icon = new Gtk.Image.from_icon_name ("dialog-information-symbolic", Gtk.IconSize.DND);
            icon.valign = Gtk.Align.START;
            box.add (icon);
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            text.hexpand = true;
            var t = new Gtk.Label (n.title);
            t.xalign = 0;
            t.get_style_context ().add_class ("sm-pkg-name");
            text.add (t);
            var body = Util.dim_label ("");
            body.xalign = 0;
            body.wrap = true;
            body.selectable = true;
            // Markup when Pango accepts it, plain text otherwise.
            bool rich = valid_markup (n.markup) && valid_markup (n.excerpt_markup);
            string short_text = rich ? n.excerpt_markup : n.excerpt;
            string long_text = rich ? n.markup : n.full_text;
            set_body (body, short_text, rich);
            text.add (body);

            var links = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 18);
            // The whole post, collapsed to the first lines.
            bool more = long_text != "" && long_text.length > short_text.length + 10;
            if (more) {
                var toggle = new Gtk.Label (null);
                toggle.set_markup ("<a href=\"more\">%s</a>".printf (_("Show more")));
                toggle.activate_link.connect (() => {
                    expanded = !expanded;
                    set_body (body, expanded ? long_text : short_text, rich);
                    toggle.set_markup ("<a href=\"more\">%s</a>".printf (expanded ? _("Show less") : _("Show more")));
                    return true;
                });
                links.add (toggle);
            }
            foreach (var l in n.links) {
                var link = new Gtk.Label (null);
                link.set_markup ("<a href=\"%s\">%s</a>".printf (Markup.escape_text (l.url), Markup.escape_text (l.label)));
                link.tooltip_text = l.url;
                links.add (link);
            }
            text.add (links);
            box.add (text);
            frame.add (box);
            add (frame);
        }

        private static Regex? link_re = null;

        /* Links are GtkLabel's own addition, so Pango checks the rest. */
        private static bool valid_markup (string m) {
            if (m == "") return false;
            try {
                if (link_re == null) link_re = new Regex ("</?a\\b[^>]*>");
                var plain = link_re.replace (m, -1, 0, "");
                return Pango.parse_markup (plain, -1, 0, null, null, null);
            } catch (Error e) { return false; }
        }

        private static void set_body (Gtk.Label l, string s, bool rich) {
            if (rich) l.set_markup (s);
            else l.label = s;
        }
    }
}
