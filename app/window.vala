namespace SolusSM.App {

    /*
     * The main window: layout, navigation and the dialogs. What happens when
     * something is installed or removed is in Operations (operations.vala);
     * the window is its OperationView.
     */
    public class MainWindow : Gtk.ApplicationWindow, OperationView, PageHost {
        private BackendRegistry _registry;
        private Settings _settings;
        private HistoryModel _history_model;
        public BackendRegistry registry { get { return _registry; } }
        public Settings settings { get { return _settings; } }
        public HistoryModel history_model { get { return _history_model; } }
        public Operations ops { get; private set; }

        /* True while something is changing the system. */
        public bool working { get { return ops.working; } }

        private Gtk.Stack mode;          // "pages" or "progress"
        private Gtk.Stack content;       // "pages" or "details"
        private Gtk.Stack pages;
        private Sidebar sidebar;
        private ProgressView progress;
        private UpdatesPage updates;
        private BrowsePage browse;
        private InstalledPage installed;
        private MaintenancePage maintenance;
        private FirmwarePage firmware;
        private DetailsView details;
        private HistoryView history;
        private Gtk.Button back_button;
        private Gtk.Widget menu_widget;
        private Gtk.InfoBar error_bar;
        private Gtk.Label error_label;
        private Gtk.InfoBar restart_bar;
        private Gtk.Revealer toast;
        private Gtk.Label toast_label;
        private uint toast_id = 0;
        private SimpleAction refresh_action;
        private Gtk.Button refresh_btn;
        private bool refreshing = false;
        private Gtk.Revealer busy_revealer;
        private Gtk.Overlay content_overlay;
        private Gtk.ProgressBar busy_bar;
        private uint busy_pulse = 0;

        /* Shows the busy bar and the Updates page's checking state. */
        private void set_checking (bool on) {
            set_busy_bar (on);
            updates.set_checking (on);
        }

        private void set_busy_bar (bool on) {
            busy_revealer.reveal_child = on;
            if (on && busy_pulse == 0)
                busy_pulse = Timeout.add (120, () => { busy_bar.pulse (); return Source.CONTINUE; });
            else if (!on && busy_pulse != 0) { Source.remove (busy_pulse); busy_pulse = 0; }
        }

        /* Spins the refresh icon while checking. */
        private void set_spinning (bool on) {
            var sc = refresh_btn.get_style_context ();
            if (on) sc.add_class ("sm-spinning"); else sc.remove_class ("sm-spinning");
            refresh_btn.tooltip_text = on ? _("Checking for updates…") : _("Check for updates (F5)");
        }
        private signal void refresh_finished ();

        /* A refresh or a change is running. */
        public bool busy { get { return working || refreshing; } }

        /* A change waits for a running update check. */
        public async void wait_for_refresh () {
            if (!refreshing) return;
            show_toast (_("Waiting for the update check to finish…"));
            ulong id = refresh_finished.connect (() => wait_for_refresh.callback ());
            yield;
            disconnect (id);
        }

        public MainWindow (Application app) {
            Object (application: app, default_width: 960, default_height: 680, title: _("Software"));
            _registry = app.registry;
            _settings = app.settings;
            _history_model = new HistoryModel (_registry);

            var css = new Gtk.CssProvider ();
            css.load_from_resource ("/org/solus_sm/style.css");
            Gtk.StyleContext.add_provider_for_screen (get_screen (), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            // Badge colors from Preferences.
            var colors = new Gtk.CssProvider ();
            Gtk.StyleContext.add_provider_for_screen (get_screen (), colors, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
            load_colors (colors);
            settings.colors_changed.connect (() => load_colors (colors));
            // main.vala updates the backends first. Third Party also changes the updates.
            settings.catalogs_changed.connect (() => { offer_sources (); if (ready) reload_pages.begin (); });
            settings.backends_changed.connect (() => sources_changed.begin ());
            settings.notify["show-local-builds"].connect (() => offer_sources ());

            var header = new Gtk.HeaderBar ();
            header.show_close_button = true;
            header.title = _("Software");
            // The icon spins while checking.
            refresh_btn = new Gtk.Button.from_icon_name ("view-refresh-symbolic", Gtk.IconSize.BUTTON);
            refresh_btn.tooltip_text = _("Check for updates (F5)");
            refresh_btn.action_name = "win.refresh";

            var menu = new GLib.Menu ();
            var top = new GLib.Menu ();
            top.append (_("Sources"), "win.sources");
            top.append (_("Preferences"), "win.preferences");
            menu.append_section (null, top);
            var bottom = new GLib.Menu ();
            bottom.append (_("About Software"), "app.about");
            menu.append_section (null, bottom);
            var menu_btn = new Gtk.MenuButton ();
            var dots = new Gtk.Image.from_icon_name ("view-more-symbolic", Gtk.IconSize.LARGE_TOOLBAR);
            dots.pixel_size = 22;   // 16 px is hard to see in some themes
            menu_btn.image = dots;
            menu_btn.menu_model = menu;
            menu_btn.tooltip_text = _("Menu");
            menu_widget = menu_btn;

            back_button = new Gtk.Button.from_icon_name ("go-previous-symbolic", Gtk.IconSize.BUTTON);
            back_button.tooltip_text = _("Back (Alt+Left)");
            back_button.no_show_all = true;
            back_button.clicked.connect (go_back);

            // Left side of the header bar: back, menu, refresh.
            header.pack_start (back_button);
            header.pack_start (menu_btn);
            header.pack_start (refresh_btn);
            set_titlebar (header);

            var sources = new SimpleAction ("sources", null);
            sources.activate.connect (() => new SourcesDialog (this, this).present ());
            add_action (sources);
            var prefs = new SimpleAction ("preferences", null);
            prefs.activate.connect (() => new PreferencesDialog (this, registry, settings).present ());
            add_action (prefs);

            refresh_action = new SimpleAction ("refresh", null);
            refresh_action.activate.connect (() => refresh.begin (false));
            add_action (refresh_action);

            // Pages
            pages = new Gtk.Stack ();
            pages.hhomogeneous = false;   // hidden pages don't set the minimum width
            pages.transition_type = Gtk.StackTransitionType.CROSSFADE;
            pages.hexpand = true;
            updates = new UpdatesPage (this);
            pages.add_titled (updates, "updates", _("Updates"));
            pages.child_set_property (updates, "icon-name", "sm-updates-symbolic");
            browse = new BrowsePage (this);
            pages.add_titled (browse, "browse", _("Browse"));
            pages.child_set_property (browse, "icon-name", "sm-browse-symbolic");
            installed = new InstalledPage (this);
            pages.add_titled (installed, "installed", _("Installed"));
            pages.child_set_property (installed, "icon-name", "sm-installed-symbolic");
            firmware = new FirmwarePage (this);
            pages.add_titled (firmware, "firmware", _("Firmware"));
            pages.child_set_property (firmware, "icon-name", "sm-firmware-symbolic");
            maintenance = new MaintenancePage (this);
            pages.add_titled (maintenance, "maintenance", _("Maintenance"));
            pages.child_set_property (maintenance, "icon-name", "sm-maintenance-symbolic");

            // Focus the search box when opening Browse or Installed.
            pages.notify["visible-child"].connect (() => {
                var name = pages.visible_child_name;
                if (name != null && stale.contains (name)) reload_page.begin (name);
                // Once drawn, since an unmapped entry can't take focus.
                Idle.add (() => {
                    if (pages.visible_child == browse) browse.focus_search ();
                    else if (pages.visible_child == installed) installed.focus_search ();
                    return Source.REMOVE;
                });
            });

            var search_action = new SimpleAction ("search", null);
            search_action.activate.connect (() => {
                if (pages.visible_child_name != "installed") pages.visible_child_name = "browse";
                if (pages.visible_child == installed) installed.focus_search (); else browse.focus_search ();
            });
            add_action (search_action);

            sidebar = new Sidebar (pages, { "maintenance" });
            updates.count_changed.connect ((n) => sidebar.set_count ("updates", n));
            maintenance.reclaimable_changed.connect ((b) =>
                sidebar.set_badge ("maintenance", b >= 1000000 ? Format.size ((int64) b) : ""));

            // Details open next to the sidebar.
            content = new Gtk.Stack ();
            content.hhomogeneous = false;
            content.transition_type = Gtk.StackTransitionType.CROSSFADE;
            content.hexpand = true;
            content.add_named (pages, "pages");
            // A thin pulsing bar over every page while checking for updates.
            busy_bar = new Gtk.ProgressBar ();
            busy_bar.pulse_step = 0.08;
            busy_bar.get_style_context ().add_class ("sm-thin");
            busy_revealer = new Gtk.Revealer ();
            busy_revealer.add (busy_bar);
            var right = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            right.add (busy_revealer);
            right.add (content);
            var page_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            page_box.add (sidebar);
            page_box.add (new Gtk.Separator (Gtk.Orientation.VERTICAL));
            // Toasts are centered on the content, not the window.
            content_overlay = new Gtk.Overlay ();
            content_overlay.add (right);
            page_box.add (content_overlay);
            // Clicking a sidebar page, even the current one, leaves a details page.
            sidebar.page_activated.connect (() => close_details ());

            progress = new ProgressView ();
            ops = new Operations (registry, this);
            progress.closed.connect (end_work);
            progress.action_requested.connect ((a) => {
                end_work ();
                switch (a) {
                case ErrorAction.RETRY:
                    ops.retry ();
                    break;
                case ErrorAction.MAINTENANCE:
                    close_details ();
                    pages.visible_child_name = "maintenance";
                    break;
                case ErrorAction.UPDATES:
                    close_details ();
                    pages.visible_child_name = "updates";
                    refresh.begin (false);
                    break;
                default: break;
                }
            });

            details = new DetailsView (this);
            history = new HistoryView (this);
            content.add_named (history, "history");

            mode = new Gtk.Stack ();
            mode.hhomogeneous = false;
            mode.transition_type = Gtk.StackTransitionType.CROSSFADE;
            content.add_named (details, "details");
            mode.add_named (page_box, "pages");
            mode.add_named (progress, "progress");

            var back_action = new SimpleAction ("back", null);
            back_action.activate.connect (go_back);
            add_action (back_action);
            // Not Escape, since window accelerators run before the search entries get it.
            GtkCompat.set_accels (app, "win.back", { "<Alt>Left" });
            mode.vexpand = true;

            // Bars
            error_bar = new Gtk.InfoBar ();
            error_bar.message_type = Gtk.MessageType.ERROR;
            error_bar.show_close_button = true;
            error_label = new Gtk.Label ("");
            error_label.wrap = true;
            error_label.xalign = 0;
            ((Gtk.Container) GtkCompat.infobar_content (error_bar)).add (error_label);
            error_bar.response.connect (() => error_bar.revealed = false);
            error_bar.revealed = false;

            restart_bar = new Gtk.InfoBar ();
            restart_bar.message_type = Gtk.MessageType.WARNING;
            var restart_label = new Gtk.Label (_("Restart the computer to finish installing updates."));
            restart_label.wrap = true;
            restart_label.xalign = 0;
            ((Gtk.Container) GtkCompat.infobar_content (restart_bar)).add (restart_label);
            restart_bar.add_button (_("Restart Now"), 1);
            restart_bar.show_close_button = true;
            restart_bar.response.connect ((r) => {
                if (r == 1) restart ();
                restart_bar.revealed = false;
            });
            restart_bar.revealed = false;

            var vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            vbox.add (error_bar);
            vbox.add (restart_bar);
            vbox.add (mode);

            // Toast
            toast_label = new Gtk.Label ("");
            var toast_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            toast_box.get_style_context ().add_class ("app-notification");
            toast_box.add (toast_label);
            toast = new Gtk.Revealer ();
            toast.add (toast_box);
            toast.halign = Gtk.Align.CENTER;
            toast.valign = Gtk.Align.START;

            content_overlay.add_overlay (toast);
            add (vbox);
            show_all ();
            offer_sources ();
            // Adapt the layout to the width after each resize.
            size_allocate.connect ((a) => {
                // The window's own width includes the shadow, so use the content's.
                var child = get_child ();
                int w = child != null ? child.get_allocated_width () : get_allocated_width ();
                Idle.add (() => { Responsive.get_default ().update (w); return Source.REMOVE; });
            });
            pages.visible_child_name = "updates";
            // Updated earlier and not restarted since.
            restart_bar.revealed = RestartMarker.pending ();

            initial_load.begin ();
        }

        /* Opens a package file (a .flatpak bundle) on its own page, to install it. */
        public async void open_file (File file) {
            yield wait_ready ();
            try {
                var p = yield registry.open_file (file);
                // Shown alone: the file is what was asked for, not the same app from a source.
                yield show_details (p, p.state == PackageState.AVAILABLE ? AppGroup.single (p) : null);
            } catch (Error e) {
                show_error (_("Couldn't open %s: %s").printf (file.get_basename () ?? file.get_uri (), e.message));
            }
        }

        /* Opens a package page. Back returns to the list. */
        public async void show_details (Package p, AppGroup? group = null) {
            if (!ready || working) return;
            var b = registry.get_backend (p.pkg_ref.backend_id);
            if (b == null) return;
            try {
                AppGroup g = group ?? yield find_group (p);
                var d = yield b.get_details (p.pkg_ref);
                yield borrow_media (d, g);
                details.show_package (d.package, d, g);
                content.visible_child_name = "details";
                back_button.show ();
            } catch (Error e) {
                show_error (e.message);
            }
        }

        /* Looks for the same app in the other sources. */
        private async AppGroup find_group (Package p) {
            if (p.is_runtime) return AppGroup.single (p);
            var hits = yield registry.search (p.name);
            foreach (var g in AppGroup.group (hits, settings.source_order ())) {
                if (!g.contains_ref (p.pkg_ref)) continue;
                // Keep the given package, its state may be newer.
                for (int i = 0; i < g.members.length; i++)
                    if (PackageRef.equal (g.members[i].pkg_ref, p.pkg_ref)) g.members[i] = p;
                return g;
            }
            return AppGroup.single (p);
        }

        /* Fills in screenshots and description from another source if this one lacks them. */
        private async void borrow_media (PackageDetails d, AppGroup group) {
            foreach (var m in group.members) {
                if (d.screenshots.length > 0 && d.description != "" && d.developer != null) return;
                if (PackageRef.equal (m.pkg_ref, d.package.pkg_ref)) continue;
                var ob = registry.get_backend (m.pkg_ref.backend_id);
                if (ob == null) continue;
                try {
                    var o = yield ob.get_details (m.pkg_ref);
                    if (d.screenshots.length == 0 && o.screenshots.length > 0) {
                        d.screenshots = o.screenshots;
                        d.captions = o.captions;
                    }
                    if (d.description == "") d.description = o.description;
                    if (d.developer == null) d.developer = o.developer;
                } catch (Error e) { /* best effort */ }
            }
        }

        /* Leaves a details or history page. */
        private void close_details () {
            if (content.visible_child_name == "pages") return;
            content.visible_child_name = "pages";
            back_button.hide ();
            // A change made from the details page left the list behind it out of date.
            var name = pages.visible_child_name;
            if (name != null && stale.contains (name)) reload_page.begin (name);
        }

        /* Back goes one step inside the history page first. */
        private void go_back () {
            if (content.visible_child_name == "history" && history.go_back ()) return;
            close_details ();
        }

        public void show_history () {
            if (working) return;
            history.show_list ();
            content.visible_child_name = "history";
            back_button.show ();
        }

        /*
         * Reloads after a change or a check. Updates and Maintenance reload at
         * once since their counts are in the sidebar. Other pages reload now if
         * shown, or else when opened.
         */
        private GenericSet<string> stale = new GenericSet<string> (str_hash, str_equal);

        public async void reload_pages () {
            var t0 = get_monotonic_time ();
            yield updates.reload ();
            Util.report_slow ("updates page", t0);
            foreach (var name in new string[] { "installed", "browse", "firmware" }) {
                if (pages.visible_child_name == name && content.visible_child_name == "pages") yield reload_page (name);
                else stale.add (name);
            }
            maintenance.reload.begin ();
            yield refresh_details ();
        }

        private async void reload_page (string name) {
            stale.remove (name);
            var t0 = get_monotonic_time ();
            if (name == "installed") yield installed.reload ();
            else if (name == "browse") yield browse.reload ();
            else if (name == "firmware") yield firmware.reload ();
            Util.report_slow (name + " page", t0);
        }

        /* Shows the package page again after a change, or goes back if the package is gone. */
        private async void refresh_details () {
            var p = details.shown_package;
            if (content.visible_child_name != "details" || p == null) return;
            var b = registry.get_backend (p.pkg_ref.backend_id);
            try {
                var d = yield b.get_details (p.pkg_ref);
                var g = yield find_group (d.package);
                yield borrow_media (d, g);
                details.show_package (d.package, d, g);
            } catch (Error e) {
                close_details ();
            }
        }

        /* A source was enabled or disabled in Preferences. */
        private async void sources_changed () {
            foreach (var b in registry.get_backends (true))
                yield registry.set_enabled (b.id, settings.backend_enabled (b.id));
            offer_sources ();
            if (ready) yield reload_pages ();
        }

        /* Updates the source filters and the Firmware page to the enabled sources. */
        private void offer_sources () {
            firmware.visible = firmware.has_provider ();
            if (!firmware.visible && pages.visible_child_name == "firmware") pages.visible_child_name = "updates";
            bool flatpak = false, snap = false, third = false;
            foreach (var b in registry.get_backends ()) {
                if (b.source == SourceKind.FLATPAK) flatpak = true;
                if (b.source == SourceKind.SNAP) snap = true;
                foreach (var c in b.optional_catalogs ()) if (settings.catalog_enabled (c.id)) third = true;
            }
            foreach (var f in new SourceFilter[] { installed.filter, browse.filter }) {
                f.set_offered (SourceKinds.FLATPAK, flatpak);
                f.set_offered (SourceKinds.RUNTIMES, flatpak);
                f.set_offered (SourceKinds.SNAP, snap);
            }
            browse.filter.set_offered (SourceKinds.THIRD, third);   // Installed still shows them
            bool local = settings.show_local_builds;
            installed.filter.set_offered (SourceKinds.LOCAL, local);
            browse.filter.set_offered (SourceKinds.LOCAL, local);
        }

        /* Package data is loaded. Until then the Updates list may be the last session's. */
        private bool ready = false;
        private signal void became_ready ();

        /* Changes asked for during startup wait for it instead of being ignored. */
        private async void wait_ready () {
            if (ready) return;
            SourceFunc resume = wait_ready.callback;
            ulong id = became_ready.connect (() => Idle.add ((owned) resume));
            yield;
            disconnect (id);
        }

        private string loading_text () {
            var names = registry.loading_names ();
            return names.length == 0 ? "" : _("Loading %s…").printf (string.joinv (", ", names));
        }

        /* Reloads Installed and Browse once for several backends finishing close together. */
        private uint partial_id = 0;
        private void queue_partial_reload () {
            if (partial_id != 0) return;
            partial_id = Timeout.add (120, () => {
                partial_id = 0;
                reload_browsing.begin ();
                return Source.REMOVE;
            });
        }

        /* The pages that list packages: now if shown, else when opened. */
        private async void reload_browsing () {
            foreach (var name in new string[] { "installed", "browse" }) {
                if (pages.visible_child_name == name && content.visible_child_name == "pages") yield reload_page (name);
                else stale.add (name);
            }
        }

        private async void initial_load () {
            // Check on start only if it needs no password.
            bool check = settings.check_on_start && registry.can_refresh_silently ();
            // Show the last session's updates while loading.
            var snap = Snapshot.load ();
            if (snap != null) updates.show_snapshot (snap); else updates.show_loading (check);
            if (check) {
                set_spinning (true);
                refresh_action.set_enabled (false);
                set_checking (true);
            } else {
                set_busy_bar (true);
            }
            // Installed and Browse show each backend's packages as soon as it's
            // loaded; a slow one (fwupd, the Snap Store) doesn't hold up the rest.
            // Updates keeps the last session's list until all are in.
            ulong partial = registry.backend_loaded.connect (() => {
                busy_bar.tooltip_text = loading_text ();
                queue_partial_reload ();
            });
            busy_bar.tooltip_text = loading_text ();
            var t0 = get_monotonic_time ();
            yield registry.load_all ();
            registry.disconnect (partial);
            busy_bar.tooltip_text = null;
            var busy = registry.first_busy ();
            if (busy != null) {
                var text = busy.busy_message ();
                show_error (text != "" ? text
                    : _("Another package manager (%s) is running. Changes will wait until it finishes.").printf (busy.tool_name ()));
            }
            yield reload_pages ();
            Util.report_slow ("startup", t0);
            watch_background_checks ();
            ready = true;
            became_ready ();
            // Show the loaded list now. The check continues in the background.
            updates.release ();
            if (check) yield refresh (true); else set_busy_bar (false);
            if (Environment.get_variable ("SOLUS_SM_SMOKE") != null) yield smoke_test ();
        }

        /*
         * SOLUS_SM_SMOKE=1 (the ui-smoke test) visits every page, searches,
         * opens a details page, runs an update and quits.
         */
        private async void smoke_test () {
            string[] pages_order = { "browse", "installed", "maintenance", "updates" };
            foreach (var name in pages_order) {
                pages.visible_child_name = name;
                yield pause (150);
            }
            pages.visible_child_name = "browse";
            yield browse.search_now ("gimp");
            yield pause (100);   // rows are made after layout
            var g = browse.first_result ();
            if (g == null) { print ("smoke: no search result\n"); Process.exit (1); }
            print ("smoke: gimp has %u source(s)\n", g.members.length);
            if (g.members.length != 2) { print ("smoke: expected Solus + Flathub merged\n"); Process.exit (1); }
            yield show_details (g.primary, g);
            yield pause (200);
            close_details ();
            pages.visible_child_name = "updates";
            yield refresh (false);
            print ("smoke: refresh done\n");
            var acts = updates.smoke_actions ();
            try {
                var plans = yield registry.plan (acts);
                yield ops.run_confirmed (plans, Operation.UPDATE);
            } catch (Error e) {
                print ("smoke: plan failed: %s\n", e.message);
                Process.exit (1);
            }
            print ("smoke: update ran, %d action(s)\n", acts.length);
            yield pause (200);
            print ("smoke: OK\n");
            destroy ();   // tears every page down, as closing the window does; the app quits with it
        }

        private async void pause (uint ms) {
            Timeout.add (ms, pause.callback);
            yield;
        }

        /* Checks for updates. No password with the installed refresh helper. */
        private async void refresh (bool automatic) {
            if (!ready || working || refreshing) return;
            refreshing = true;
            refresh_action.set_enabled (false);
            set_spinning (true);
            set_checking (true);
            var sink = new LogSink ();
            try {
                yield registry.refresh_all (sink);
                settings.last_check = new DateTime.now_utc ().to_unix ();
                yield reload_pages ();
                // The page shows the result.
            } catch (BackendError.NOT_AUTHORIZED e) {
                if (!automatic) show_toast (_("Check canceled"));
            } catch (Error e) {
                var info = ErrorInfo.explain (e, sink.log_lines ());
                show_error (_("Couldn't check for updates: %s").printf (info.hint != "" ? info.title + ". " + info.hint : e.message));
                yield updates.reload ();
            }
            set_spinning (false);
            refreshing = false;
            set_checking (false);
            updates.release ();
            refresh_action.set_enabled (!working);
            refresh_finished ();
        }

        /* Operations, through the controller */

        public async void apply (PackageAction[] actions_in, Operation op) {
            PackageAction[] actions = actions_in;   // async methods don't copy array parameters
            yield wait_ready ();
            yield ops.apply (actions, op);
        }

        public async void run_task (MaintenanceTask task, TaskEstimate? est) {
            yield wait_ready ();
            yield ops.run_task (task, est);
        }

        public async void run_rollback (HistoryProvider hp, HistoryEntry entry) {
            yield wait_ready ();
            yield ops.run_rollback (hp, entry);
        }

        /* The progress screen was closed. */
        private void end_work () {
            ops.end_work ();
            mode.visible_child_name = "pages";
            refresh_action.set_enabled (!refreshing);
            // begin_work hid it.
            back_button.visible = content.visible_child_name != "pages";
        }

        /*
         * eopkg installs can pull in newer dependencies, which with pending
         * updates is a partial upgrade. So installs wait for the updates.
         */
        public bool install_blocked (Package p) {
            return p.state == PackageState.AVAILABLE && updates.pending_for (p.pkg_ref.backend_id) > 0;
        }

        /* Shows a dialog and waits for its answer. */

        /* A list in a dialog, cut after `max` lines with "… and N more". */
        private static string listed (string[] lines, int max) {
            var b = new StringBuilder ();
            for (int i = 0; i < lines.length; i++) {
                if (i == max) {
                    int more = lines.length - max;
                    b.append ("  " + ngettext ("… and %d more", "… and %d more", more).printf (more) + "\n");
                    break;
                }
                b.append ("  • %s\n".printf (lines[i]));
            }
            return b.str;
        }

        /* OperationView */

        public async bool confirm_plans (Plan[] plans, Operation op, out GenericArray<Package> also_remove) {
            var dlg = new PlanDialog (this, plans, op);
            var r = yield Util.run_dialog (dlg);
            also_remove = dlg.chosen_unneeded ();
            dlg.destroy ();
            return r == Gtk.ResponseType.ACCEPT;
        }

        public async bool offer_updates_first (Backend backend, int pending) {
            var who = backend.short_name ();
            return yield Util.ask (this, Gtk.MessageType.INFO, _("Blocked by pending %s updates").printf (who),
                ngettext ("%d %s update is waiting. Installing now could leave the system partly updated.",
                          "%d %s updates are waiting. Installing now could leave the system partly updated.",
                          pending).printf (pending, who),
                _("Go to Updates"), false);
        }

        public async bool confirm_task (MaintenanceTask task, TaskEstimate? est) {
            var body = new StringBuilder (task.description);
            if (est != null && est.reclaimable_bytes > 0)
                body.append ("\n\n" + _("This frees about %s.").printf (Format.size ((int64) est.reclaimable_bytes)));
            if (est != null && est.items.length > 0)
                body.append ("\n\n" + _("Will be removed:") + "\n" + listed (est.items, 25));
            return yield Util.ask (this, Gtk.MessageType.QUESTION, "%s?".printf (task.title), body.str,
                              Format.task_action (task.impact).replace ("…", ""), task.impact == TaskImpact.REVIEW);
        }

        public async bool confirm_rollback (HistoryEntry entry, RollbackCheck check) {
            string[] lines = {};
            foreach (var c in check.undone)
                lines += c.before == "" ? _("%s: removed").printf (c.name) : _("%s: back to %s").printf (c.name, c.before);
            var body = new StringBuilder (_("This undoes that change and everything after it."));
            body.append ("\n\n").append (listed (lines, 12));
            if (check.needed > 0) {
                body.append ("\n");
                if (check.cached == check.needed)
                    body.append (ngettext ("The %d older package is in the package cache.", "All %d older packages are in the package cache.", check.needed).printf (check.needed));
                else
                    body.append (ngettext ("%d of %d older package is in the package cache. The rest are downloaded if still available.", "%d of %d older packages are in the package cache. The rest are downloaded if still available.", check.needed).printf (check.cached, check.needed));
            }
            return yield Util.ask (this, Gtk.MessageType.WARNING,
                              _("Roll back to before %s?").printf (OperationRow.summary (entry).split (" · ")[0]), body.str,
                              _("Roll Back"), true);
        }

        public ProgressSink begin_work (string title, string icon) {
            back_button.hide ();
            refresh_action.set_enabled (false);
            error_bar.revealed = false;
            progress.begin (title, icon);
            mode.visible_child_name = "progress";
            return progress;
        }

        public void add_steps (string title, PlanStep[] steps) { progress.add_section (title, steps); }
        public void track (Transaction t, int index) { progress.track (t, index); }
        public void finish_work (string title, string? note) { progress.finish (true, title, note); }
        public void fail_work (ErrorInfo info) { progress.fail (info); }
        public string[] work_log () { return progress.log_lines (); }
        public int pending_updates (string backend_id) { return updates.pending_for (backend_id); }
        public async void reload () { yield reload_pages (); }

        public void show_updates () {
            close_details ();
            pages.visible_child_name = "updates";
        }

        public void restart_needed () {
            restart_bar.revealed = true;
            RestartMarker.set ();
        }

        /* Opens a page from the command line unless something is running. */
        public void show_page (string name) {
            if (working) return;
            close_details ();
            pages.visible_child_name = name;
        }

        public void show_error (string msg) {
            error_label.label = msg;
            error_bar.revealed = true;
        }

        private void load_colors (Gtk.CssProvider p) {
            var b = new StringBuilder ();
            foreach (var k in Settings.COLOR_KINDS) {
                var c = settings.color (k);
                if (c == "") continue;
                b.append (".sm-badge.src-%s { background-color: alpha(%s, 0.28); }\n".printf (k, c));
            }
            try { p.load_from_data (b.str); } catch (Error e) { warning ("colors: %s", e.message); }
        }

        /* Reloads after a source change. */
        /* The background check refreshed the package lists: load them again. */
        private FileMonitor? check_monitor = null;
        private uint check_reload_id = 0;

        private void watch_background_checks () {
            try {
                check_monitor = File.new_for_path (Snapshot.check_stamp_path ()).monitor_file (FileMonitorFlags.NONE);
            } catch (Error e) {
                debug ("not watching background checks: %s", e.message);
                return;
            }
            check_monitor.changed.connect ((f, o, ev) => {
                if (ev != FileMonitorEvent.CHANGES_DONE_HINT && ev != FileMonitorEvent.CREATED
                    && ev != FileMonitorEvent.CHANGED) return;
                // One reload for the several events a write makes.
                if (check_reload_id != 0) Source.remove (check_reload_id);
                check_reload_id = Timeout.add (800, () => {
                    check_reload_id = 0;
                    after_background_check.begin ();
                    return Source.REMOVE;
                });
            });
        }

        private async void after_background_check () {
            // During an update or check the app reloads when it's done anyway.
            if (!ready || busy) return;
            debug ("background check finished, reloading");
            yield registry.load_all ();
            if (busy) return;
            yield reload_pages ();
        }

        public async void reload_after_sources () {
            yield reload_pages ();
        }


        public void show_toast (string msg) {
            toast_label.label = msg;
            toast.reveal_child = true;
            if (toast_id != 0) Source.remove (toast_id);
            toast_id = Timeout.add_seconds (3, () => { toast.reveal_child = false; toast_id = 0; return Source.REMOVE; });
        }

        private void restart () {
            try {
                Process.spawn_command_line_async ("systemctl reboot");
            } catch (Error e) {
                show_error (_("Could not restart: %s").printf (e.message));
            }
        }
    }
}
