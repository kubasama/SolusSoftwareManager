namespace SolSM.App {


    /* A source in the Sources dialog; clicking opens its editor below it. */
    public class SourceRow : Gtk.ListBoxRow {
        public Gtk.Revealer? editor = null;
        public Gtk.Image? arrow = null;

        public void set_open (bool open) {
            if (editor == null) return;
            editor.reveal_child = open;
            if (arrow != null) arrow.icon_name = open ? "pan-down-symbolic" : "pan-end-symbolic";
        }
    }

    /* The repositories and remotes of every backend. eopkg changes go through the helper. */
    public class SourcesDialog : Gtk.Dialog {
        private unowned PageHost win;
        private Gtk.Box lists;
        private Gtk.Label status;
        private Gtk.Spinner spinner;
        private bool busy = false;

        public SourcesDialog (Gtk.Window parent, PageHost host) {
            Object (transient_for: parent, modal: true, use_header_bar: 1, title: _("Sources"),
                    default_width: 680, default_height: 520);
            win = host;
            var add = new Gtk.Button.with_label (_("Add Source…"));
            add.clicked.connect (() => add_dialog.begin ());
            ((Gtk.HeaderBar) GtkCompat.dialog_header_bar (this)).pack_start (add);
            add.show ();

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            box.margin = 18;
            lists = new TextBox (8);
            box.add (lists);
            var sw = Util.vscroll (box);
            // The status line stays below the lists, never scrolled away.
            var foot = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            foot.margin = 10;
            foot.margin_start = foot.margin_end = 18;
            spinner = new Gtk.Spinner ();
            foot.add (spinner);
            status = Util.dim_label ("");
            status.wrap = true;
            status.xalign = 0;
            status.hexpand = true;
            foot.add (status);
            var content = (Gtk.Box) GtkCompat.dialog_content (this);
            content.add (sw);
            content.add (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
            content.add (foot);
            GtkCompat.dialog_content (this).show_all ();
            add_sections ();
            foreach (var sec in sections) fill.begin (sec);
        }

        private SourceProvider? provider (string backend_id) {
            var b = win.registry.get_backend (backend_id);
            if (b is SourceProvider) return (SourceProvider) b;
            return null;
        }

        /* One backend's part of the dialog. */
        private class Section {
            public string backend_id;
            public Gtk.Box box = new TextBox (8);
            public bool filled = false;
            public int count = 0;
            public Section (string backend_id) { this.backend_id = backend_id; }
        }

        private GenericArray<Section> sections = new GenericArray<Section> ();
        private Gtk.Label none;
        private bool closed = false;

        /* A section per backend with sources, each with a spinner until its sources are read. */
        private void add_sections () {
            destroy.connect (() => closed = true);
            string[] order = {};
            foreach (var b in win.registry.get_backends ()) if (b is SourceProvider) order += b.id;
            // Backends in the order of Preferences → Sources, ones without a row there last.
            string[] sorted = {};
            foreach (var key in SourceKinds.in_order (win.settings.source_order ())) {
                var bid = SourceKinds.option (key).backend_id;
                if (bid in order && !(bid in sorted)) sorted += bid;
            }
            foreach (var bid in order) if (!(bid in sorted)) sorted += bid;
            foreach (var bid in sorted) {
                var sec = new Section (bid);
                sec.box.add (heading (provider (bid).source_form ()));
                var wait = new Gtk.Spinner ();
                wait.halign = Gtk.Align.START;
                wait.start ();
                sec.box.add (wait);
                sections.add (sec);
                lists.add (sec.box);
            }
            none = Util.dim_label (_("No sources found."));
            none.no_show_all = true;
            lists.add (none);
            lists.show_all ();
        }

        private Section? section_of (string backend_id) {
            foreach (var sec in sections) if (sec.backend_id == backend_id) return sec;
            return null;
        }

        private static Gtk.Widget heading (SourceFormInfo form) {
            var h = new Gtk.Label (form.list_title);
            h.xalign = 0;
            h.get_style_context ().add_class ("sm-section-title");
            h.margin_top = 6;
            return h;
        }

        /*
         * Shows a backend's sources. Each section fills on its own, so a slow
         * backend holds up no other. What was there stays until the answer is in.
         */
        private async void fill (Section? sec) {
            if (sec == null) return;
            var srcs = new GenericArray<PackageSource> ();
            var p = provider (sec.backend_id);
            try {
                foreach (var s in yield p.list_sources ()) srcs.add (s);
            } catch (Error e) {
                warning ("%s: list_sources failed: %s", sec.backend_id, e.message);
            }
            if (closed) return;
            if (open_row != null && open_row.is_ancestor (sec.box)) open_row = null;
            foreach (var c in sec.box.get_children ()) c.destroy ();
            sec.filled = true;
            sec.count = srcs.length;
            if (srcs.length > 0) {
                var form = p.source_form ();
                // The priority is either the list order (eopkg) or a number where higher wins (Flatpak).
                bool by_number = form.highest_priority_first;
                if (by_number) srcs.sort ((a, b) => b.priority - a.priority);
                sec.box.add (heading (form));
                if (form.list_note != "") {
                    var note = Util.dim_label (form.list_note);
                    note.xalign = 0;
                    sec.box.add (note);
                }
                var lb = Util.framed_list ();
                lb.row_activated.connect ((r) => toggle (r as SourceRow));
                for (int i = 0; i < srcs.length; i++) lb.add (source_row (srcs, i, by_number, form));
                sec.box.add (lb);
                sec.box.show_all ();
            }
            sec.box.visible = srcs.length > 0;
            bool any = false;
            foreach (var x in sections) if (!x.filled || x.count > 0) any = true;
            none.visible = !any;
        }

        /* How a source is named in the dialog: its title, and whose it is. */
        private static string label_of (PackageSource s) {
            var t = s.title ?? s.name;
            return s.per_user ? _("%s (user)").printf (t) : t;
        }

        /* The open row; one at a time. */
        private SourceRow? open_row = null;

        private void toggle (SourceRow? r) {
            if (r == null || r.editor == null) return;
            bool open = !r.editor.reveal_child;
            if (open_row != null && open_row != r) open_row.set_open (false);
            r.set_open (open);
            open_row = open ? r : null;
        }

        private Gtk.Widget source_row (GenericArray<PackageSource> srcs, int i, bool by_number, SourceFormInfo form) {
            var s = srcs[i];
            var outer = new SourceRow ();
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            row.margin = 8;
            row.margin_start = 12;
            var rows = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            rows.add (row);
            outer.add (rows);
            outer.activatable = form.can_edit;
            if (form.can_edit) {
                outer.editor = editor (s, form);
                rows.add (outer.editor);
                outer.tooltip_text = _("Click to change");
            }
            var sw = new Gtk.Switch ();
            sw.active = s.enabled;
            sw.valign = Gtk.Align.CENTER;
            sw.tooltip_text = _("Use this source");
            sw.state_set.connect ((on) => {
                if (busy) return true;
                if (!on && s.essential) {
                    disable_essential.begin (s);
                    return true;
                }
                change.begin ((on ? _("Enabling %s") : _("Disabling %s")).printf (label_of (s)),
                              on ? Op.ENABLE : Op.DISABLE, s.backend_id, s.name);
                return true;   // the list is rebuilt afterwards
            });
            row.add (sw);
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text.hexpand = true;
            var name = new Gtk.Label (label_of (s));
            name.xalign = 0;
            name.get_style_context ().add_class ("sm-pkg-name");
            if (!s.enabled) name.get_style_context ().add_class ("dim-label");
            text.add (name);
            var url = Util.dim_label (s.url != null && s.url != "" ? s.url : s.name);   // fwupd remotes have no URL
            url.ellipsize = Pango.EllipsizeMode.MIDDLE;
            url.selectable = true;
            url.xalign = 0;
            text.add (url);
            row.add (text);

            if (form.can_reorder)
                row.add (Util.move_buttons (i, (int) srcs.length, (by) => move_source.begin (srcs, i, by, by_number)));

            if (form.can_remove) {
                var rm = new Gtk.Button.from_icon_name ("user-trash-symbolic", Gtk.IconSize.BUTTON);
                rm.tooltip_text = _("Remove this source");
                rm.valign = Gtk.Align.CENTER;
                rm.clicked.connect (() => remove_source.begin (s));
                row.add (rm);
            }
            if (form.can_edit) {
                outer.arrow = new Gtk.Image.from_icon_name ("pan-end-symbolic", Gtk.IconSize.BUTTON);
                row.add (outer.arrow);
            }
            return outer;
        }

        /* The fields under a row that is open: address, title where it has one, and Save. */
        private Gtk.Revealer editor (PackageSource s, SourceFormInfo form) {
            var grid = new Gtk.Grid ();
            grid.margin = 12;
            grid.margin_top = 2;
            grid.margin_start = 60;   // under the name, past the switch
            grid.row_spacing = 8;
            grid.column_spacing = 12;
            int y = 0;
            Gtk.Entry? title = null;
            if (form.can_edit_title) {
                title = new Gtk.Entry ();
                title.text = s.title ?? "";
                title.placeholder_text = s.name;
                title.hexpand = true;
                grid.attach (Util.dim_label (_("Title")), 0, y);
                grid.attach (title, 1, y++);
            }
            var url = new Gtk.Entry ();
            url.text = s.url ?? "";
            url.hexpand = true;
            grid.attach (Util.dim_label (_("Address")), 0, y);
            grid.attach (url, 1, y++);
            if (s.last_refreshed != null) {
                var when = Util.dim_label (_("Last refreshed %s").printf (s.last_refreshed.to_local ().format (_("%b %-d, %Y %H:%M"))));
                when.xalign = 0;
                grid.attach (when, 1, y++);
            }
            var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            buttons.halign = Gtk.Align.END;
            var cancel = new Gtk.Button.with_label (_("Cancel"));
            var save = new Gtk.Button.with_label (_("Save"));
            save.get_style_context ().add_class ("suggested-action");
            buttons.add (cancel);
            buttons.add (save);
            grid.attach (buttons, 1, y++);

            Regex? re = null;
            try { re = new Regex (form.edit_url_pattern != "" ? form.edit_url_pattern : form.url_pattern); } catch (RegexError e) {}
            Gtk.Callback validate = (w) => {
                var u = url.text.strip ();
                bool changed = u != (s.url ?? "") || (title != null && title.text.strip () != (s.title ?? ""));
                save.sensitive = changed && re != null && re.match (u);
            };
            url.changed.connect (() => validate (url));
            if (title != null) title.changed.connect (() => validate (title));
            validate (url);
            url.activate.connect (() => { if (save.sensitive) save.clicked (); });
            cancel.clicked.connect (() => {
                url.text = s.url ?? "";
                if (title != null) title.text = s.title ?? "";
                toggle (open_row);
            });
            save.clicked.connect (() => {
                string? t = title != null && title.text.strip () != (s.title ?? "") ? title.text.strip () : null;
                change.begin (_("Changing %s").printf (label_of (s)), Op.EDIT, s.backend_id, s.name, url.text.strip (), 0, t);
            });

            var rev = new Gtk.Revealer ();
            rev.transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN;
            rev.add (grid);
            return rev;
        }

        private async void move_source (GenericArray<PackageSource> srcs, int i, int dir, bool by_number) {
            var s = srcs[i];
            if (by_number) {
                // Several can have the same number, so moving one may change others too.
                PackageSource[] order = {};
                foreach (var x in srcs) order += x;
                order[i] = order[i + dir];
                order[i + dir] = s;
                int[] numbers = {};
                foreach (var x in order) numbers += x.priority;
                numbers = falling_priorities (numbers);
                PackageSource[] moved = {};
                for (int k = 0; k < order.length; k++) {
                    if (order[k].priority == numbers[k]) continue;
                    order[k].priority = numbers[k];
                    moved += order[k];
                }
                yield change (_("Moving %s").printf (label_of (s)), Op.PRIORITIES, s.backend_id, s.name, null, 0, null, moved);
            } else {
                yield change (_("Moving %s").printf (label_of (s)), Op.PRIORITY, s.backend_id, s.name, null, i + dir);
            }
        }

        /* The distribution's own repository: without it there are no system updates. */
        private async void disable_essential (PackageSource s) {
            if (yield Util.ask (this, Gtk.MessageType.WARNING, _("Disable %s?").printf (label_of (s)),
                                _("Required for system updates."), _("Disable"), true))
                yield change (_("Disabling %s").printf (label_of (s)), Op.DISABLE, s.backend_id, s.name);
        }

        private async void remove_source (PackageSource s) {
            string body = _("Its packages stay installed but stop getting updates.");
            if (s.essential)
                body = _("Required for system updates.");
            if (!yield Util.ask (this, Gtk.MessageType.WARNING, _("Remove %s?").printf (label_of (s)), body, _("Remove"), true))
                return;
            yield change (_("Removing %s").printf (label_of (s)), Op.REMOVE, s.backend_id, s.name);
        }

        private enum Op { ENABLE, DISABLE, PRIORITY, PRIORITIES, REMOVE, ADD, EDIT }

        /* Runs one change, shows errors in the footer and reloads. */
        private async void change (string what, Op op, string backend_id, string name, string? url = null, int prio = 0,
                                   string? title = null, PackageSource[]? moved_in = null) {
            PackageSource[] moved = moved_in ?? new PackageSource[0];   // async methods don't copy array parameters
            if (busy) return;
            if (win.busy) {
                status.label = _("Wait until the current update or check has finished.");
                yield fill (section_of (backend_id));   // resets the switches
                return;
            }
            busy = true;
            spinner.start ();
            status.label = what + "…";
            status.get_style_context ().remove_class ("error");
            lists.sensitive = false;
            var sink = new LogSink ();
            // Show what the backend is doing; downloading a catalog can take a while.
            sink.activity.connect ((t) => status.label = "%s… %s".printf (what, t));
            try {
                var p = provider (backend_id);
                if (p == null) throw new BackendError.UNSUPPORTED (_("%s has no sources to manage"), backend_id);
                switch (op) {
                case Op.ENABLE:   yield p.set_source_enabled (name, true, sink); break;
                case Op.DISABLE:  yield p.set_source_enabled (name, false, sink); break;
                case Op.PRIORITY: yield p.set_source_priority (name, prio, sink); break;
                case Op.PRIORITIES:
                    foreach (var m in moved) yield p.set_source_priority (m.name, m.priority, sink);
                    break;
                case Op.REMOVE:   yield p.remove_source (name, sink); break;
                case Op.ADD:      yield p.add_source (name, url, sink); break;
                case Op.EDIT:     yield p.edit_source (name, url, title, sink); break;
                }
                status.label = "";
                yield win.reload_after_sources ();
            } catch (Error e) {
                var info = ErrorInfo.explain (e, sink.log_lines ());
                status.label = info.cancelled ? _("Canceled.") : "%s: %s".printf (info.title, info.cause ?? e.message);
                if (!info.cancelled) status.get_style_context ().add_class ("error");
            }
            spinner.stop ();
            lists.sensitive = true;
            busy = false;
            yield fill (section_of (backend_id));
        }

        private Gtk.ComboBoxText? add_kind = null;

        private SourceFormInfo add_form () {
            return provider (add_kind.active_id).source_form ();
        }

        /* The add form, built from each provider's SourceFormInfo. */
        private async void add_dialog () {
            var d = new Gtk.Dialog.with_buttons (_("Add Source"), this, Gtk.DialogFlags.MODAL | Gtk.DialogFlags.USE_HEADER_BAR,
                                                 _("Cancel"), Gtk.ResponseType.CANCEL, _("Add"), Gtk.ResponseType.ACCEPT);
            var ok = d.get_widget_for_response (Gtk.ResponseType.ACCEPT);
            ok.get_style_context ().add_class ("suggested-action");
            ok.sensitive = false;
            var grid = new Gtk.Grid ();
            grid.margin = 18;
            grid.row_spacing = 10;
            grid.column_spacing = 12;
            var kind = new Gtk.ComboBoxText ();
            foreach (var b in win.registry.get_backends ())
                if (b is SourceProvider && ((SourceProvider) b).source_form ().can_add)
                    kind.append (b.id, ((SourceProvider) b).source_form ().add_title);
            kind.active = 0;
            var name = new Gtk.Entry ();
            name.placeholder_text = _("Repository name");
            name.activates_default = true;
            var url = new Gtk.Entry ();
            url.width_chars = 46;
            url.activates_default = true;
            var help = Util.dim_label ("");
            help.wrap = true;
            help.max_width_chars = 56;
            help.xalign = 0;
            var just_me = new Gtk.CheckButton.with_label (_("Current user only (no password needed)"));
            just_me.active = true;
            grid.attach (Util.dim_label (_("Type")), 0, 0);
            grid.attach (kind, 1, 0);
            grid.attach (Util.dim_label (_("Name")), 0, 1);
            grid.attach (name, 1, 1);
            grid.attach (Util.dim_label (_("Address")), 0, 2);
            grid.attach (url, 1, 2);
            grid.attach (just_me, 1, 3);
            grid.attach (help, 1, 4);
            ((Gtk.Box) GtkCompat.dialog_content (d)).add (grid);
            d.set_default_response (Gtk.ResponseType.ACCEPT);

            Regex name_re;
            try {
                name_re = new Regex ("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$");
            } catch (RegexError e) { return; }
            add_kind = kind;
            Gtk.Callback validate = (w) => {
                var f = add_form ();
                just_me.visible = f.per_user;
                url.placeholder_text = f.url_placeholder;
                help.label = f.url_help;
                bool url_ok = false;
                try { url_ok = new Regex (f.url_pattern).match (url.text.strip ()); } catch (RegexError e) {}
                ok.sensitive = name_re.match (name.text) && url_ok;
            };
            kind.changed.connect (() => validate (kind));
            name.changed.connect (() => validate (name));
            url.changed.connect (() => validate (url));
            GtkCompat.dialog_content (d).show_all ();
            validate (kind);

            int r = Gtk.ResponseType.CANCEL;
            d.response.connect ((x) => { r = x; add_dialog.callback (); });
            d.show ();
            yield;
            string bid = kind.active_id, n = name.text, u = url.text.strip ();
            bool per_user = add_form ().per_user, me = just_me.active;
            d.destroy ();
            if (r != Gtk.ResponseType.ACCEPT) return;
            var full = per_user ? Scope.source_name (n, me) : n;
            yield change (_("Adding %s").printf (n), Op.ADD, bid, full, u);
        }
    }


    public class PreferencesDialog : Gtk.Dialog {
        private Settings settings;

        private BackendRegistry registry;

        public PreferencesDialog (Gtk.Window parent, BackendRegistry registry, Settings settings) {
            Object (transient_for: parent, modal: true, use_header_bar: 1, title: _("Preferences"),
                    default_width: 700, default_height: 680);
            var t0 = get_monotonic_time ();
            this.registry = registry;
            this.settings = settings;
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            box.margin = 24;
            box.margin_top = 12;

            var updates = section (box, _("Updates"));
            updates.add (switch_row (_("Check for updates on start"), _("Checks for updates when the app opens."), "check-on-start"));
            updates.add (interval_row ());
            var notify_row = switch_row (_("Notify about updates"), _("Shows a notification when new updates are found."),
                                         "notify-updates");
            updates.add (notify_row);
            // Only matters with background checks on.
            settings.bind_property ("background-check", notify_row, "sensitive", BindingFlags.SYNC_CREATE);
            foreach (var notes in registry.notes_providers ()) {
                var on = new Gtk.Switch ();
                on.active = settings.notes_enabled (notes.id);
                on.notify["active"].connect (() => settings.set_notes_enabled (notes.id, on.active));
                updates.add (row_with (notes.title, notes.description, on));
            }

            // Sources: on/off, install order and badge color.
            sources_list = section (box, _("Sources"));
            var hint_line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            hint_line.margin_bottom = 8;
            var hint = Util.dim_label (_("Install uses the first source in this order that has the app."));
            hint.xalign = 0;
            hint.wrap = true;
            hint.hexpand = true;
            hint.valign = Gtk.Align.CENTER;
            hint.get_style_context ().add_class ("sm-small");
            hint_line.add (hint);
            var reset = new Gtk.Button.with_label (_("Reset colors"));
            reset.tooltip_text = _("Use the default badge colors");
            reset.valign = Gtk.Align.CENTER;
            reset.get_style_context ().add_class ("flat");
            reset.get_style_context ().add_class ("sm-small");
            reset.get_style_context ().add_class ("sm-compact");
            reset.clicked.connect (() => { settings.reset_colors (); fill_sources (); });
            hint_line.add (reset);
            box.add (hint_line);
            box.reorder_child (hint_line, box.get_children ().index (sources_list));   // above the list
            fill_sources ();

            foreach (var fw in registry.get_backends (true)) {
                if (!(fw is DeviceProvider)) continue;
                var firmware = section (box, _("Firmware"));
                var sw = new Gtk.Switch ();
                sw.active = settings.backend_enabled (fw.id);
                sw.notify["active"].connect (() => settings.set_backend_enabled (fw.id, sw.active));
                firmware.add (row_with (_("Firmware updates"), ((DeviceProvider) fw).devices_summary (), sw));
            }

            var sw = Util.vscroll (new Clamp (box));
            ((Gtk.Box) GtkCompat.dialog_content (this)).add (sw);
            GtkCompat.dialog_content (this).show_all ();
            Util.report_slow ("building Preferences", t0);
            // To the first idle moment after it's drawn.
            map.connect (() => {
                var shown = get_monotonic_time ();
                Idle.add (() => { Util.report_slow ("drawing Preferences", shown); return Source.REMOVE; });
            });
            destroy.connect (() => gone = true);
            add_file_section.begin (box);
        }

        private bool gone = false;

        /* A format the installed app declares, and whether it opens those files now. */
        private class Association {
            public FileProvider provider;
            public string[] types;
            public bool on;
        }

        /*
         * Opening package files: one switch per format the installed app declares.
         * GLib reads every applications folder and searches PATH for this, which
         * takes seconds if one is on a sleeping or network disk. So it's done on
         * a thread, and the section is added once known.
         */
        private async void add_file_section (Gtk.Box box) {
            var id = GLib.Application.get_default ().application_id + ".desktop";
            var providers = registry.file_providers ();
            DesktopAppInfo? me = null;
            var found = new GenericArray<Association> ();
            var t0 = get_monotonic_time ();
            try {
                yield Async.exec (() => {
                    me = new DesktopAppInfo (id);
                    var mime = me != null ? me.get_string ("MimeType") : null;
                    if (mime == null) return;
                    string[] declared = mime.split (";");
                    foreach (var fp in providers) {
                        string[] types = {};
                        foreach (var t in fp.file_types ()) if (t in declared) types += t;
                        if (types.length == 0) continue;
                        var a = new Association ();
                        a.provider = fp;
                        a.types = types;
                        a.on = is_default_for (me, types);
                        found.add (a);
                    }
                });
            } catch (Error e) {
                warning ("file types: %s", e.message);
            }
            Util.report_slow ("looking up file associations", t0);
            if (gone || found.length == 0) return;
            var files = section (box, _("Opening files"));
            foreach (var a in found) files.add (association_row (me, a));
            box.show_all ();
        }

        private Gtk.Widget association_row (GLib.AppInfo me, Association a) {
            var fp = a.provider;
            var sw = new Gtk.Switch ();
            sw.active = a.on;
            file_switches += sw;
            sw.notify["active"].connect (() => set_default_for (me, a.types, sw.active));
            return row_with (_("Open %s files").printf (fp.file_format ()),
                             _("Associates %s files with this app.").printf (string.joinv (", ", fp.file_suffixes ())), sw);
        }

        private Gtk.Switch[] file_switches = {};

        /* For the ui-smoke test: how many of the switches make the app the default when turned on. */
        public int smoke_file_switches () {
            int n = 0;
            foreach (var sw in file_switches) {
                sw.active = false;
                sw.active = true;
            }
            var me = new DesktopAppInfo (GLib.Application.get_default ().application_id + ".desktop");
            foreach (var fp in registry.file_providers ())
                if (fp.file_types ().length > 0 && is_default_for (me, fp.file_types ())) n++;
            return n;
        }

        private static bool is_default_for (GLib.AppInfo me, string[] types) {
            foreach (var t in types) {
                var d = GLib.AppInfo.get_default_for_type (t, false);
                if (d == null || d.get_id () != me.get_id ()) return false;
            }
            return true;
        }

        /* Makes the app the default for its file types, or hands them back to the previous default. */
        private static void set_default_for (GLib.AppInfo me, string[] types, bool on) {
            foreach (var t in types) {
                try {
                    if (on) me.set_as_default_for_type (t);
                    else GLib.AppInfo.reset_type_associations (t);
                } catch (Error e) {
                    warning ("default for %s: %s", t, e.message);
                }
            }
        }

        /* A heading and the framed list under it. */
        private Gtk.ListBox section (Gtk.Box box, string title) {
            var head = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            head.margin_top = 18;
            head.margin_bottom = 8;
            var h = new Gtk.Label (title);
            h.xalign = 0;
            h.hexpand = true;
            h.valign = Gtk.Align.CENTER;
            h.get_style_context ().add_class ("sm-section-title");
            head.add (h);
            box.add (head);
            var lb = Util.framed_list ();
            box.add (lb);
            return lb;
        }

        private Gtk.ListBoxRow row_with (string title, string sub, Gtk.Widget control) {
            var row = new Gtk.ListBoxRow ();
            row.activatable = false;
            var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 18);
            line.margin = 12;
            line.margin_start = line.margin_end = 14;
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 3);
            text.hexpand = true;
            text.valign = Gtk.Align.CENTER;
            var t = new Gtk.Label (title);
            t.xalign = 0;
            text.add (t);
            if (sub != "") {
                var d = Util.dim_label (sub);
                d.wrap = true;
                d.xalign = 0;
                d.max_width_chars = 60;
                d.get_style_context ().add_class ("sm-small");
                text.add (d);
            }
            line.add (text);
            control.valign = Gtk.Align.CENTER;
            line.add (control);
            row.add (line);
            return row;
        }

        private Gtk.ListBoxRow switch_row (string title, string sub, string prop) {
            var sw = new Gtk.Switch ();
            settings.bind_property (prop, sw, "active", BindingFlags.BIDIRECTIONAL | BindingFlags.SYNC_CREATE);
            return row_with (title, sub, sw);
        }

        /* How often to check in the background. "0" is never. */
        private Gtk.ListBoxRow interval_row () {
            var combo = new Gtk.ComboBoxText ();
            int[] hours = { 1, 3, 6, 12, 24, 168, 0 };
            string[] names = { _("Every hour"), _("Every 3 hours"), _("Every 6 hours"), _("Every 12 hours"),
                               _("Once a day"), _("Once a week"), _("Never") };
            for (int i = 0; i < hours.length; i++) combo.append (hours[i].to_string (), names[i]);
            string now = settings.background_check ? settings.check_every_hours.to_string () : "0";
            if (!combo.set_active_id (now)) {
                // A custom value set in settings.ini.
                combo.append (now, ngettext ("Every %d hour", "Every %d hours", int.parse (now)).printf (int.parse (now)));
                combo.active_id = now;
            }
            combo.changed.connect (() => {
                int h = int.parse (combo.active_id);
                if (h > 0) settings.check_every_hours = h;
                settings.background_check = h > 0;
            });
            return row_with (_("Check in the background"), _("Checks for updates in the background at the specified interval."), combo);
        }

        /* Sources */

        private Gtk.ListBox sources_list;

        /* The rows, in the user's order. */
        private SourceOption[] rows () {
            SourceOption[] r = {};
            foreach (var key in settings.source_order ()) {
                var o = SourceKinds.option (key);
                if (o != null && o.in_preferences) r += o;
            }
            return r;
        }

        private void fill_sources () {
            foreach (var c in sources_list.get_children ()) c.destroy ();
            var list = rows ();
            for (int i = 0; i < list.length; i++) sources_list.add (source_row (list[i], i, list.length));
            sources_list.show_all ();
        }

        /* The switch of a row, as its kind says. */
        private Gtk.Switch source_switch (SourceOption o) {
            var sw = new Gtk.Switch ();
            switch (o.switch_kind) {
            case SourceSwitch.FIXED:
                sw.active = true;
                sw.sensitive = false;
                sw.tooltip_text = _("Can't be switched off");
                break;
            case SourceSwitch.LOCAL_BUILDS:
                settings.bind_property ("show-local-builds", sw, "active",
                                        BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL);
                break;
            case SourceSwitch.CATALOG:
                sw.active = settings.catalog_enabled (o.catalog_id);
                var cid = o.catalog_id;
                sw.notify["active"].connect (() => settings.set_catalog_enabled (cid, sw.active));
                break;
            default:
                sw.active = settings.backend_enabled (o.backend_id);
                var bid = o.backend_id;
                sw.notify["active"].connect (() => settings.set_backend_enabled (bid, sw.active));
                break;
            }
            return sw;
        }

        /* Number, color, name and description with any warning and link, move buttons, switch. */
        private Gtk.ListBoxRow source_row (SourceOption o, int i, int n) {
            var row = plain_row (o.key, o.title, o.summary, source_switch (o), i + 1);
            var line = (Gtk.Box) row.get_child ();
            var text = (Gtk.Box) line.get_data<Gtk.Box> ("text");
            if (o.warning != "") {
                var title_box = (Gtk.Box) text.get_children ().nth_data (0);
                var warn = new Gtk.Image.from_icon_name ("dialog-warning-symbolic", Gtk.IconSize.MENU);
                warn.get_style_context ().add_class ("sm-warning");
                warn.tooltip_text = o.warning;
                title_box.add (warn);
                if (o.warning_label != "") {
                    var dep = Util.dim_label (o.warning_label);
                    dep.get_style_context ().add_class ("sm-small");
                    dep.get_style_context ().add_class ("sm-warning");
                    dep.tooltip_text = o.warning;
                    title_box.add (dep);
                }
            }
            if (o.help_url != "") {
                var link = new Gtk.LinkButton.with_label (o.help_url, o.help_label);
                link.halign = Gtk.Align.START;
                link.get_style_context ().add_class ("sm-small");
                link.get_style_context ().add_class ("sm-inline-link");
                text.add (link);
            }
            var key = o.key;
            var arrows = Util.move_buttons (i, n, (by) => move_source (key, by));
            line.add (arrows);
            line.reorder_child (arrows, (int) line.get_children ().length () - 2);   // before the switch
            return row;
        }

        /* A row with a number, color button, text and control. No color button if kind is null. */
        private Gtk.ListBoxRow plain_row (string? kind, string title, string sub, Gtk.Widget? control, int number = 0) {
            var row = new Gtk.ListBoxRow ();
            row.activatable = false;
            var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            line.margin = 10;
            line.margin_start = line.margin_end = 14;
            var num = Util.dim_label (number > 0 ? number.to_string () : "");
            num.width_chars = 2;
            line.add (num);
            if (kind != null) {
                var btn = new Gtk.ColorButton ();
                ((Gtk.ColorChooser) btn).use_alpha = false;
                set_button (btn, settings.color (kind));
                btn.color_set.connect (() => settings.set_color (kind, to_hex (btn.rgba)));
                btn.tooltip_text = _("%s badge color").printf (title);
                btn.valign = Gtk.Align.CENTER;
                line.add (btn);
            } else {
                var gap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                gap.width_request = 42;   // same width as the color buttons
                line.add (gap);
            }
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 3);
            text.hexpand = true;
            text.valign = Gtk.Align.CENTER;
            var title_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var t = new Gtk.Label (title);
            t.xalign = 0;
            title_box.add (t);
            text.add (title_box);
            var d = Util.dim_label (sub);
            d.wrap = true;
            d.xalign = 0;
            d.get_style_context ().add_class ("sm-small");
            text.add (d);
            line.add (text);
            line.set_data<Gtk.Box> ("text", text);
            if (control != null) {
                control.valign = Gtk.Align.CENTER;
                line.add (control);
            }
            row.add (line);
            return row;
        }

        /* Moves a source up or down by one, past kinds without a row. */
        private void move_source (string kind, int dir) {
            string[] all = settings.source_order ();
            int at = -1;
            for (int i = 0; i < all.length; i++) if (all[i] == kind) at = i;
            int to = at + dir;
            while (to >= 0 && to < all.length && !has_row (all[to])) to += dir;
            if (at < 0 || to < 0 || to >= all.length) return;
            string[] o = all;
            o[at] = o[to];
            o[to] = kind;
            settings.set_source_order (o);
            Idle.add (() => { fill_sources (); return Source.REMOVE; });
        }

        private static bool has_row (string key) {
            var o = SourceKinds.option (key);
            return o != null && o.in_preferences;
        }

        /* "" (the theme's color) shows as gray. */
        private static void set_button (Gtk.ColorButton b, string hex) {
            var c = Gdk.RGBA ();
            if (hex == "" || !c.parse (hex)) c.parse ("#9a9996");
            b.rgba = c;
        }

        private static string to_hex (Gdk.RGBA c) {
            return "#%02x%02x%02x".printf ((uint) (c.red * 255 + 0.5), (uint) (c.green * 255 + 0.5), (uint) (c.blue * 255 + 0.5));
        }
    }

    /* The About dialog: the app, then what each backend adds (AboutLine). */
    /*
     * A link to an address from outside (a package's website). Only web pages:
     * anything else, such as file://, is shown as plain text and not opened.
     */
    public string web_link (string url) {
        var shown = Markup.escape_text (url);
        var scheme = Uri.parse_scheme (url);
        scheme = scheme != null ? scheme.down () : "";
        return scheme == "https" || scheme == "http" ? "<a href=\"%s\">%s</a>".printf (shown, shown) : shown;
    }

    public void show_about (Gtk.Window parent, BackendRegistry registry) {
        var d = (Gtk.Dialog) Object.new (typeof (Gtk.Dialog), "use-header-bar", 1, "title", _("About Software Manager"),
                                         "transient-for", parent, "modal", true);
        d.resizable = false;
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        box.margin = 24;
        box.margin_top = 18;
        var icon = new Gtk.Image.from_icon_name (Util.app_icon_name (), Gtk.IconSize.DIALOG);
        icon.pixel_size = 96;
        box.add (icon);
        var name = new Gtk.Label ("Sol Software Manager");
        name.get_style_context ().add_class ("sm-title");
        name.margin_top = 6;
        box.add (name);
        var ver = Util.dim_label (Config.VERSION);
        ver.xalign = 0.5f;
        box.add (ver);
        var what = new Gtk.Label (_("Install, update and manage software."));
        what.margin_top = 10;
        what.wrap = true;
        what.justify = Gtk.Justification.CENTER;
        box.add (what);
        var site = new Gtk.LinkButton.with_label (Config.HOMEPAGE, Config.HOMEPAGE.substring (Config.HOMEPAGE.index_of ("://") + 3));
        site.get_style_context ().add_class ("sm-inline-link");
        site.halign = Gtk.Align.CENTER;
        box.add (site);
        var warranty = about_line (new AboutLine (_("This program comes with absolutely no warranty.")));
        warranty.margin_top = 14;
        box.add (warranty);
        foreach (var b in registry.get_backends (true))
            foreach (var line in b.about_lines ()) box.add (about_line (line));
        var lic = new Gtk.LinkButton.with_label ("https://www.gnu.org/licenses/old-licenses/gpl-2.0.html",
                                                 _("GNU General Public License, version 2 or later"));
        lic.get_style_context ().add_class ("sm-small");
        lic.get_style_context ().add_class ("sm-inline-link");
        lic.halign = Gtk.Align.CENTER;
        box.add (lic);
        ((Gtk.Box) GtkCompat.dialog_content (d)).add (box);
        d.response.connect (() => d.destroy ());
        GtkCompat.dialog_content (d).show_all ();
        d.present ();
    }

    /* A small centered line, or a link. */
    private Gtk.Widget about_line (AboutLine line) {
        if (line.url != "") {
            var link = new Gtk.LinkButton.with_label (line.url, line.text);
            link.get_style_context ().add_class ("sm-small");
            link.get_style_context ().add_class ("sm-inline-link");
            link.halign = Gtk.Align.CENTER;
            return link;
        }
        var l = Util.dim_label (line.text);
        l.xalign = 0.5f;
        l.wrap = true;
        l.justify = Gtk.Justification.CENTER;
        l.get_style_context ().add_class ("sm-small");
        return l;
    }
}
