/*
 * The example package manager's tasks on the Maintenance page. Each says its
 * category and impact; the page groups them and words the buttons.
 */
namespace SolusSM.Example {

    /* Frees the space downloaded packages take. Rolling back needs them, which the description says. */
    public class ClearCacheTask : Object, MaintenanceTask {
        public string id { get { return "example.clear-cache"; } }
        public string title { get { return _("Clear downloaded packages"); } }
        public string description { get { return _("Rolling back to older versions needs them."); } }
        public TaskImpact impact { get { return TaskImpact.SAFE; } }
        public TaskCategory category { get { return TaskCategory.FREE_SPACE; } }
        public bool needs_root { get { return false; } }

        private unowned ExampleBackend backend;

        public ClearCacheTask (ExampleBackend backend) {
            this.backend = backend;
        }

        private string[] files (out uint64 bytes) {
            string[] r = {};
            bytes = 0;
            try {
                var dir = Dir.open (backend.store.cache_dir ());
                string? n;
                while ((n = dir.read_name ()) != null) {
                    var path = Path.build_filename (backend.store.cache_dir (), n);
                    bytes += File.new_for_path (path).query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size ();
                    r += path;
                }
            } catch (Error e) { }
            return r;
        }

        /* Cheap and without side effects: the page calls it to show the size. */
        public async TaskEstimate estimate (Cancellable? c = null) throws Error {
            uint64 bytes;
            var list = files (out bytes);
            var est = new TaskEstimate ();
            est.reclaimable_bytes = bytes;
            est.summary = ngettext ("%d package", "%d packages", list.length).printf (list.length);
            return est;
        }

        public async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            uint64 bytes;
            foreach (var f in files (out bytes)) {
                c?.set_error_if_cancelled ();
                sink.log_line ("Removing " + f);
                FileUtils.remove (f);
            }
        }
    }

    /* Lists installed packages the repository has retired. Changes nothing. */
    public class ObsoleteTask : Object, MaintenanceTask {
        public string id { get { return "example.obsolete"; } }
        public string title { get { return _("Find retired packages"); } }
        public string description { get { return _("Installed packages Example OS no longer ships."); } }
        public TaskImpact impact { get { return TaskImpact.INFORMATIONAL; } }
        public TaskCategory category { get { return TaskCategory.INFORMATION; } }
        public bool needs_root { get { return false; } }

        private unowned ExampleBackend backend;
        private string? found = null;

        public ObsoleteTask (ExampleBackend backend) {
            this.backend = backend;
        }

        private string[] retired () {
            string[] r = {};
            foreach (var n in backend.store.obsoletes) if (backend.store.installed.contains (n)) r += n;
            return r;
        }

        public async TaskEstimate estimate (Cancellable? c = null) throws Error {
            var est = new TaskEstimate ();
            est.items = retired ();
            est.summary = est.items.length == 0 ? _("None installed")
                        : ngettext ("%d installed package", "%d installed packages", est.items.length).printf (est.items.length);
            return est;
        }

        public async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            var list = retired ();
            found = list.length == 0 ? _("None found.") : string.joinv (", ", list);
        }

        /* What the last run found. */
        public string? outcome () { return found; }
    }
}
