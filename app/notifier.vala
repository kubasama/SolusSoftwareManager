/*
 * sol-sm-notifier checks for updates in the background and shows a
 * notification that opens the Updates page. Started at login by autostart,
 * and by the app if none is running. Only one runs in a session: it owns
 * BUS_NAME. The one from autostart (--replace) takes over from one that is
 * left from an earlier login.
 *
 * It refreshes the package lists only when that needs no password, notifies
 * once about each update and reminds about a pending restart. The time of
 * the last check is kept in ~/.cache/sol-sm so the interval holds across
 * logins. It exits when background checks are turned off.
 *
 * Each check runs in a child process (--check) so the long-running parent
 * doesn't keep package data in memory. The child prints a key for the set of
 * updates, the title and the text, then a key for each update, one per line.
 * Nothing if there are none. (The first key is what a notifier from before
 * 0.2.0 reads: one can still be running after an upgrade, until the next login.)
 * It also saves the list for the app (Snapshot), so the Updates page shows it
 * at once, and an open app reloads.
 *
 * SOL_SM_NOTIFIER_DELAY, SOL_SM_NOTIFIER_INTERVAL (seconds) and --once are for testing.
 */
namespace SolSM.App {

    [DBus (name = "org.freedesktop.Notifications")]
    interface Notifications : Object {
        [DBus (name = "Notify")]
        public abstract async uint32 send (string app_name, uint32 replaces_id, string app_icon, string summary,
                                             string body, string[] actions, HashTable<string, Variant> hints,
                                             int32 expire_timeout) throws Error;
        public abstract async void close_notification (uint32 id) throws Error;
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
            yield registry.refresh_silently (new QuietSink ());   // what can't refresh uses what it has
            var updates = yield registry.list_updates ();
            Snapshot.save (updates);
            Snapshot.mark_background_check ();
            var model = new UpdateModel (updates, registry.update_groups ());
            if (model.count () == 0) return 0;
            var keys = keys (model);
            stdout.printf ("%s\n%s\n%s\n%s\n", signature (keys), summary (model), body (model), string.joinv ("\n", keys));
            return 0;
        }

        /* Identifies an update down to its build, so a rebuild of the same version is a new one. */
        public static string key (Package p) {
            return Checksum.compute_for_string (ChecksumType.SHA256, "%s:%s:%d:%s".printf (
                p.pkg_ref.to_string (), p.available_version ?? "", p.available_release, p.available_build ?? ""));
        }

        /* The key of each update, sorted. */
        public static string[] keys (UpdateModel m) {
            var all = new GenericArray<string> ();
            foreach (var g in m.groups) {
                foreach (var p in g.items) all.add (key (p));
                foreach (var p in g.companions) all.add (key (p));
            }
            all.sort (strcmp);
            string[] r = {};
            foreach (var k in all) r += k;
            return r;
        }

        /* Identifies the whole set. */
        public static string signature (string[] keys) {
            return Checksum.compute_for_string (ChecksumType.SHA256, string.joinv ("\n", keys));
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
        const string APP_ID = "io.github.kubasama.SolSoftwareManager";
        const string BUS_NAME = "io.github.kubasama.SolSoftwareManager.Notifier";
        /* Checks skipped in a row for want of a network, at most: the system may be wrong about it. */
        const int OFFLINE_SKIPS = 8;
        private int offline_skips = 0;
        private DBusConnection? session = null;
        private Notifications? bus = null;
        private uint32 shown = 0;
        private uint32 restart_shown = 0;
        private string seen_path;
        private string self;
        private ProgramFile program = new ProgramFile ();
        public MainLoop loop = new MainLoop ();

        public Notifier (string self) {
            this.self = self;
            seen_path = Path.build_filename (Environment.get_user_cache_dir (), "sol-sm", "notified-updates");
        }

        private static uint env_seconds (string name, uint fallback) {
            var v = Environment.get_variable (name);
            return v != null ? (uint) int.parse (v) : fallback;
        }

        /* False if another notifier runs in this session. Without a session bus it can't know, and goes on. */
        public bool claim (bool replace) {
            const string DBUS = "org.freedesktop.DBus";
            const string DBUS_PATH = "/org/freedesktop/DBus";
            const uint ALLOW_REPLACEMENT = 1, REPLACE_EXISTING = 2, DO_NOT_QUEUE = 4;
            const uint NOW_OWNER = 1;
            try {
                session = Bus.get_sync (BusType.SESSION);
                session.signal_subscribe (DBUS, DBUS, "NameLost", DBUS_PATH, BUS_NAME, DBusSignalFlags.NONE,
                                          () => loop.quit ());
                uint flags = ALLOW_REPLACEMENT | DO_NOT_QUEUE;
                if (replace) flags |= REPLACE_EXISTING;
                uint32 answer;
                session.call_sync (DBUS, DBUS_PATH, DBUS, "RequestName", new Variant ("(su)", BUS_NAME, flags),
                                   new VariantType ("(u)"), DBusCallFlags.NONE, -1).get ("(u)", out answer);
                return answer == NOW_OWNER;
            } catch (Error e) {
                warning ("session bus: %s", e.message);
                return true;
            }
        }

        public void start (bool once) {
            uint delay = env_seconds ("SOL_SM_NOTIFIER_DELAY", 5 * 60);
            // How often to see if a check is due. The settings can change in between.
            uint tick = env_seconds ("SOL_SM_NOTIFIER_INTERVAL", 15 * 60);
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
            // It runs for the whole session: go on as the new version after an update.
            if (program.replaced ()) {
                program.run_installed ({}, session);
                loop.quit ();   // it couldn't, and the bus is gone
                return;
            }
            var s = Settings.load ();
            if (!s.background_check) { loop.quit (); return; }
            int64 now = get_real_time () / 1000000;
            if (now - last_check () < (int64) s.check_every_hours * 3600) return;
            // Without a network it would find nothing and count as done: look again at the next tick.
            if (!NetworkMonitor.get_default ().network_available && offline_skips < OFFLINE_SKIPS) {
                offline_skips++;
                return;
            }
            offline_skips = 0;
            checking = true;
            if (yield check ()) set_last_check (now);
            checking = false;
        }

        private string last_path () {
            return Path.build_filename (Environment.get_user_cache_dir (), "sol-sm", "last-background-check");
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

        /* False if the check itself failed. */
        private async bool check () {
            var settings = Settings.load ();
            if (!settings.background_check) { loop.quit (); return true; }
            bool notify = settings.notify_updates;
            if (notify && RestartMarker.pending ())
                restart_shown = yield send (restart_shown, _("Restart to finish updating"),
                                            _("Some installed updates take effect only after a restart."));
            string out_s;
            try {
                var proc = SolSM.Compat.subprocess_newv ({ self, "--check" }, SubprocessFlags.STDOUT_PIPE);
                yield proc.communicate_utf8_async (null, null, out out_s, null);
                if (!proc.get_successful ()) return false;
            } catch (Error e) {
                warning ("check: %s", e.message);
                return false;
            }
            var lines = (out_s ?? "").strip ().split ("\n");
            if (!notify || lines.length < 4) return true;
            // Only if something is new: installing some of the updates is no news.
            var seen = notified ();
            string[] fresh = {};
            foreach (var key in lines[3:lines.length]) if (!(key in seen)) fresh += key;
            if (fresh.length == 0) return true;
            if (yield show (lines[1], lines[2])) remember (seen, fresh);
            return true;
        }

        /* Keys of the updates already notified about, oldest first. */
        private string[] notified () {
            try {
                string s;
                FileUtils.get_contents (seen_path, out s);
                return s.strip ().split ("\n");
            } catch (Error e) { return {}; }
        }

        /* Keeps the newest keys: enough for every update of a big release several times over. */
        const int KEYS_KEPT = 10000;

        private void remember (string[] seen, string[] fresh) {
            string[] all = seen;
            foreach (var key in fresh) all += key;
            if (all.length > KEYS_KEPT) all = all[all.length - KEYS_KEPT:all.length];
            try {
                DirUtils.create_with_parents (Path.get_dirname (seen_path), 0700);
                FileUtils.set_contents (seen_path, string.joinv ("\n", all) + "\n");
            } catch (Error e) { warning ("%s", e.message); }
        }

        private async bool show (string title, string text) {
            shown = yield send (shown, title, text);
            return shown != 0;
        }

        /*
         * Shows a notification and takes away the `old` one. Not with Notify's
         * replaces_id: some desktops then only change the old one in the list,
         * and nothing pops up. Returns 0 on failure.
         */
        private async uint32 send (uint32 old, string title, string text) {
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
                if (old != 0) {
                    try { yield bus.close_notification (old); }
                    catch (Error e) { debug ("closing the old notification: %s", e.message); }   // already gone
                }
                var id = yield bus.send (_("Software Manager"), 0, "system-software-install", title, text,
                                         { "default", _("Open Software Manager"), "open", _("Open Software Manager") }, hints, -1);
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
                Process.spawn_async (null, { "sol-sm", "--updates" }, null,
                                     SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                                     null, null);
            } catch (Error e) { warning ("starting sol-sm: %s", e.message); }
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
        SolSM.Config.init_i18n ();
#if !MOCK_BACKENDS
        OldName.move ();
#endif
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
        bool once = "--once" in args;
        if (!once && !n.claim ("--replace" in args)) return 0;
        n.start (once);
        n.loop.run ();
        return 0;
    }
}
