/*
 * Device firmware through fwupdmgr. Provides updates, the devices for the
 * Firmware page and fwupd's remotes as sources. fwupd asks polkit itself.
 * SOLUS_SM_FWUPDMGR points tests at a fake fwupdmgr.
 */
namespace SolusSM.Firmware {

    internal class RunResult {
        public int status;
        public string output;
    }

    internal class Device {
        public Json.Object dev;
        public Json.Object? release;   // newest release, null if up to date
    }

    public class FwupdBackend : Object, Backend, DeviceProvider, SourceProvider {
        public string     id           { get { return "fwupd"; } }
        public string     display_name { get { return _("Device firmware"); } }
        public SourceKind source       { get { return SourceKind.FIRMWARE; } }
        /* fwupd updates one device at a time. */
        public bool       exclusive    { get { return true; } }

        public string short_name () { return _("Firmware"); }
        /* Devices aren't a source of software: the Firmware page and Preferences have their own switch. */
        public SourceOption[] source_options () { return {}; }
        /* Firmware can only be updated. */
        public bool can_remove () { return false; }
        public string updates_note () { return _("Some finish on the next restart."); }

        public string? tool { get; construct; }
        private HashTable<string, Device> devices = new HashTable<string, Device> (str_hash, str_equal);
        /* Every updatable device, with or without an update. */
        private HashTable<string, Device> all_devices = new HashTable<string, Device> (str_hash, str_equal);

        public FwupdBackend (string? tool = null) {
            Object (tool: tool ?? Environment.get_variable ("SOLUS_SM_FWUPDMGR") ?? Environment.find_program_in_path ("fwupdmgr"));
        }

        public bool is_available () {
            return tool != null && FileUtils.test (tool, FileTest.IS_EXECUTABLE);
        }

        /* Runs fwupdmgr. With a sink, its output goes to the log. */
        private async RunResult run (string[] args, ProgressSink? sink, Cancellable? c) throws Error {
            var res = new RunResult ();
            string[] argv = { tool };
            foreach (var a in args) argv += a;
            var flags = SubprocessFlags.STDOUT_PIPE | (sink != null ? SubprocessFlags.STDERR_MERGE : SubprocessFlags.STDERR_SILENCE);
            var launcher = new SubprocessLauncher (flags);
            launcher.setenv ("LC_ALL", "C.UTF-8", true);   // parseable output
            var proc = SolusSM.Compat.launcher_spawnv (launcher, argv);
            if (sink == null) {
                string? o;
                yield proc.communicate_utf8_async (null, c, out o, null);
                res.output = o ?? "";
                res.status = proc.get_exit_status ();
                return res;
            }
            // fwupdmgr prints its progress as lines.
            var lines = new DataInputStream (proc.get_stdout_pipe ());
            var all = new StringBuilder ();
            string? line;
            while ((line = yield lines.read_line_utf8_async (Priority.DEFAULT, c)) != null) {
                foreach (var part in line.split ("\r")) {
                    var t = part.strip ();
                    if (t != "") sink.log_line (t);
                }
                all.append (line).append_c ('\n');
            }
            yield proc.wait_async (c);
            res.output = all.str;
            res.status = proc.get_exit_status ();
            return res;
        }

        /*
         * The devices in fwupdmgr's JSON reply. fwupdmgr exits with 2 when
         * there's nothing to do, which isn't an error. Output that doesn't
         * parse gives no devices instead of failing the whole load.
         */
        private async GenericArray<Json.Object> devices_of (string[] args, Cancellable? c) throws Error {
            var r = yield run (args, null, c);
            if (r.status != 0 || r.output.strip () == "") return new GenericArray<Json.Object> ();
            try {
                return JsonUtil.objects (JsonUtil.parse_object (r.output), "Devices");
            } catch (Error e) {
                warning ("fwupdmgr %s: unreadable reply: %s", args[0], e.message);
                return new GenericArray<Json.Object> ();
            }
        }

        public async void load (Cancellable? c = null) throws Error {
            // Both fwupdmgr calls at once; each can take a second or two.
            GenericArray<Json.Object>? updatable = null, present = null;
            int left = 2;
            devices_of.begin ({ "get-updates", "--json", "--no-unreported-check", "--no-metadata-check" }, c, (o, r) => {
                try { updatable = devices_of.end (r); } catch (Error e) { warning ("fwupd get-updates: %s", e.message); }
                if (--left == 0) Idle.add (load.callback);
            });
            devices_of.begin ({ "get-devices", "--json", "--no-unreported-check" }, c, (o, r) => {
                try { present = devices_of.end (r); } catch (Error e) { warning ("fwupd get-devices: %s", e.message); }
                if (--left == 0) Idle.add (load.callback);
            });
            yield;

            var fresh = new HashTable<string, Device> (str_hash, str_equal);
            foreach (var dev in updatable ?? new GenericArray<Json.Object> ()) {
                var rels = JsonUtil.objects (dev, "Releases");
                if (rels.length == 0) continue;
                var d = new Device ();
                d.dev = dev;
                d.release = rels[0];   // newest first
                fresh.insert (str (dev, "DeviceId"), d);
            }
            // All updatable devices, for the Firmware page.
            var every = new HashTable<string, Device> (str_hash, str_equal);
            foreach (var dev in present ?? new GenericArray<Json.Object> ()) {
                if (!has_flag (dev, "updatable")) continue;
                var did = str (dev, "DeviceId");
                var d = fresh.lookup (did);
                if (d == null) { d = new Device (); d.dev = dev; d.release = null; }
                every.insert (did, d);
            }
            foreach (var k in fresh.get_keys ()) if (!every.contains (k)) every.insert (k, fresh.lookup (k));
            lock (devices) { devices = fresh; all_devices = every; }
        }

        /* DeviceProvider */

        public async GenericArray<Package> list_devices (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            lock (devices) { foreach (var k in all_devices.get_keys ()) r.add (to_package (k, all_devices.lookup (k))); }
            r.sort ((a, b) => strcmp (a.name.casefold (), b.name.casefold ()));
            return r;
        }

        /* SourceProvider: fwupd's remotes */

        public SourceFormInfo source_form () {
            var f = new SourceFormInfo ();
            f.list_title = _("Firmware sources");
            f.can_add = false;
            f.can_remove = false;
            f.can_reorder = false;
            return f;
        }

        public async GenericArray<PackageSource> list_sources (Cancellable? c = null) throws Error {
            var r = new GenericArray<PackageSource> ();
            var res = yield run ({ "get-remotes", "--json" }, null, c);
            if (res.status != 0 || res.output.strip () == "") return r;
            Json.Object root;
            try {
                root = JsonUtil.parse_object (res.output);
            } catch (Error e) {
                warning ("fwupdmgr get-remotes: unreadable reply: %s", e.message);
                return r;
            }
            foreach (var o in JsonUtil.objects (root, "Remotes")) {
                var s = new PackageSource (id, str (o, "Id"), str (o, "MetadataUri"));
                var title = str (o, "Title");
                if (title != "") s.title = title;
                // Either a boolean or "true"/"false", depending on the fwupd version.
                s.enabled = JsonUtil.boolean (o, "Enabled", true);
                if (s.name != "") r.add (s);
            }
            return r;
        }

        /* --assume-yes accepts the notice some remotes show. */
        public async void set_source_enabled (string name, bool enabled, ProgressSink sink, Cancellable? c = null) throws Error {
            var r = yield run ({ enabled ? "enable-remote" : "disable-remote", name, "--assume-yes" }, null, c);
            if (r.status != 0) {
                if ("authoriz" in r.output.down ())
                    throw new BackendError.NOT_AUTHORIZED (_("Changing %s was not authorized"), name);
                throw new BackendError.FAILED ("Could not %s %s (fwupdmgr exit %d)", enabled ? "enable" : "disable", name, r.status);
            }
            yield load (c);
        }

        public async void add_source (string name, string url, ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("Firmware sources come with fwupd"));
        }

        public async void remove_source (string name, ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("Firmware sources can only be switched off"));
        }

        public async void set_source_priority (string name, int priority, ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("fwupd keeps its own order"));
        }

        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {
            sink.set_phase (Phase.DOWNLOADING);
            sink.set_current_item ("Firmware metadata");
            var r = yield run ({ "refresh", "--no-unreported-check", "--no-metadata-check" }, sink, c);
            if (r.status != 0 && r.status != 2) throw new BackendError.NETWORK ("fwupdmgr refresh failed (exit %d)", r.status);
            yield load (c);
        }

        public bool can_refresh_silently () { return true; }

        private static bool has_flag (Json.Object o, string flag) {
            return JsonUtil.has (o, "Flags", flag);
        }

        private static string str (Json.Object? o, string key) {
            return JsonUtil.str (o, key);
        }

        /* Release notes are HTML; these turn them into text. Compiled once. */
        private static Regex? li_re = null;
        private static Regex? block_end_re = null;
        private static Regex? tag_re = null;

        private static string html_to_text (string html) {
            try {
                if (li_re == null) {
                    li_re = new Regex ("<li>");
                    block_end_re = new Regex ("</(p|li)>");
                    tag_re = new Regex ("<[^>]+>");
                }
                var t = li_re.replace (html, -1, 0, "• ");
                t = block_end_re.replace (t, -1, 0, "\n");
                return tag_re.replace (t, -1, 0, "").strip ();
            } catch (RegexError e) {
                return html;
            }
        }

        /* Some updates, like UEFI capsules, are applied on the next boot. */
        private static bool needs_restart (Device d) {
            var plugin = str (d.dev, "Plugin");
            return plugin.has_prefix ("uefi") || has_flag (d.dev, "needs-reboot") || has_flag (d.dev, "needs-shutdown");
        }

        private Package to_package (string device_id, Device d) {
            var p = new Package (new PackageRef (id, device_id), SourceKind.FIRMWARE, str (d.dev, "Name"));
            var vendor = str (d.dev, "Vendor");
            var summary = d.release != null ? str (d.release, "Summary") : "";
            if (summary == "") summary = str (d.dev, "Summary");
            p.summary = vendor != "" && summary != "" ? "%s · %s".printf (vendor, summary) : vendor + summary;
            p.installed_version = str (d.dev, "Version");
            p.needs_reboot = needs_restart (d);
            if (d.release == null) {
                p.state = PackageState.INSTALLED;
                p.origin = "fwupd";
            } else {
                p.available_version = str (d.release, "Version");
                p.state = PackageState.UPDATABLE;
                p.download_size = JsonUtil.num (d.release, "Size");
                var remote = str (d.release, "RemoteId");
                p.origin = remote == "lvfs" ? "LVFS" : (remote != "" ? remote : "fwupd");
                p.is_security = has_flag (d.release, "is-security") || str (d.release, "Urgency") == "critical";
            }
            var icons = JsonUtil.strings (d.dev, "Icons");
            if (icons.length > 0) p.icon_name = icons[0];
            if (p.icon_name == null) p.icon_name = "application-x-firmware";
            return p;
        }

        public async GenericArray<Package> list_installed (Cancellable? c = null) throws Error {
            return new GenericArray<Package> ();
        }

        public async GenericArray<Package> list_updates (Cancellable? c = null) throws Error {
            var r = new GenericArray<Package> ();
            lock (devices) { foreach (var k in devices.get_keys ()) r.add (to_package (k, devices.lookup (k))); }
            return r;
        }

        public async GenericArray<Package> search (string query, Cancellable? c = null) throws Error {
            return new GenericArray<Package> ();
        }

        private Device find (PackageRef r) throws Error {
            Device? d;
            lock (devices) { d = devices.lookup (r.id) ?? all_devices.lookup (r.id); }
            if (d == null) throw new BackendError.NOT_FOUND ("No such device: %s", r.id);
            return d;
        }

        public async PackageDetails get_details (PackageRef r, Cancellable? c = null) throws Error {
            var d = find (r);
            var det = new PackageDetails (to_package (r.id, d));
            det.description = html_to_text (d.release != null ? str (d.release, "Description") : str (d.dev, "Summary"));
            det.developer = str (d.dev, "Vendor");
            det.license = d.release != null ? str (d.release, "License") : "";
            var home = d.release != null ? str (d.release, "Homepage") : "";
            if (home.has_prefix ("http")) det.homepage = home;
            var plugin = str (d.dev, "Plugin");
            if (plugin != "") det.add_fact (FactKind.UPDATED_BY, "fwupd (%s)".printf (plugin));
            if (d.release != null && needs_restart (d)) det.add_fact (FactKind.APPLIED_ON_RESTART);
            return det;
        }

        public async Plan plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            var plan = new Plan (id);
            plan.needs_root = false;
            foreach (var a in actions) {
                if (a.kind != ActionKind.UPGRADE)
                    throw new BackendError.UNSUPPORTED (_("Firmware can only be updated"));
                plan.requested.add (a);
                var d = find (a.pkg_ref);
                if (d.release == null) throw new BackendError.NOT_FOUND (_("No firmware update for %s"), a.pkg_ref.id);
                var p = to_package (a.pkg_ref.id, d);
                plan.to_upgrade.add (p);
                plan.download_size += p.download_size;
                plan.needs_reboot |= p.needs_reboot;
                if (has_flag (d.dev, "internal") || has_flag (d.dev, "require-ac"))
                    plan.warn (WarningKind.KEEP_POWERED, { p.name });
                if (!has_flag (d.dev, "usable-during-update") && !needs_restart (d))
                    plan.warn (WarningKind.UNUSABLE_DURING_UPDATE, { p.name });
            }
            return plan;
        }

        public async void execute (Plan plan, ProgressSink sink, Cancellable? c = null) throws Error {
            int i = 0;
            foreach (var p in plan.to_upgrade) {
                i++;
                sink.set_phase (Phase.INSTALLING);
                sink.set_progress (-1);
                sink.set_current_item (plan.to_upgrade.length > 1
                    ? "%s  (%d of %u)".printf (p.name, i, plan.to_upgrade.length) : p.name);
                sink.log_line ("fwupdmgr update %s".printf (p.pkg_ref.id));
                // Never restart from here. The app shows that a restart is needed.
                var r = yield run ({ "update", p.pkg_ref.id, "--assume-yes", "--no-reboot-check",
                                     "--no-unreported-check", "--no-metadata-check" }, sink, c);
                if (r.status != 0) {
                    if ("authoriz" in r.output.down ())
                        throw new BackendError.NOT_AUTHORIZED (_("Updating %s was not authorized"), p.name);
                    throw new BackendError.FAILED (_("Updating the firmware of %s failed (fwupdmgr exit %d)"), p.name, r.status);
                }
            }
            sink.set_progress (1.0);
            yield load (c);
        }
    }
}
