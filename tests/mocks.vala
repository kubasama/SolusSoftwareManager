/* Fake backends for the tests and the sol-sm-mock demo app. */
namespace SolSM.Mock {

    public Package pkg (string backend, SourceKind src, string id, string name,
                        PackageState state = PackageState.INSTALLED) {
        var p = new Package (new PackageRef (backend, id), src, name);
        p.source_key = src == SourceKind.SYSTEM ? "solus" : src == SourceKind.FLATPAK ? "flatpak"
                     : src == SourceKind.SNAP ? "snap" : "";
        p.state = state;
        p.summary = "Summary of " + name;
        if (name == "glibc" || name == "linux-current" || name == "mesalib")
            p.removal_block = RemovalBlock.BASE_SYSTEM;
        if (state != PackageState.AVAILABLE) p.installed_version = "1.0";
        if (state != PackageState.INSTALLED) p.available_version = "1.1";
        if (state != PackageState.AVAILABLE) {
            // Dates derived from the name, so they're the same on every run.
            uint h = str_hash (name);
            int64 now = 1796400000;   // early December 2026
            p.installed_at = now - (int64) (h % 900) * 86400;
            p.updated_at = int64.min (now, p.installed_at + (int64) ((h / 900) % 400) * 86400);
        }
        return p;
    }

    /* An empty Solus-like backend with all-or-nothing updates and a Third Party group. */
    public MockBackend solus_backend () {
        var b = new MockBackend ("mock-solus", SourceKind.SYSTEM);
        b.title = "Solus";
        b.configures = true;
        b.note = "Can't be updated separately.";
        b.together = true;
        b.needs_current_system = true;
        var tp = new UpdateGroupInfo ("3rd-party", "Third Party");
        tp.note = "Built on this computer from the vendor's download.";
        tp.source = SourceKind.SYSTEM;
        b.extra_groups = { tp };
        b.catalogs = { new CatalogInfo ("3rd-party", "Third Party") };
        // As eopkg and the Third Party recipes describe themselves.
        var repo = new SourceOption ("solus", "Solus");
        repo.summary = "Apps from the Solus repository.";
        repo.filter_label = "Solus repository";
        repo.switch_kind = SourceSwitch.FIXED;
        repo.rank = 0;
        var local = new SourceOption ("local", "Local");
        local.summary = "Apps installed locally.";
        local.installed_label = "Local packages";
        local.in_browse = false;
        local.badge_label = "local";
        local.switch_kind = SourceSwitch.LOCAL_BUILDS;
        local.rank = 10;
        local.color = "#9141ac";
        var third = new SourceOption ("third", "Third Party");
        third.summary = "Additional apps from vendors' downloads.";
        third.badge_label = "third party";
        third.switch_kind = SourceSwitch.CATALOG;
        third.catalog_id = "3rd-party";
        third.rank = 40;
        third.color = "#e5a50a";
        third.warning = "Deprecated by Solus. Use the Flatpak or Solus package instead where available.";
        third.warning_label = "Deprecated";
        third.help_url = "https://help.getsol.us/docs/user/software/third-party/";
        third.help_label = "More in the Solus Help Center";
        b.options = { repo, local, third };
        return b;
    }

    public MockBackend flatpak_backend () {
        var b = new MockBackend ("mock-flatpak", SourceKind.FLATPAK);
        b.title = "Flatpak";
        b.note = "Runtimes are updated along with their apps.";
        var apps = new SourceOption ("flatpak", "Flatpak");
        apps.summary = "Apps from Flathub and other Flatpak remotes.";
        apps.installed_label = "Flatpak apps";
        apps.rank = 20;
        apps.color = "#4a86cf";
        var runtimes = new SourceOption ("runtimes", "Flatpak runtimes");
        runtimes.in_browse = false;
        runtimes.in_preferences = false;
        runtimes.rank = 21;
        runtimes.color_of = "flatpak";
        b.options = { apps, runtimes };
        return b;
    }

    public MockBackend snap_backend () {
        var b = new MockBackend ("mock-snap", SourceKind.SNAP);
        b.title = "Snap";
        var o = new SourceOption ("snap", "Snap");
        o.summary = "Apps from the Snap Store.";
        o.badge_label = "snap";
        o.rank = 30;
        o.color = "#82bea0";
        b.options = { o };
        return b;
    }

    /* The Updates page groups of the three demo backends, in the app's order. */
    public UpdateGroupInfo[] demo_groups () {
        UpdateGroupInfo[] r = {};
        foreach (var b in new MockBackend[] { solus_backend (), flatpak_backend (), snap_backend () })
            foreach (var g in b.update_groups ()) r += g;
        return r;
    }

    /* A Third Party app (built from a recipe). */
    public Package third_party_update (string name) {
        var p = solus_update (name, 0);
        p.origin = "3rd-party";
        p.source_key = "third";
        p.size_unknown = true;
        p.update_group = "3rd-party";
        return p;
    }

    /* A Solus package update. */
    public Package solus_update (string name, uint64 size = 1000000) {
        var p = pkg ("mock-solus", SourceKind.SYSTEM, name, name, PackageState.UPDATABLE);
        p.origin = "Solus";
        p.download_size = size;
        return p;
    }

    /* A Flatpak app. runtime is like "org.kde.Platform/x86_64/6.9". */
    public Package flatpak_app (string app_id, string name, string? runtime,
                                PackageState state = PackageState.UPDATABLE, string inst = "system") {
        var p = pkg ("mock-flatpak", SourceKind.FLATPAK, "%s:app/%s/x86_64/stable".printf (inst, app_id), name, state);
        p.appstream_id = app_id;
        p.launchable = app_id + ".desktop";
        p.runtime = runtime;
        p.origin = "flathub (%s)".printf (inst);
        return p;
    }

    /* A Flatpak runtime or extension, key like "org.kde.Platform.Locale/x86_64/6.9". */
    public Package flatpak_runtime (string key, PackageState state = PackageState.UPDATABLE) {
        var name = key.split ("/")[0];
        var p = pkg ("mock-flatpak", SourceKind.FLATPAK, "system:runtime/" + key, name, state);
        p.is_runtime = true;
        p.source_key = "runtimes";
        p.appstream_id = name;
        p.origin = "flathub (system)";
        return p;
    }

    /* A snap from the Snap Store. */
    public Package snap_pkg (string name, string title, PackageState state = PackageState.UPDATABLE) {
        var p = pkg ("mock-snap", SourceKind.SNAP, name, title, state);
        p.appstream_id = name;
        p.origin = "Snap Store";
        return p;
    }

    public class MockBackend : Object, Backend, MaintenanceProvider, HistoryProvider, SourceProvider, FileProvider {
        private string _id;
        private SourceKind _source;
        public string     id           { get { return _id; } }
        private string _display;
        public string     display_name { get { return _display; } }
        public SourceKind source       { get { return _source; } }

        /* Package files, like the real backend of the same kind. Opening one is not simulated. */
        public string file_format () { return _source == SourceKind.FLATPAK ? "Flatpak" : "eopkg"; }
        public string[] file_types () {
            switch (_source) {
            case SourceKind.SYSTEM:  return { "application/x-eopkg" };
            case SourceKind.FLATPAK: return { "application/vnd.flatpak", "application/vnd.flatpak.ref" };
            default:                 return {};
            }
        }
        public string[] file_suffixes () {
            switch (_source) {
            case SourceKind.SYSTEM:  return { ".eopkg" };
            case SourceKind.FLATPAK: return { ".flatpak", ".flatpakref" };
            default:                 return {};
            }
        }
        public async Package open_file (File file, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED ("mock: no package files");
        }

        public GenericArray<Package> pkgs = new GenericArray<Package> ();
        /* Packages only known to get_details, such as up-to-date devices. */
        public GenericArray<Package> detail_only = new GenericArray<Package> ();
        /* Fail with LOCKED this many times before running. */
        public int locked_attempts = 0;
        public async Notice[] notices () {
            var text = Environment.get_variable ("SOL_SM_MOCK_NOTICE");
            return text != null && source == SourceKind.SYSTEM ? new Notice[] { new Notice (text) } : new Notice[] {};
        }
        /* The next execute () finds out it would also remove this. */
        public Package? surprise = null;
        /* Every plan needs this one too. */
        public Package? also_installs = null;
        /* Milliseconds per simulated step, 0 for no delay. */
        public uint step_ms = 0;
        /* Every call, for assertions, like "plan firefox". */
        public GenericArray<string> calls = new GenericArray<string> ();

        /* Update group settings, see Backend. */
        public bool together = false;
        public bool needs_current_system = false;
        public string? title = null;
        public string note = "";
        /* Extra update groups, like eopkg's Third Party. */
        public UpdateGroupInfo[] extra_groups = {};
        /* Optional catalogs, like Third Party. Their packages are only searched when enabled. */
        public CatalogInfo[] catalogs = {};
        public GenericArray<Package> catalog_pkgs = new GenericArray<Package> ();
        private bool catalog_on = false;
        /* Packages left unneeded by removing the key, like 0ad and 0ad-data. */
        public HashTable<string, Package> leaves_unneeded = new HashTable<string, Package> (str_hash, str_equal);

        public CatalogInfo[] optional_catalogs () { return catalogs; }
        /* Its kinds of source, null for the default one. */
        public SourceOption[]? options = null;
        public SourceOption[] source_options () {
            return options ?? new SourceOption[] { new SourceOption (id, short_name ()) };
        }
        public void set_catalog_enabled (string id, bool on) { catalog_on = on; }

        public MockBackend (string id, SourceKind source) {
            _id = id;
            _display = "Mock " + id;
            _source = source;
        }

        public bool updates_all_or_nothing () { return together; }
        public bool installs_need_current_system () { return needs_current_system; }
        public string short_name () { return title ?? display_name; }
        // The demo system backend stands in for eopkg on Solus.
        public AboutLine[] about_lines () {
            return source == SourceKind.SYSTEM ? new AboutLine[] { new AboutLine ("Not affiliated with or endorsed by the Solus team.") }
                                               : new AboutLine[0];
        }
        public string tool_name () { return source == SourceKind.SYSTEM ? "eopkg" : short_name (); }
        public string obsolete_note () { return source == SourceKind.SYSTEM ? "Solus has retired this package." : "Retired."; }
        public bool can_be_disabled () { return source != SourceKind.SYSTEM; }
        public bool can_remove () { return source != SourceKind.FIRMWARE; }
        public string updates_note () { return note; }

        public UpdateGroupInfo[] update_groups () {
            var g = new UpdateGroupInfo (id, short_name ());
            g.note = note;
            g.all_or_nothing = together;
            g.source = source;
            UpdateGroupInfo[] r = { g };
            foreach (var x in extra_groups) r += x;
            return r;
        }

        public bool is_available () { return true; }
        public async void load (Cancellable? c = null) throws Error {
            calls.add ("load");
            // SOL_SM_MOCK_LOAD_MS simulates slow package databases.
            var slow = Environment.get_variable ("SOL_SM_MOCK_LOAD_MS");
            if (slow != null) { Timeout.add (int.parse (slow), load.callback); yield; }
        }

        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            calls.add ("refresh");
            yield wait ();
            // SOL_SM_MOCK_REFRESH_MS simulates a slow update check.
            var slow = Environment.get_variable ("SOL_SM_MOCK_REFRESH_MS");
            if (slow != null) { Timeout.add (int.parse (slow), refresh.callback); yield; }
        }

        private async void wait () {
            if (step_ms == 0) { Idle.add (wait.callback); yield; return; }
            Timeout.add (step_ms, wait.callback);
            yield;
        }

        public async GenericArray<Package> list_installed (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            foreach (var p in pkgs) if (p.state != PackageState.AVAILABLE) r.add (p);
            return r;
        }

        public async GenericArray<Package> list_updates (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            // SOL_SM_MOCK_NO_UPDATES=1 shows no updates.
            if (Environment.get_variable ("SOL_SM_MOCK_NO_UPDATES") != null) return r;
            foreach (var p in pkgs) if (p.state == PackageState.UPDATABLE) r.add (p);
            return r;
        }

        public async GenericArray<Package> search (string q, Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            var lq = q.down ();
            foreach (var p in pkgs)
                if (!p.is_runtime && (lq in p.name.down () || lq in p.summary.down ()
                    || (p.appstream_id != null && lq in p.appstream_id.down ()))) r.add (p);
            if (catalog_on)
                foreach (var p in catalog_pkgs) if (lq in p.name.down () || lq in p.summary.down ()) r.add (p);
            return r;
        }

        public async PackageDetails get_details (PackageRef r, Cancellable? c = null) throws Error {
            var all = new GenericArray<Package> ();
            foreach (var p in pkgs) all.add (p);
            foreach (var p in catalog_pkgs) all.add (p);
            foreach (var p in detail_only) all.add (p);
            foreach (var p in all) {
                if (!PackageRef.equal (p.pkg_ref, r)) continue;
                var d = new PackageDetails (p);
                d.description = "Description of " + p.name + ".";
                return d;
            }
            throw new BackendError.NOT_FOUND ("%s", r.to_string ());
        }

        public async Plan plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            var plan = new Plan (id);
            foreach (var a in actions) {
                calls.add ("plan " + a.pkg_ref.id);
                plan.requested.add (a);
                var d = yield get_details (a.pkg_ref, c);
                switch (a.kind) {
                case ActionKind.INSTALL: plan.to_install.add (d.package); break;
                case ActionKind.REMOVE:
                    plan.to_remove.add (d.package);
                    var u = leaves_unneeded.lookup (a.pkg_ref.id);
                    bool also = false;
                    foreach (var x in actions) also |= x.pkg_ref.id == (u != null ? u.pkg_ref.id : "");
                    if (u != null && !also) plan.unneeded.add (u);
                    break;
                default:                 plan.to_upgrade.add (d.package); break;
                }
                plan.download_size += d.package.download_size;
                plan.needs_reboot |= d.package.needs_reboot;
            }
            if (also_installs != null) plan.to_install.add (also_installs);
            return plan;
        }

        /* Downloads three files at a time with per-file progress, like current eopkg. */
        public async void execute (Plan plan, ProgressSink sink, Cancellable? c = null) throws Error {
            calls.add ("execute %u".printf (plan.to_install.length + plan.to_upgrade.length + plan.to_remove.length));
            if (locked_attempts-- > 0) throw new BackendError.LOCKED ("eopkg is locked");
            if (surprise != null) {
                plan.to_remove.add (surprise);
                plan.warn (WarningKind.ALSO_NEEDED, { surprise.name });
                surprise = null;
                throw new BackendError.PLAN_CHANGED ("more than planned");
            }
            var work = new GenericArray<Package> ();
            foreach (var p in plan.to_install) work.add (p);
            foreach (var p in plan.to_upgrade) work.add (p);

            if (plan.to_remove.length > 0) {
                sink.set_phase (Phase.REMOVING);
                int n = 0;
                foreach (var p in plan.to_remove) {
                    sink.set_counts (++n, (int) plan.to_remove.length);
                    sink.set_current_item (p.name);
                    yield wait ();
                }
            }
            if (work.length > 0) sink.set_phase (Phase.DOWNLOADING);
            sink.set_counts (0, (int) work.length);
            int fetched = 0;
            int64 total = 0;
            foreach (var p in work) total += (int64) uint64.max (p.download_size, 1);
            int64 done_all = 0;
            for (int i = 0; i < work.length; i += 3) {
                int end = int.min (i + 3, (int) work.length);
                for (int k = i; k < end; k++) sink.item_started (work[k].name, (int64) uint64.max (work[k].download_size, 1));
                for (int step = 1; step <= 4; step++) {
                    for (int k = i; k < end; k++) {
                        int64 sz = (int64) uint64.max (work[k].download_size, 1);
                        sink.item_progress (work[k].name, sz * step / 4);
                        done_all += sz / 4;
                    }
                    sink.set_progress (double.min (1.0, (double) done_all / total));
                    yield wait ();
                }
                for (int k = i; k < end; k++) { sink.item_finished (work[k].name); sink.set_counts (++fetched, (int) work.length); }
            }

            // SOL_SM_MOCK_FAIL="[Errno 28] No space left on device" shows the failure screen.
            var fail = Environment.get_variable ("SOL_SM_MOCK_FAIL");
            if (fail != null) {
                sink.log_line ("[error] " + fail);
                throw new BackendError.FAILED ("eopkg failed (exit 1)");
            }

            if (work.length > 0) sink.set_phase (Phase.INSTALLING);
            for (int i = 0; i < work.length; i++) {
                var p = work[i];
                sink.set_counts (i + 1, (int) work.length);
                sink.set_current_item ("%s %s".printf (p.name, p.available_version ?? ""));
                sink.set_progress ((double) (i + 1) / work.length);
                sink.log_line ("upgraded " + p.name);
                p.state = PackageState.INSTALLED;
                p.installed_version = p.available_version ?? p.installed_version;
                yield wait ();
            }
            foreach (var p in plan.to_remove) {
                p.state = PackageState.AVAILABLE;
                sink.log_line ("removed " + p.name);
            }
            if (!configures) return;
            // Named triggers without a total, like usysconf.
            sink.set_phase (Phase.CONFIGURING);
            sink.set_progress (-1);
            int n = 0;
            foreach (var t in new string[] { "Updating icon theme cache: hicolor", "Updating desktop database",
                                             "Updating manpages database" }) {
                sink.set_current_item (t);
                sink.set_counts (++n, 0);
                sink.log_line (" [\u2713] %s    success".printf (t));
                yield wait ();
            }
        }

        /* Runs system triggers after every change, like Solus. */
        public bool configures = false;

        public PlanStep[] plan_steps (Plan p) {
            PlanStep[] r = {};
            if (p.to_remove.length > 0) r += new PlanStep (Phase.REMOVING);
            if (p.to_install.length + p.to_upgrade.length > 0) {
                r += new PlanStep (Phase.DOWNLOADING);
                r += new PlanStep (Phase.INSTALLING);
            }
            if (configures && r.length > 0) r += new PlanStep (Phase.CONFIGURING);
            return r;
        }

        public GenericArray<MaintenanceTask> tasks = new GenericArray<MaintenanceTask> ();

        /* Sources kept in memory, in priority order. */
        public GenericArray<PackageSource> sources = new GenericArray<PackageSource> ();

        public async GenericArray<PackageSource> list_sources (Cancellable? c = null) throws Error { return sources; }
        public SourceFormInfo source_form () {
            var f = new SourceFormInfo ();
            f.list_title = short_name () + " sources";
            f.add_title = short_name () + " source";
            f.highest_priority_first = f.per_user = source == SourceKind.FLATPAK;
            f.can_edit = true;
            f.can_edit_title = source == SourceKind.FLATPAK;
            if (source == SourceKind.FIRMWARE) {   // fwupd remotes can only be switched on and off
                f.list_title = "Firmware sources";
                f.can_add = f.can_remove = f.can_reorder = f.can_edit = f.can_edit_title = false;
            }
            return f;
        }
        public async void add_source (string name, string url, ProgressSink s, Cancellable? c = null) throws Error {
            calls.add ("add_source " + name);
            sources.add (new PackageSource (id, name, url));
            yield wait ();
        }
        public async void remove_source (string name, ProgressSink s, Cancellable? c = null) throws Error {
            calls.add ("remove_source " + name);
            for (int i = 0; i < sources.length; i++) if (sources[i].name == name) { sources.remove_index (i); break; }
        }
        public async void set_source_enabled (string name, bool en, ProgressSink s, Cancellable? c = null) throws Error {
            calls.add ("enable %s %s".printf (name, en.to_string ()));
            foreach (var x in sources) if (x.name == name) x.enabled = en;
            yield wait ();
        }
        public async void edit_source (string name, string url, string? title, ProgressSink s, Cancellable? c = null) throws Error {
            calls.add ("edit %s %s %s".printf (name, url, title ?? "-"));
            foreach (var x in sources) if (x.name == name) { x.url = url; if (title != null) x.title = title; }
            yield wait ();
        }
        public async void set_source_priority (string name, int prio, ProgressSink s, Cancellable? c = null) throws Error {
            calls.add ("priority %s %d".printf (name, prio));
            PackageSource? m = null;
            for (int i = 0; i < sources.length; i++) if (sources[i].name == name) { m = sources[i]; sources.remove_index (i); break; }
            if (m == null) return;
            if (source == SourceKind.FLATPAK) { m.priority = prio; sources.add (m); }
            else sources.insert (int.min (prio, (int) sources.length), m);
        }

        /* History, newest first, and the last rollback request. */
        public GenericArray<HistoryEntry> history = new GenericArray<HistoryEntry> ();
        public int rolled_back_to = -1;

        public async GenericArray<HistoryEntry> list_history (Cancellable? c = null) throws Error { return history; }

        public async RollbackCheck check_rollback (HistoryEntry entry, Cancellable? c = null) throws Error {
            var r = new RollbackCheck ();
            foreach (var e in history) {
                if (e.id < entry.id) break;
                foreach (var ch in e.changes) { r.undone.add (ch); if (ch.before != "") r.needed++; }
            }
            r.cached = r.needed / 2;
            return r;
        }

        public async void roll_back (HistoryEntry entry, ProgressSink sink, Cancellable? c = null) throws Error {
            calls.add ("roll_back %d".printf (entry.id));
            rolled_back_to = entry.id - 1;
            sink.set_phase (Phase.INSTALLING);
            yield wait ();
        }
        public MaintenanceTask[] get_maintenance_tasks () {
            MaintenanceTask[] r = {};
            foreach (var t in tasks) r += t;
            return r;
        }
    }

    /* A cleanup task that frees a fixed amount. */
    public class MockTask : Object, MaintenanceTask {
        private string _id; private string _title; private uint64 bytes; private TaskImpact _impact;
        private string? result = null;
        public bool restart = false;
        public bool needs_restart () { return restart; }
        public MockTask (string id, string title, uint64 bytes, TaskImpact impact = TaskImpact.SAFE) {
            _id = id; _title = title; this.bytes = bytes; _impact = impact;
        }
        public TaskCategory category {
            get { return _impact == TaskImpact.REPAIR || _impact == TaskImpact.RUN ? TaskCategory.REPAIR : TaskCategory.FREE_SPACE; }
        }
        private bool frees_space () { return category == TaskCategory.FREE_SPACE; }
        public string     id          { get { return _id; } }
        public string     title       { get { return _title; } }
        public string     description { get { return "Demo task."; } }
        public TaskImpact impact      { get { return _impact; } }
        public string? outcome () { return result; }
        public bool       needs_root  { get { return false; } }
        public async TaskEstimate estimate (Cancellable? c = null) throws Error {
            var e = new TaskEstimate ();
            e.reclaimable_bytes = bytes;
            e.summary = result ?? (bytes > 0 ? "Demo data" : (frees_space () ? "None found" : "Not checked yet"));
            return e;
        }
        public async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            bytes = 0;
            if (!frees_space ()) result = "All 12 packages are intact.";
        }
    }

    /* Three Solus updates, one of them needing a restart. */
    public MockBackend three_updates () {
        var b = new MockBackend ("mock", SourceKind.SYSTEM);
        foreach (var n in new string[] { "firefox", "linux-current", "gimp" }) {
            var p = pkg ("mock", SourceKind.SYSTEM, n, n, PackageState.UPDATABLE);
            p.download_size = 10 * 1024 * 1024;
            p.needs_reboot = n.has_prefix ("linux-");
            b.pkgs.add (p);
        }
        return b;
    }

    /* Data for the demo app and the smoke test. */
    public MockBackend solus_demo () {
        var b = solus_backend ();
        b.step_ms = 250;
        string[] names = { "akonadi", "akonadi-mime", "appstream-catalog", "at-spi2", "at-spi2-32bit", "blender",
                           "firefox", "glibc", "gimp", "linux-current", "mesalib", "openssl" };
        foreach (var n in names) {
            var p = solus_update (n, 2000000 + n.length * 3100000);
            p.is_security = n == "openssl" || n == "firefox";
            p.needs_reboot = n == "glibc" || n == "linux-current" || n == "mesalib";
            if (n == "blender") { p.appstream_id = "org.blender.Blender"; p.launchable = "org.blender.Blender.desktop"; }
            b.pkgs.add (p);
        }
        b.tasks.add (new MockTask ("mock.cache", "Clear package cache", 1400000000));
        var solus = new PackageSource ("mock-solus", "Solus", "https://cdn.getsol.us/repo/unstable/eopkg-index.xml.xz");
        solus.essential = true;
        b.sources.add (solus);
        var local = new PackageSource ("mock-solus", "Local", "file:///home/me/repo/eopkg-index.xml.xz");
        local.enabled = false;
        b.sources.add (local);
        b.tasks.add (new MockTask ("mock.orphans", "Remove unneeded packages", 0));
        b.tasks.add (new MockTask ("mock.verify", "Check installed packages", 0, TaskImpact.REPAIR));
        b.tasks.add (new MockTask ("mock.rebuild-db", "Rebuild the package database", 0, TaskImpact.RUN));
        b.tasks.add (new MockTask ("mock.system-triggers", "Run the system triggers again", 0, TaskImpact.RUN));
        b.tasks.add (new MockTask ("mock.boot-update", "Update the boot menu", 0, TaskImpact.RUN));
        string[] days = { "2026-11-28T02:10:00", "2026-11-21T19:40:00", "2026-11-20T18:02:00", "2026-11-14T20:15:00" };
        for (int i = 0; i < days.length; i++) {
            var e = new HistoryEntry ("mock-solus", 40 - i);
            e.when = new DateTime.from_iso8601 (days[i] + "Z", null);
            e.kind = i == 2 ? "install" : "upgrade";
            int count = i == 2 ? 1 : (i == 0 ? 277 : 31 + i * 9);
            for (int k = 0; k < count; k++) {
                var ch = new HistoryChange (i == 2 ? "figlet" : "package-%03d".printf (k));
                ch.operation = e.kind;
                ch.before = i == 2 ? "" : "1.%d-%d".printf (k % 7, 10 + k);
                ch.after = i == 2 ? "2.2.5-8" : "1.%d-%d".printf (k % 7 + 1, 11 + k);
                e.changes.add (ch);
            }
            e.can_roll_back = true;
            b.history.add (e);
        }
        b.pkgs.add (third_party_update ("google-chrome-stable"));
        var st = pkg ("mock-solus", SourceKind.SYSTEM, "steam", "steam");
        st.origin = "Solus";
        b.pkgs.add (st);
        // Removing 0ad leaves its data package unneeded.
        var game = pkg ("mock-solus", SourceKind.SYSTEM, "0ad", "0ad");
        game.origin = "Solus";
        game.summary = "Real-time strategy game of ancient warfare";
        game.installed_size = 31457280;
        b.pkgs.add (game);
        var data = pkg ("mock-solus", SourceKind.SYSTEM, "0ad-data", "0ad-data");
        data.origin = "Solus";
        data.summary = "Data files for 0 A.D.";
        data.installed_size = 2040109465;
        data.is_auto_installed = true;
        b.pkgs.add (data);
        b.leaves_unneeded.insert ("0ad", data);
        // Third Party recipes, only searched with the catalog enabled.
        foreach (var n in new string[] { "spotify", "slack-desktop" }) {
            var tp = pkg ("mock-solus", SourceKind.SYSTEM, n, n, PackageState.AVAILABLE);
            tp.origin = "3rd-party";
            tp.source_key = "third";
            tp.size_unknown = true;
            b.catalog_pkgs.add (tp);
        }
        // SOL_SM_MOCK_MANY=N: a system-sized list, N installed packages and
        // N/10 history entries, for trying long lists.
        int many = int.parse (Environment.get_variable ("SOL_SM_MOCK_MANY") ?? "0");
        for (int i = 0; i < many; i++) {
            var p = pkg ("mock-solus", SourceKind.SYSTEM, "pkg-%04d".printf (i), "pkg-%04d".printf (i));
            p.origin = "Solus";
            p.summary = "Library number %d".printf (i);
            p.installed_size = 100000 + (uint64) i * 7919 % 50000000;
            p.is_obsolete = i % 97 == 0;
            p.is_auto_installed = i % 3 == 0;
            b.pkgs.add (p);
        }
        for (int i = 0; i < many / 10; i++) {
            var e = new HistoryEntry ("mock-solus", 1000 + i);
            e.when = new DateTime.from_unix_utc (1796400000 - (int64) i * 43200);
            e.kind = "upgrade";
            for (int k = 0; k < 1 + i % 20; k++) {
                var ch = new HistoryChange ("pkg-%04d".printf (k));
                ch.operation = "upgrade";
                ch.before = "1.0-1";
                ch.after = "1.0-2";
                e.changes.add (ch);
            }
            e.can_roll_back = true;
            b.history.add (e);
        }
        if (many > 0) b.history.sort ((x, y) => y.id - x.id);
        return b;
    }

    /* Like fwupd: devices, one with an update, and remotes. */
    public class MockFirmware : MockBackend, DeviceProvider {

        public MockFirmware () { base ("mock-fwupd", SourceKind.FIRMWARE); }

        public string devices_summary () { return "Updates for hardware using fwupd."; }

        public async GenericArray<Package> list_devices (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            foreach (var p in pkgs) r.add (p);
            foreach (var p in detail_only) r.add (p);
            return r;
        }


    }

    /* A device firmware update. */
    public MockBackend firmware_demo () {
        var b = new MockFirmware ();
        b.title = "Firmware";
        b.options = {};
        b.note = "Device firmware from the LVFS. Some updates finish when the computer restarts.";
        b.step_ms = 250;
        var p = pkg ("mock-fwupd", SourceKind.FIRMWARE, "a45df35ac0e9", "System Firmware", PackageState.UPDATABLE);
        p.summary = "LENOVO · ThinkPad X1 System Firmware";
        p.installed_version = "0.1.42";
        p.available_version = "0.1.46";
        p.download_size = 33554432;
        p.needs_reboot = true;
        p.icon_name = "computer";
        p.origin = "LVFS";
        b.pkgs.add (p);
        var ssd = pkg ("mock-fwupd", SourceKind.FIRMWARE, "0011223344", "Samsung SSD 980", PackageState.INSTALLED);
        ssd.summary = "Samsung · NVMe SSD";
        ssd.installed_version = "3B4QFXO7";
        ssd.icon_name = "drive-harddisk";
        b.detail_only.add (ssd);   // up to date
        string[,] rs = { { "vendor-directory", "Vendor (Automatic)", "1" },
                         { "lvfs-embargo", "Linux Vendor Firmware Service (embargo)", "0" },
                         { "lvfs-testing", "Linux Vendor Firmware Service (testing)", "0" },
                         { "lvfs", "Linux Vendor Firmware Service", "1" } };
        for (int i = 0; i < rs.length[0]; i++) {
            var s = new PackageSource ("mock-fwupd", rs[i, 0], "");
            s.title = rs[i, 1];
            s.enabled = rs[i, 2] == "1";
            b.sources.add (s);
        }
        return b;
    }

    public MockBackend snap_demo () {
        var b = snap_backend ();
        b.step_ms = 250;
        b.tasks.add (new MockTask ("mock.snap-revisions", "Remove old snap revisions", 310000000));
        var sp = snap_pkg ("spotify", "Spotify");
        sp.download_size = 180000000;
        b.pkgs.add (sp);
        b.pkgs.add (snap_pkg ("core22", "core22", PackageState.INSTALLED));
        b.pkgs.add (snap_pkg ("blender", "Blender", PackageState.AVAILABLE));
        return b;
    }

    public MockBackend flatpak_demo () {
        var b = flatpak_backend ();
        b.step_ms = 250;
        b.tasks.add (new MockTask ("mock.unused-runtimes", "Remove unused runtimes", 820000000));
        b.tasks.add (new MockTask ("mock.flatpak-repair", "Repair Flatpak installations", 0, TaskImpact.REPAIR));
        var fh = new PackageSource ("mock-flatpak", "flathub (system)", "https://dl.flathub.org/repo/");
        fh.title = "Flathub";
        fh.priority = 1;
        b.sources.add (fh);
        var fb = new PackageSource ("mock-flatpak", "flathub-beta (user)", "https://dl.flathub.org/beta-repo/");
        fb.title = "Flathub beta";
        fb.per_user = true;
        b.sources.add (fb);
        b.pkgs.add (flatpak_app ("org.kde.kdenlive", "Kdenlive", "org.kde.Platform/x86_64/6.9"));
        b.pkgs.add (flatpak_app ("org.gimp.GIMP", "GNU Image Manipulation Program", "org.gnome.Platform/x86_64/49"));
        b.pkgs.add (flatpak_app ("com.valvesoftware.Steam", "Steam", "org.freedesktop.Platform/x86_64/25.08",
                                 PackageState.AVAILABLE));
        b.pkgs.add (flatpak_app ("org.blender.Blender", "Blender", "org.freedesktop.Platform/x86_64/25.08",
                                 PackageState.AVAILABLE));
        b.pkgs.add (flatpak_runtime ("org.kde.Platform/x86_64/6.9"));
        b.pkgs.add (flatpak_runtime ("org.kde.Platform.Locale/x86_64/6.9"));
        b.pkgs.add (flatpak_runtime ("org.gimp.GIMP.Locale/x86_64/stable"));
        b.pkgs.add (flatpak_runtime ("org.freedesktop.Platform.GL.default/x86_64/25.08"));
        return b;
    }
}
