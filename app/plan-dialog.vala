/* Shows what a change will do before it runs. */
namespace SolSM.App {

    public class PlanDialog : Gtk.Dialog {
        /* Unneeded dependencies selected for removal. */
        private GenericArray<Package> unneeded = new GenericArray<Package> ();
        private HashTable<Package, Gtk.CheckButton> unneeded_checks =
            new HashTable<Package, Gtk.CheckButton> (direct_hash, direct_equal);

        /* Packages found out only when running it. */
        private GenericSet<string> late = new GenericSet<string> (str_hash, str_equal);

        public GenericArray<Package> chosen_unneeded () {
            var r = new GenericArray<Package> ();
            foreach (var p in unneeded) if (unneeded_checks.lookup (p).active) r.add (p);
            return r;
        }

        public PlanDialog (Gtk.Window parent, Plan[] plans, Operation op) {
            Object (transient_for: parent, modal: true, use_header_bar: 1,
                    title: op.verb (), default_width: 480, default_height: 420);

            var cancel = add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
            var ok = add_button (op.verb (), Gtk.ResponseType.ACCEPT);
            ok.get_style_context ().add_class (op.destructive () ? "destructive-action" : "suggested-action");
            set_default_response (Gtk.ResponseType.ACCEPT);
            cancel.grab_focus ();

            var install = new GenericArray<Package> ();
            var upgrade = new GenericArray<Package> ();
            var remove = new GenericArray<Package> ();
            var requested = new GenericSet<string> (str_hash, str_equal);
            uint64 download = 0;
            int64 disk = 0;
            bool reboot = false;
            string[] notes = {};
            string[] also = {};
            foreach (var p in plans) {
                foreach (var x in p.to_install) install.add (x);
                foreach (var x in p.to_upgrade) upgrade.add (x);
                foreach (var x in p.to_remove) remove.add (x);
                foreach (var x in p.unneeded) unneeded.add (x);
                foreach (var a in p.requested) requested.add (a.pkg_ref.to_string ());
                download += p.download_size;
                disk += p.disk_delta;
                reboot |= p.needs_reboot;
                foreach (var w in p.warnings) {
                    if (w.kind == WarningKind.ALSO_NEEDED) {
                        also += Format.warning (w);
                        foreach (var n in w.args) late.add (n);
                    } else {
                        notes += Format.warning (w);
                    }
                }
            }

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            box.margin = 18;

            foreach (var text in also) {
                var l = new Gtk.Label (text);
                l.wrap = true;
                l.xalign = 0;
                l.width_chars = 20;
                l.max_width_chars = 60;
                l.margin_bottom = 6;
                l.get_style_context ().add_class ("error");
                box.add (l);
            }

            // Totals first.
            var totals = new Gtk.Grid ();
            totals.column_spacing = 18;
            totals.row_spacing = 4;
            int row = 0;
            bool unknown = false, maximum = false;
            foreach (var p in plans) { unknown |= p.download_size_unknown; maximum |= p.download_size_is_maximum; }
            var dl_text = Format.download_total (download, unknown, maximum);
            add_total (totals, row++, _("Download"), dl_text);
            add_total (totals, row++, _("Disk space"), disk == 0 ? _("No change") : (disk > 0 ? "+" : "") + Format.size (disk));
            box.add (totals);

            if (reboot) {
                var r = new Gtk.Label (_("A restart will be needed afterwards."));
                r.xalign = 0;
                r.margin_top = 6;
                r.get_style_context ().add_class ("sm-badge");
                r.get_style_context ().add_class ("reboot");
                r.halign = Gtk.Align.START;
                box.add (r);
            }

            int battery = Power.low_battery ();
            if (battery >= 0) {
                var l = new Gtk.Label (_("On battery with %d %% left. Losing power during a change can damage the system: plug in first.").printf (battery));
                l.wrap = true;
                l.xalign = 0;
                l.margin_top = 8;
                l.get_style_context ().add_class ("error");
                box.add (l);
            }

            // Check free space on / against downloads and growth.
            int64 needed = (int64) download + int64.max (disk, 0);
            int64 free = Util.free_bytes ("/");
            if (free >= 0 && needed > free) {
                var w = new Gtk.Label (_("Not enough space: needs about %s, %s free.").printf (
                    Format.size (needed), Format.size (free)));
                w.wrap = true;
                w.xalign = 0;
                w.margin_top = 8;
                w.get_style_context ().add_class ("error");
                box.add (w);
                ok.sensitive = false;
            }

            add_section (box, _("Will be removed"), remove, requested, true);
            add_unneeded (box);
            add_section (box, _("Will be updated"), upgrade, requested, false);
            add_section (box, _("Will be installed"), install, requested, false);

            foreach (var n in notes) {
                var l = Util.dim_label (n);
                l.wrap = true;
                l.xalign = 0;
                l.width_chars = 20;
                l.max_width_chars = 60;
                l.margin_top = 6;
                box.add (l);
            }

            var sw = Util.vscroll (box);
            ((Gtk.Box) GtkCompat.dialog_content (this)).add (sw);
            GtkCompat.dialog_content (this).show_all ();
        }

        /* Dependencies nothing else needs. Selected if they were installed as dependencies. */
        private void add_unneeded (Gtk.Box box) {
            if (unneeded.length == 0) return;
            uint64 bytes = 0;
            foreach (var p in unneeded) bytes += p.installed_size;
            var h = new Gtk.Label (_("No longer needed (%u, %s)").printf (unneeded.length, Format.size ((int64) bytes)));
            h.xalign = 0;
            h.margin_top = 12;
            h.get_style_context ().add_class ("sm-pkg-name");
            box.add (h);
            var hint = Util.dim_label (_("Nothing else uses these. Selected ones are removed too."));
            hint.xalign = 0;
            hint.wrap = true;
            box.add (hint);
            foreach (var p in unneeded) {
                var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var check = new Gtk.CheckButton ();
                check.active = p.is_auto_installed;
                unneeded_checks.insert (p, check);
                line.add (check);
                line.add (Util.package_icon (p, 16));
                var n = new Gtk.Label (p.name);
                n.xalign = 0;
                n.ellipsize = Pango.EllipsizeMode.END;
                n.tooltip_text = p.name;
                line.add (n);
                var v = Util.dim_label (p.installed_size > 0 ? Format.size ((int64) p.installed_size) : "");
                v.hexpand = true;
                v.xalign = 1;
                line.add (v);
                if (!p.is_auto_installed) {
                    var b = Util.badge (_("installed manually"));
                    b.tooltip_text = _("Installed manually, so not selected");
                    line.add (b);
                }
                box.add (line);
            }
        }

        private void add_total (Gtk.Grid g, int row, string label, string value) {
            g.attach (Util.dim_label (label), 0, row);
            var v = new Gtk.Label (value);
            v.xalign = 0;
            v.get_style_context ().add_class ("sm-pkg-name");
            g.attach (v, 1, row);
        }

        private void add_section (Gtk.Box box, string heading, GenericArray<Package> pkgs,
                                  GenericSet<string> requested, bool warn) {
            if (pkgs.length == 0) return;
            var h = new Gtk.Label ("%s (%u)".printf (heading, pkgs.length));
            h.xalign = 0;
            h.margin_top = 12;
            h.get_style_context ().add_class ("sm-pkg-name");
            if (warn) h.get_style_context ().add_class ("error");
            box.add (h);
            foreach (var p in pkgs) {
                var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                line.add (Util.package_icon (p, 16));
                var n = new Gtk.Label (p.name);
                n.xalign = 0;
                n.ellipsize = Pango.EllipsizeMode.END;
                n.tooltip_text = p.name;
                line.add (n);
                string ver = p.available_version ?? p.installed_version ?? "";
                if (p.installed_version != null && p.available_version != null
                    && (p.installed_version != p.available_version || p.installed_release != p.available_release))
                    ver = Format.version_change (p);
                var v = Util.dim_label (ver);
                v.hexpand = true;
                v.xalign = 0;
                v.ellipsize = Pango.EllipsizeMode.END;
                line.add (v);
                // Why it's here if it wasn't asked for.
                if (late.contains (p.name)) line.add (Util.badge (_("also needed")));
                else if (warn && p.is_obsolete && !requested.contains (p.pkg_ref.to_string ())) line.add (Util.badge (_("obsolete")));
                else if (!requested.contains (p.pkg_ref.to_string ())) line.add (Util.badge (warn ? _("depends on it") : _("dependency")));
                box.add (line);
            }
        }
    }
}
