/* The Firmware page: devices from every DeviceProvider, with their versions and updates. */
namespace SolusSM.App {

    public class FirmwarePage : Gtk.Box {
        private unowned PageHost host;
        private Gtk.ListBox devices;
        private Gtk.Label count;
        private uint gen = 0;

        public FirmwarePage (PageHost host) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.host = host;
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            box.margin = 18;

            count = Util.dim_label ("");
            count.xalign = 0;
            box.add (count);
            devices = new Gtk.ListBox ();
            devices.selection_mode = Gtk.SelectionMode.NONE;
            devices.get_style_context ().add_class ("frame");
            devices.get_style_context ().add_class ("sm-list");
            devices.set_header_func (separators);
            devices.row_activated.connect ((r) => {
                var p = r.get_data<Package> ("package");
                if (p != null) host.show_details.begin (p);
            });
            box.add (devices);

            var sw = Util.vscroll (new Clamp (box));
            add (sw);
        }

        private static void separators (Gtk.ListBoxRow row, Gtk.ListBoxRow? before) {
            if (before != null && row.get_header () == null) row.set_header (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
        }

        /* Whether any enabled backend provides devices. */
        public bool has_provider () {
            foreach (var b in host.registry.get_backends ()) if (b is DeviceProvider) return true;
            return false;
        }

        public async void reload () {
            uint my = ++gen;
            var devs = new GenericArray<Package> ();
            foreach (var b in host.registry.get_backends ()) {
                if (!(b is DeviceProvider)) continue;
                var dp = (DeviceProvider) b;
                try {
                    foreach (var d in yield dp.list_devices ()) devs.add (d);
                } catch (Error e) {
                    warning ("%s: devices: %s", b.id, e.message);
                }
            }
            if (my != gen) return;   // a newer reload started

            foreach (var c in devices.get_children ()) c.destroy ();
            int ups = 0;
            foreach (var p in devs) {
                if (p.state == PackageState.UPDATABLE) ups++;
                devices.add (device_row (p));
            }
            string text;
            if (devs.length == 0) text = _("No devices that can get firmware updates.");
            else text = ngettext ("%d device", "%d devices", devs.length).printf (devs.length);
            if (ups > 0) text += " · " + ngettext ("%d update", "%d updates", ups).printf (ups);
            count.label = text;
            devices.visible = devs.length > 0;

            devices.show_all ();
        }

        private Gtk.ListBoxRow device_row (Package p) {
            var row = new Gtk.ListBoxRow ();
            row.set_data<Package> ("package", p);
            var box = Util.row_box ();
            var icon = Util.package_icon (p, 32);
            box.add (icon);
            Responsive.hide_when_compact (icon);
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text.hexpand = true;
            text.valign = Gtk.Align.CENTER;
            var name = new Gtk.Label (p.name);
            name.xalign = 0;
            name.ellipsize = Pango.EllipsizeMode.END;
            name.width_chars = 10;
            name.get_style_context ().add_class ("sm-pkg-name");
            text.add (name);
            var sum = Util.dim_label (p.summary ?? "");
            sum.ellipsize = Pango.EllipsizeMode.END;
            text.add (sum);
            box.add (text);

            if (p.state == PackageState.UPDATABLE) {
                var v = Util.dim_label (Format.version_change (p));
                v.ellipsize = Pango.EllipsizeMode.END;
                v.max_width_chars = 24;
                box.add (v);
                Responsive.hide_when_narrow (v);
                var b = new Gtk.Button.with_label (_("Update"));
                b.get_style_context ().add_class ("suggested-action");
                b.valign = Gtk.Align.CENTER;
                if (p.needs_reboot) b.tooltip_text = _("Applied on the next restart");
                b.clicked.connect (() => host.apply.begin ({ new PackageAction (ActionKind.UPGRADE, p.pkg_ref) }, Operation.UPDATE));
                box.add (b);
            } else {
                var v = Util.dim_label (p.installed_version ?? "");
                v.ellipsize = Pango.EllipsizeMode.END;
                v.max_width_chars = 16;
                v.tooltip_text = _("Up to date");
                box.add (v);
            }
            row.add (box);
            return row;
        }
    }
}
