/*
 * The update history, shared by the History page and the Maintenance
 * page's summary row. No GTK.
 */
namespace SolusSM.App {

    public class HistoryModel : Object {
        public BackendRegistry registry { get; construct; }
        /* The first enabled backend with a history, null if none. */
        public HistoryProvider? provider { get; private set; default = null; }
        /* Operations that changed something, newest first. */
        public GenericArray<HistoryEntry> entries { get; private set; default = new GenericArray<HistoryEntry> (); }
        public bool loaded { get; private set; default = false; }
        public signal void changed ();

        public HistoryModel (BackendRegistry registry) {
            Object (registry: registry);
        }

        public bool available () {
            foreach (var b in registry.get_backends ()) if (b is HistoryProvider) return true;
            return false;
        }

        public async void reload () {
            provider = null;
            foreach (var b in registry.get_backends ())
                if (b is HistoryProvider) { provider = (HistoryProvider) b; break; }
            var fresh = new GenericArray<HistoryEntry> ();
            if (provider != null) {
                try {
                    foreach (var e in yield provider.list_history ()) if (e.changes.length > 0) fresh.add (e);
                } catch (Error e) {
                    warning ("history: %s", e.message);
                }
            }
            entries = fresh;
            loaded = true;
            changed ();
        }

        /* An entry by its operation number, after a reload. */
        public HistoryEntry? find (int id) {
            foreach (var e in entries) if (e.id == id) return e;
            return null;
        }

        /* "12 changes · last on Dec 5, 2026" for the Maintenance page. */
        public string summary () {
            if (entries.length == 0) return _("Nothing recorded yet");
            var last = entries[0].when;
            var when = last != null ? last.format (_("%b %-d, %Y")) : _("an unknown date");
            return ngettext ("%d change · last on %s", "%d changes · last on %s", entries.length).printf (entries.length, when);
        }
    }
}
