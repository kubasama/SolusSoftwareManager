/*
 * solus-sm-notifier checks for updates in the background and shows a
 * notification that opens the Updates page. Started at login by autostart.
 *
 * It refreshes the package lists only when that needs no password, notifies
 * once per set of updates and reminds about a pending restart. The time of
 * the last check is kept in ~/.cache/solus-sm so the interval holds across
 * logins. It exits when background checks are turned off.
 *
 * Each check runs in a child process (--check) so the long-running parent
 * doesn't keep package data in memory. The child prints three lines: a key
 * for the set of updates, the title and the text. Nothing if there are none.
 * It also saves the list for the app (Snapshot), so the Updates page shows it
 * at once, and an open app reloads.
 *
 * SOLUS_SM_NOTIFIER_DELAY, SOLUS_SM_NOTIFIER_INTERVAL (seconds) and --once are for testing.
 */
namespace SolusSM.App {

    [DBus (name = "org.freedesktop.Notifications")]
    interface Notifications : Object {
        [DBus (name = "Notify")]
        public abstract async uint32 send (string app_name, uint32 replaces_id, string app_icon, string summary,
                                             string body, string[] actions, HashTable<string, Variant> hints,
                                             int32 expire_timeout) throws Error;
        public signal void action_invoked (uint32 id, string action_key);
        public signal void notification_closed (uint32 id, uint32 reason);
    }

    /* The child process: one check. */
    public class UpdateCheck : Object {
        public static async int run () {
            if (!Settings.load ().background_check) return 0;
            var registry = Backends.create_registry ();
            var s = Settings.load ();
            s.apply_catalogs (registry);   // skip disabled sources
            s.apply_backends (registry);
            yield registry.load_all ();
            if (registry.can_refresh_silently () && !registry.any_busy ()) {
                try {
                    yield registry.refresh_all (new QuietSink ());
                } catch (Error e) {
                    debug ("refresh: %s", e.message);   // use what we have
                }
            }
            var updates = yield registry.list_updates ();
            Snapshot.save (updates);
            Snapshot.mark_background_check ();
            var model = new UpdateModel (updates, registry.update_groups ());
            if (model.count () == 0) return 0;
            stdout.printf ("%s\n%s\n%s\n", signature (model), summary (model), body (model));
            return 0;
        }

        /* Identifies the set of updates, so a new release notifies again. */
        public static string signature (UpdateModel m) {
            var parts = new GenericArray<string> ();
            foreach (var g in m.groups) {
                foreach (var p in g.items) parts.add ("%s:%s".printf (p.pkg_ref.to_string (), p.available_version ?? ""));
                foreach (var p in g.companions) parts.add ("%s:%s".printf (p.pkg_ref.to_string (), p.available_version ?? ""));
            }
            parts.sort (strcmp);
            var all = new StringBuilder ();
            foreach (var x in parts) all.append (x).append_c ('\n');
            return Checksum.compute_for_string (ChecksumType.SHA256, all.str);
        }

        /* For example "Solus 12 · Flatpak 2 · Firmware 1". */
        public static string body (UpdateModel m) {
            string[] parts = {};
            foreach (var g in m.groups) parts += "%s %d".printf (g.title, g.count ());
            return string.joinv (" · ", parts);
        }

        public static string summary (UpdateModel m) {
            int n = m.count ();
            return ngettext ("%d update available", "%d updates available", n).printf (n);
        }
    }

    /* The parent process: timers, notifications and opening the app. */
    public class Notifier : Object {
        const string APP_ID = "org.solus_sm.SoftwareManager";
        private Notifications? bus = null;
        private uint32 shown = 0;
        private uint32 restart_shown = 0;
        private string seen_path;
        private string self;
        public MainLoop loop = new MainLoop ();

        public Notifier (string self) {
            this.self = self;
            seen_path = Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", "notified-updates");
        }

        private static uint env_seconds (string name, uint fallback) {
            var v = Environment.get_variable (name);
            return v != null ? (uint) int.parse (v) : fallback;
        }

        public void start (bool once) {
            uint delay = env_seconds ("SOLUS_SM_NOTIFIER_DELAY", 5 * 60);
            // How often to see if a check is due. The settings can change in between.
            uint tick = env_seconds ("SOLUS_SM_NOTIFIER_INTERVAL", 15 * 60);
            Timeout.add_seconds (delay, () => {
                if (once) {
                    check.begin (() => {
                        // Wait a moment so a click on the notification is still handled.
                        Timeout.add_seconds (shown != 0 || restart_shown != 0 ? 3 : 0, () => { loop.quit (); return Source.REMOVE; });
                    });
                    return Source.REMOVE;
                }
                maybe_check.begin ();
                Timeout.add_seconds (tick, () => { maybe_check.begin (); return Source.CONTINUE; });
                return Source.REMOVE;
            });
        }

        private bool checking = false;

        /* Runs a check if the interval has passed since the last one. */
        private async void maybe_check () {
            if (checking) return;
            var s = Settings.load ();
            if (!s.background_check) { loop.quit (); return; }
            int64 now = get_real_time () / 1000000;
            if (now - last_check () < (int64) s.check_every_hours * 3600) return;
            checking = true;
            yield check ();
            set_last_check (now);
            checking = false;
        }

        private string last_path () {
            return Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", "last-background-check");
        }

        private int64 last_check () {
            try {
                string s;
                FileUtils.get_contents (last_path (), out s);
                return int64.parse (s.strip ());
            } catch (Error e) { return 0; }
        }

        private void set_last_check (int64 t) {
            try {
                DirUtils.create_with_parents (Path.get_dirname (last_path ()), 0700);
                FileUtils.set_contents (last_path (), t.to_string () + "\n");
            } catch (Error e) { warning ("%s", e.message); }
        }

        private async void check () {
            var settings = Settings.load ();
            if (!settings.background_check) { loop.quit (); return; }
            bool notify = settings.notify_updates;
            if (notify && RestartMarker.pending ())
                restart_shown = yield send (restart_shown, _("Restart to finish updating"),
                                            _("Some installed updates take effect only after a restart."));
            string out_s;
            try {
                var proc = SolusSM.Compat.subprocess_newv ({ self, "--check" }, SubprocessFlags.STDOUT_PIPE);
                yield proc.communicate_utf8_async (null, null, out out_s, null);
                if (!proc.get_successful ()) return;
            } catch (Error e) {
                warning ("check: %s", e.message);
                return;
            }
            var lines = (out_s ?? "").strip ().split ("\n");
            if (!notify || lines.length < 3 || lines[0] == previous ()) return;
            if (yield show (lines[1], lines[2])) remember (lines[0]);
        }

        private string previous () {
            try {
                string s;
                FileUtils.get_contents (seen_path, out s);
                return s.strip ();
            } catch (Error e) { return ""; }
        }

        private void remember (string key) {
            try {
                DirUtils.create_with_parents (Path.get_dirname (seen_path), 0700);
                FileUtils.set_contents (seen_path, key + "\n");
            } catch (Error e) { warning ("%s", e.message); }
        }

        private async bool show (string title, string text) {
            shown = yield send (shown, title, text);
            return shown != 0;
        }

        /* Shows a notification, replacing `replaces`. Returns 0 on failure. */
        private async uint32 send (uint32 replaces, string title, string text) {
            try {
                if (bus == null) {
                    bus = yield Bus.get_proxy<Notifications> (BusType.SESSION, "org.freedesktop.Notifications",
                                                             "/org/freedesktop/Notifications");
                    bus.action_invoked.connect ((id, action) => {
                        if (id == shown || id == restart_shown) open_updates ();
                    });
                }
                var hints = new HashTable<string, Variant> (str_hash, str_equal);
                hints.insert ("desktop-entry", new Variant.string (APP_ID));
                hints.insert ("urgency", new Variant.byte (1));
                var id = yield bus.send (_("Software"), replaces, "system-software-install", title, text,
                                         { "default", _("Open Software"), "open", _("Open Software") }, hints, -1);
                debug ("notified: %s: %s", title, text);
                return id;
            } catch (Error e) {
                warning ("notification: %s", e.message);
                return 0;
            }
        }

        private static void open_updates () {
            try {
                // Detached, since the app outlives the notifier.
                Process.spawn_async (null, { "solus-sm", "--updates" }, null,
                                     SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                                     null, null);
            } catch (Error e) { warning ("starting solus-sm: %s", e.message); }
        }
    }

    /* For background refreshes, where no one sees the progress. */
    class QuietSink : Object, ProgressSink {
        public void set_phase (Phase p) {}
        public void set_progress (double f) {}
        public void set_current_item (string? i) {}
        public void log_line (string l) { debug ("%s", l); }
    }

    public static int main (string[] args) {
        SolusSM.Config.init_i18n ();
        if ("--check" in args) {
            var loop = new MainLoop ();
            int r = 0;
            UpdateCheck.run.begin ((o, res) => { r = UpdateCheck.run.end (res); loop.quit (); });
            loop.run ();
            return r;
        }
        // Looked up each time, since a reinstall replaces the binary.
        string self = Environment.find_program_in_path (args[0]) ?? args[0];
        var n = new Notifier (self);
        n.start ("--once" in args);
        n.loop.run ();
        return 0;
    }
}
