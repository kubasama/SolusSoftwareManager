/* The details page of one package. */
namespace SolSM.App {

    public class DetailsView : Gtk.Box {
        private unowned PageHost host;
        private Gtk.Box content;
        private Cancellable? loading = null;

        public DetailsView (PageHost host) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.host = host;
            content = new Gtk.Box (Gtk.Orientation.VERTICAL, 18);
            content.margin = 24;
            var sw = Util.vscroll (new Clamp (content));
            add (sw);
        }

        /* The package shown, so it can be reloaded after an install or removal. */
        public Package? shown_package { get; private set; default = null; }

        public void show_package (Package p, PackageDetails d, AppGroup group) {
            shown_package = p;
            loading?.cancel ();
            loading = new Cancellable ();
            foreach (var c in content.get_children ()) c.destroy ();

            // Header: icon, name, summary, action.
            var head = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 18);
            head.add (Util.package_icon (p, 96));
            var titles = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            titles.valign = Gtk.Align.CENTER;
            titles.hexpand = true;
            var name = new Gtk.Label (group.display_name);
            name.xalign = 0;
            name.wrap = true;
            name.get_style_context ().add_class ("sm-title");
            titles.add (name);
            var sum = Util.dim_label (p.summary);
            sum.wrap = true;
            titles.add (sum);
            var meta = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            meta.margin_top = 4;
            if (group.members.length > 1) meta.add (source_picker (p, group));
            else meta.add (Util.source_badge (p));
            if (d.developer != null) meta.add (Util.dim_label (d.developer));
            titles.add (meta);
            head.add (titles);
            head.add (action_button (p));
            content.add (head);

            // Screenshots.
            if (d.screenshots.length > 0) content.add (new ScreenshotCarousel (d.screenshots, d.captions, loading));

            // Description.
            if (d.description != "") {
                var desc = new Gtk.Label (d.description);
                desc.xalign = 0;
                desc.wrap = true;
                desc.selectable = true;
                desc.max_width_chars = 100;
                content.add (desc);
            }

            // Facts.
            var grid = new Gtk.Grid ();
            grid.column_spacing = 24;
            grid.row_spacing = 6;
            int row = 0;
            add_fact (grid, ref row, _("Version"), version_text (p));
            if (p.installed_size > 0) add_fact (grid, ref row, _("Installed size"), Format.size ((int64) p.installed_size));
            if (p.download_size > 0 && p.state != PackageState.INSTALLED)
                add_fact (grid, ref row, _("Download size"), Format.size ((int64) p.download_size));
            add_fact (grid, ref row, _("Source"), p.origin ?? "");
            if (p.state != PackageState.AVAILABLE) {
                if (p.installed_at > 0) add_fact (grid, ref row, _("Installed"), Format.date (p.installed_at));
                // Updated on a later day than installed: otherwise it's the same event.
                if (p.updated_at > 0 && (p.installed_at == 0 || Format.date (p.updated_at) != Format.date (p.installed_at)))
                    add_fact (grid, ref row, _("Last updated"), Format.date (p.updated_at));
            }
            if (d.license != null && d.license != "") add_fact (grid, ref row, _("License"), d.license);
            foreach (var f in d.facts) add_fact (grid, ref row, Format.fact_label (f), Format.fact_value (f));
            if (d.homepage != null) {
                grid.attach (Util.dim_label (_("Website")), 0, row);
                // A label rather than a LinkButton, whose padding breaks the alignment.
                var link = new Gtk.Label (null);
                link.set_markup (web_link (d.homepage));
                link.xalign = 0;
                link.ellipsize = Pango.EllipsizeMode.MIDDLE;
                link.tooltip_text = d.homepage;
                grid.attach (link, 1, row++);
            }
            var info_title = new Gtk.Label (_("Details"));
            info_title.xalign = 0;
            info_title.get_style_context ().add_class ("sm-pkg-name");
            content.add (info_title);
            content.add (grid);
            content.show_all ();
        }

        /* Switches between the sources that have this app. */
        private Gtk.Widget source_picker (Package p, AppGroup group) {
            var combo = new Gtk.ComboBoxText ();
            int active = 0;
            for (int i = 0; i < group.members.length; i++) {
                var m = group.members[i];
                var v = m.installed_version ?? m.available_version ?? "";
                var label = Format.origin_label (m);
                if (v != "") label += " · " + v;
                if (m.state != PackageState.AVAILABLE) label = _("%s (installed)").printf (label);
                combo.append_text (label);
                if (PackageRef.equal (m.pkg_ref, p.pkg_ref)) active = i;
            }
            combo.active = active;
            combo.tooltip_text = _("This app is available from more than one source");
            combo.changed.connect (() => {
                var m = group.members[combo.active];
                if (!PackageRef.equal (m.pkg_ref, p.pkg_ref)) host.show_details.begin (m, group);
            });
            return combo;
        }

        private string version_text (Package p) {
            if (p.state == PackageState.UPDATABLE) return Format.version_change (p);
            // An opened file of an installed package.
            if (p.file_build == FileBuild.NEWER || p.file_build == FileBuild.OLDER)
                return Format.version_change (p);
            return p.installed_version ?? p.available_version ?? "";
        }

        private void add_fact (Gtk.Grid g, ref int row, string label, string value) {
            if (value == "") return;
            g.attach (Util.dim_label (label), 0, row);
            var v = new Gtk.Label (value);
            v.xalign = 0;
            v.wrap = true;
            v.selectable = true;
            v.hexpand = true;
            g.attach (v, 1, row++);
        }

        /*
         * The actions, in the order Open, Update, Remove (destructive last),
         * with a note below them when one of them can't be used.
         */
        private Gtk.Widget action_button (Package p) {
            var outer = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            outer.valign = Gtk.Align.CENTER;
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            box.halign = Gtk.Align.END;
            outer.add (box);
            string? note = null;
            string? note_tip = null;
            var owner = host.registry.get_backend (p.pkg_ref.backend_id);

            if (p.state == PackageState.AVAILABLE) {
                bool newer = p.file_build == FileBuild.NEWER;
                var b = new Gtk.Button.with_label (Format.install_label (p));
                b.get_style_context ().add_class ("suggested-action");
                b.clicked.connect (() => host.apply.begin ({ new PackageAction (ActionKind.INSTALL, p.pkg_ref) },
                                                           newer ? Operation.UPDATE : Operation.INSTALL));
                if (host.install_blocked (p)) {
                    // Installing now would pull in part of the pending updates.
                    b.sensitive = false;
                    note = _("Blocked by pending %s updates").printf (owner.short_name ());
                    note_tip = _("Installing now would apply only part of the pending updates.");
                }
                box.add (b);
            } else {
                add_open_button.begin (box, p);
                if (p.state == PackageState.UPDATABLE && p.update_group == null && owner.updates_all_or_nothing ()) {
                    // These can only be updated together, from the Updates page.
                    note = _("Updates with the rest of %s").printf (owner.short_name ());
                    note_tip = _("%s packages can only be updated together, from the Updates page.").printf (owner.short_name ());
                } else if (p.state == PackageState.UPDATABLE) {
                    var u = new Gtk.Button.with_label (_("Update"));
                    u.get_style_context ().add_class ("suggested-action");
                    u.clicked.connect (() => host.apply.begin ({ new PackageAction (ActionKind.UPGRADE, p.pkg_ref) }, Operation.UPDATE));
                    box.add (u);
                }
                if (owner != null && owner.can_remove ()) {   // firmware can't be removed
                    var r = new Gtk.Button.with_label (_("Remove"));
                    r.get_style_context ().add_class ("destructive-action");
                    r.clicked.connect (() => host.apply.begin ({ new PackageAction (ActionKind.REMOVE, p.pkg_ref) }, Operation.REMOVE));
                    if (p.removal_block != RemovalBlock.NONE) { r.sensitive = false; r.tooltip_text = Format.removal_blocked (p); }
                    box.add (r);
                }
            }
            if (note != null) {
                var l = Util.dim_label (note);
                l.xalign = 1;
                l.halign = Gtk.Align.END;
                l.get_style_context ().add_class ("sm-small");
                l.tooltip_text = note_tip;
                outer.add (l);
            }
            return outer;
        }

        /* Off the main loop, as GLib searches PATH, which may be on a slow disk. */
        private async void add_open_button (Gtk.Box box, Package p) {
            DesktopAppInfo? app = null;
            bool gone = false;
            box.destroy.connect (() => gone = true);
            try {
                app = yield Async.run<DesktopAppInfo?> (() => Util.launcher (p));
            } catch (Error e) {}   // it throws nothing
            if (app == null || gone) return;   // gone: another page is shown
            var o = new Gtk.Button.with_label (_("Open"));
            o.tooltip_text = _("Open %s").printf (app.get_display_name ());
            o.clicked.connect (() => Util.open_app (app, o));
            box.add (o);
            box.reorder_child (o, 0);
            o.show ();
        }
    }

    /* Screenshots, one at a time. Images load when needed. */
    public class ScreenshotCarousel : Gtk.Box {
        private Gtk.Stack stack;
        private Gtk.Label caption;
        private Gtk.Box dots;
        private string[] urls;
        private string[] captions;
        private bool[] loaded;
        private int index = 0;
        private Cancellable cancel;

        public ScreenshotCarousel (string[] urls, string[] captions, Cancellable cancel) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
            this.urls = urls;
            this.captions = captions;
            this.cancel = cancel;
            loaded = new bool[urls.length];

            stack = new Gtk.Stack ();
            stack.transition_type = Gtk.StackTransitionType.CROSSFADE;
            stack.height_request = 300;
            stack.vhomogeneous = false;
            for (int i = 0; i < urls.length; i++) {
                var spinner = new Gtk.Spinner ();
                spinner.start ();
                spinner.set_size_request (32, 32);
                spinner.halign = spinner.valign = Gtk.Align.CENTER;
                stack.add_named (spinner, i.to_string ());
            }

            var overlay = new Gtk.Overlay ();
            var frame = new Gtk.Frame (null);
            frame.add (stack);
            overlay.add (frame);
            if (urls.length > 1) {
                overlay.add_overlay (arrow ("go-previous-symbolic", Gtk.Align.START, -1));
                overlay.add_overlay (arrow ("go-next-symbolic", Gtk.Align.END, 1));
            }
            add (overlay);

            caption = Util.dim_label ("");
            caption.xalign = 0.5f;
            add (caption);
            dots = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            dots.halign = Gtk.Align.CENTER;
            if (urls.length > 1) add (dots);
            show_index (0);
        }

        private Gtk.Widget arrow (string icon, Gtk.Align side, int step) {
            var b = new Gtk.Button.from_icon_name (icon, Gtk.IconSize.LARGE_TOOLBAR);
            b.halign = side;
            b.valign = Gtk.Align.CENTER;
            b.margin = 12;
            b.get_style_context ().add_class ("circular");
            b.get_style_context ().add_class ("osd");
            b.clicked.connect (() => show_index ((index + step + urls.length) % urls.length));
            return b;
        }

        private void show_index (int i) {
            index = i;
            stack.visible_child_name = i.to_string ();
            caption.label = i < captions.length ? captions[i] : "";
            caption.visible = caption.label != "";
            foreach (var c in dots.get_children ()) c.destroy ();
            for (int k = 0; k < urls.length; k++) {
                var d = new Gtk.Label (k == i ? "●" : "○");
                d.get_style_context ().add_class ("dim-label");
                dots.add (d);
            }
            dots.show_all ();
            if (!loaded[i]) {
                loaded[i] = true;
                load.begin (i);
            }
            // Preload the next one.
            int next = (i + 1) % urls.length;
            if (!loaded[next]) { loaded[next] = true; load.begin (next); }
        }

        private async void load (int i) {
            var pb = yield Images.load (urls[i], 1600);
            if (cancel.is_cancelled ()) return;
            var old = stack.get_child_by_name (i.to_string ());
            Gtk.Widget w;
            if (pb != null) {
                w = new ScaledImage (pb);
            } else {
                w = Util.status_page ("image-missing-symbolic", _("Couldn't load the screenshot"), urls[i]);
            }
            w.show_all ();
            bool was_visible = stack.visible_child == old;
            old.destroy ();
            stack.add_named (w, i.to_string ());
            if (was_visible) stack.visible_child = w;
        }
    }
}
