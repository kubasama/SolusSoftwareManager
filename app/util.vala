namespace SolusSM.App.Util {

    /* The installed app's menu entry, if it has one, so it can be opened. */
    public GLib.DesktopAppInfo? launcher (Package p) {
        if (p.launchable == null || p.state == PackageState.AVAILABLE) return null;
        var app = new GLib.DesktopAppInfo (p.launchable);
        return app != null && app.should_show () ? app : null;
    }

    /* Starts it as the desktop would. */
    public void open_app (GLib.DesktopAppInfo app, Gtk.Widget from) {
        try {
            app.launch (null, from.get_display ().get_app_launch_context ());
        } catch (Error e) {
            warning ("couldn't open %s: %s", app.get_id (), e.message);
        }
    }


    /* The icon theme's software icon. The bundled one is only used if a theme lacks it. */
    public const string APP_ICON = "system-software-install";

    public string app_icon_name () {
        return Gtk.IconTheme.get_default ().has_icon (APP_ICON) ? APP_ICON : "org.solus_sm.SoftwareManager";
    }

    /* The theme's icon named like the package, or a generic one. */
    public string icon_for (Package p) {
        var theme = Gtk.IconTheme.get_default ();
        string[] candidates = { p.icon_name ?? "", p.appstream_id ?? "", p.name, p.name.replace ("-stable", "") };
        foreach (var c in candidates) {
            if (c != "" && theme.has_icon (c)) return c;
        }
        return "package-x-generic";
    }

    /* Decoded icon files by "size:path". Emptied when it gets this big. */
    private HashTable<string, Gdk.Pixbuf>? icon_cache = null;
    private const uint ICON_CACHE_MAX = 1000;

    /* A themed icon at first. The AppStream icon file replaces it once read, so rows never wait on disk. */
    public Gtk.Image package_icon (Package p, int size) {
        var img = new Gtk.Image ();
        set_package_icon (img, p, size);
        return img;
    }

    /* Shows a package's icon in an image, also one reused for another package. */
    public void set_package_icon (Gtk.Image img, Package p, int size) {
        var path = p.icon_path;
        var key = path != null ? "%d:%s".printf (size, path) : "";
        img.set_data<string> ("icon-key", key);
        var hit = key != "" && icon_cache != null ? icon_cache.lookup (key) : null;
        if (hit != null) {
            img.pixbuf = hit;
            return;
        }
        img.set_from_icon_name (icon_for (p), Gtk.IconSize.DND);
        img.pixel_size = size;
        if (path == null) return;
        if (icon_cache == null) icon_cache = new HashTable<string, Gdk.Pixbuf> (str_hash, str_equal);
        load_icon.begin (img, path, size, key);
    }

    /* Reads and scales the file off the main loop. A missing file keeps the themed icon. */
    private async void load_icon (Gtk.Image img, string path, int size, string key) {
        try {
            var stream = yield File.new_for_path (path).read_async (Priority.LOW);
            var pb = yield new Gdk.Pixbuf.from_stream_at_scale_async (stream, size, size, true);
            if (icon_cache.size () >= ICON_CACHE_MAX) icon_cache.remove_all ();
            icon_cache.insert (key, pb);
            // The image may show another package by now.
            if (img.get_data<string> ("icon-key") == key) img.pixbuf = pb;
        } catch (Error e) { }
    }

    /* What the origin badge says when hovered: the backend's detail, or that it is installed from here. */
    private string? badge_tip (Package p) {
        if (p.origin_detail != null) {
            return p.state != PackageState.AVAILABLE ? _("Installed from %s").printf (p.origin_detail) : p.origin_detail;
        }
        return p.state != PackageState.AVAILABLE ? _("Installed from here") : null;
    }

    /* Origin badge in its kind's color, with a check mark if installed. */
    public Gtk.Widget source_badge (Package p) {
        string css = "src-" + SourceKinds.of (p);
        string text = Format.origin_label (p);
        if (p.state != PackageState.AVAILABLE) text = "✓ " + text;
        var b = badge (text, css);
        b.tooltip_text = badge_tip (p);
        return b;
    }

    /* The distribution's own package manager, null if none is registered. */
    public Backend? system_backend (BackendRegistry registry) {
        foreach (var b in registry.get_backends (true)) if (b.source == SourceKind.SYSTEM) return b;
        return null;
    }

    /* "Solus repository", "Ubuntu repository": the system backend names it. */
    public string repository_title (BackendRegistry registry) {
        var b = system_backend (registry);
        return b != null ? b.repository_title () : _("Software repository");
    }

    /* Placeholder of the Browse search box. */
    public string search_hint (BackendRegistry registry) {
        var b = system_backend (registry);
        var hint = b != null ? b.search_hint () : "";
        return hint != "" ? hint : _("Search software");
    }

    /* Free bytes on the filesystem of path, -1 if unknown. */
    public int64 free_bytes (string path) {
        try {
            var info = File.new_for_path (path).query_filesystem_info (FileAttribute.FILESYSTEM_FREE);
            return (int64) info.get_attribute_uint64 (FileAttribute.FILESYSTEM_FREE);
        } catch (Error e) {
            return -1;
        }
    }

    /* Makes a combo as wide as its widest entry, so changing it doesn't move other widgets. */
    public void steady_width (Gtk.ComboBoxText combo) {
        var model = combo.model;
        Gtk.TreeIter it;
        int widest = 0;
        if (model.get_iter_first (out it)) {
            do {
                string text;
                model.get (it, 0, out text);
                var probe = new Gtk.Label (text);
                int min, nat;
                probe.get_preferred_width (out min, out nat);
                widest = int.max (widest, nat);
            } while (model.iter_next (ref it));
        }
        // Label, arrow and padding.
        combo.width_request = widest + 52;
    }

    public Gtk.Label dim_label (string text) {
        var l = new Gtk.Label (text);
        l.get_style_context ().add_class ("dim-label");
        l.xalign = 0;
        return l;
    }

    public Gtk.Widget badge (string text, string css_class = "") {
        var l = new Gtk.Label (text);
        var ctx = l.get_style_context ();
        ctx.add_class ("sm-badge");
        if (css_class != "") ctx.add_class (css_class);
        l.valign = Gtk.Align.CENTER;
        l.set_data<string> ("badge-class", css_class);
        return l;
    }

    /* A badge to show: its text, style class and tooltip. */
    public struct BadgeSpec {
        public string text;
        public string css;
        public string? tip;
    }

    /*
     * Shows these badges in a box, reusing the labels already there, so a
     * reused row doesn't make new widgets.
     */
    public void set_badges (Gtk.Box box, BadgeSpec[] all) {
        BadgeSpec[] specs = {};   // a badge without text would be an empty pill
        foreach (var sp in all) if (sp.text != "") specs += sp;
        var have = box.get_children ();
        int k = 0;
        foreach (var w in have) {
            if (k >= specs.length) { w.destroy (); continue; }
            var l = (Gtk.Label) w;
            var spec = specs[k++];
            if (l.label != spec.text) l.label = spec.text;
            var old = l.get_data<string> ("badge-class") ?? "";
            if (old != spec.css) {
                var ctx = l.get_style_context ();
                if (old != "") ctx.remove_class (old);
                if (spec.css != "") ctx.add_class (spec.css);
                l.set_data<string> ("badge-class", spec.css);
            }
            l.tooltip_text = spec.tip;
            l.visible = true;
        }
        for (; k < specs.length; k++) {
            var b = badge (specs[k].text, specs[k].css);
            b.tooltip_text = specs[k].tip;
            box.add (b);
            b.show ();
        }
    }

    /* The source badge of a package as a BadgeSpec. */
    public BadgeSpec source_badge_spec (Package p) {
        string text = Format.origin_label (p);
        bool installed = p.state != PackageState.AVAILABLE;
        return { installed ? "✓ " + text : text, "src-" + SourceKinds.of (p), badge_tip (p) };
    }

    /* Reports on stderr if more than half a second passed since t0 (get_monotonic_time). */
    /* Shows dlg and waits for its answer. */
    public async int run_dialog (Gtk.Dialog dlg) {
        int response = Gtk.ResponseType.CANCEL;
        dlg.response.connect ((r) => { response = r; run_dialog.callback (); });
        dlg.show ();
        yield;
        return response;
    }

    /* A question over `parent` with Cancel and `answer`; true if answered. */
    public async bool ask (Gtk.Window parent, Gtk.MessageType type, string title, string body,
                           string answer, bool destructive) {
        var dlg = new Gtk.MessageDialog (parent, Gtk.DialogFlags.MODAL, type, Gtk.ButtonsType.NONE, "%s", title);
        dlg.secondary_text = body;
        dlg.add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        dlg.add_button (answer, Gtk.ResponseType.ACCEPT).get_style_context ()
           .add_class (destructive ? "destructive-action" : "suggested-action");
        var r = yield run_dialog (dlg);
        dlg.destroy ();
        return r == Gtk.ResponseType.ACCEPT;
    }

    /* The horizontal box inside a list row: 12 px at the sides, `vertical` above and below. */
    public Gtk.Box row_box (int vertical = 10) {
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        box.margin = vertical;
        box.margin_start = box.margin_end = 12;
        return box;
    }

    /* Scrolls `child` vertically only, filling the height. */
    public Gtk.ScrolledWindow vscroll (Gtk.Widget child) {
        var sw = new Gtk.ScrolledWindow (null, null);
        sw.hscrollbar_policy = Gtk.PolicyType.NEVER;
        sw.vexpand = true;
        sw.add (child);
        return sw;
    }

    public delegate void MoveFunc (int by);

    /* Linked up and down buttons for an item at index i of n. */
    public Gtk.Box move_buttons (int i, int n, owned MoveFunc move) {
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        box.get_style_context ().add_class ("linked");
        box.valign = Gtk.Align.CENTER;
        var up = new Gtk.Button.from_icon_name ("go-up-symbolic", Gtk.IconSize.BUTTON);
        up.tooltip_text = _("Move up");
        up.sensitive = i > 0;
        var down = new Gtk.Button.from_icon_name ("go-down-symbolic", Gtk.IconSize.BUTTON);
        down.tooltip_text = _("Move down");
        down.sensitive = i < n - 1;
        // One closure owns the callback; both buttons use it.
        MoveFunc f = (owned) move;
        up.clicked.connect (() => f (-1));
        down.clicked.connect (() => f (1));
        box.add (up);
        box.add (down);
        return box;
    }

    /* A framed list without selection, rows split by lines unless `separators` is false. */
    public Gtk.ListBox framed_list (bool separators = true) {
        var lb = new Gtk.ListBox ();
        lb.selection_mode = Gtk.SelectionMode.NONE;
        lb.get_style_context ().add_class ("frame");
        lb.get_style_context ().add_class ("sm-list");
        if (separators) lb.set_header_func ((row, before) => {
            if (before != null && row.get_header () == null) row.set_header (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
        });
        return lb;
    }

    public void report_slow (string what, int64 t0) {
        var ms = (get_monotonic_time () - t0) / 1000;
        if (ms > 500) message ("slow: %s took %" + int64.FORMAT + " ms", what, ms);
    }

    public Gtk.Widget status_page (string icon, string title, string? subtitle, Gtk.Widget? extra = null) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
        box.valign = Gtk.Align.CENTER;
        box.halign = Gtk.Align.CENTER;
        var img = new Gtk.Image.from_icon_name (icon, Gtk.IconSize.DIALOG);
        img.pixel_size = 96;
        img.get_style_context ().add_class ("dim-label");
        box.add (img);
        var t = new Gtk.Label (title);
        t.get_style_context ().add_class ("sm-title");
        box.add (t);
        if (subtitle != null) {
            var s = new Gtk.Label (subtitle);
            s.get_style_context ().add_class ("dim-label");
            s.justify = Gtk.Justification.CENTER;
            s.wrap = true;
            s.max_width_chars = 50;
            box.add (s);
        }
        if (extra != null) box.add (extra);
        box.show_all ();
        return box;
    }


}
