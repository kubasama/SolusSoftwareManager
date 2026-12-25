/* Only what a backend must have, plus a fact, a warning and an opened file of its own. */
namespace SolSM.DropIn {

    public void register (BackendRegistry reg, string? root) {
        reg.register (new DropInBackend ());
    }

    public class DropInBackend : Object, Backend, FileProvider {
        public string id           { get { return "drop-in"; } }
        public string display_name { get { return "Drop-in"; } }
        public SourceKind source   { get { return SourceKind.OTHER; } }

        private Package tool (PackageState state) {
            var p = new Package (new PackageRef (id, "tool"), source, "tool");
            p.source_key = id;
            p.state = state;
            p.installed_version = "1.10";
            if (state != PackageState.INSTALLED) p.available_version = "1.9";
            return p;
        }

        private GenericArray<Package> only (Package? p) {
            var r = new GenericArray<Package> ();
            if (p != null) r.add (p);
            return r;
        }

        public bool is_available () { return DropInLibrary.now () > 0; }
        public async void load (Cancellable? c = null) throws Error {}
        public async void refresh (ProgressSink sink, Cancellable? c = null) throws Error {}
        public async GenericArray<Package> list_installed (Cancellable? c = null) throws Error { return only (tool (PackageState.INSTALLED)); }
        public async GenericArray<Package> list_updates (Cancellable? c = null) throws Error { return only (null); }
        public async GenericArray<Package> search (string query, Cancellable? c = null) throws Error {
            return only (query in "tool" ? tool (PackageState.INSTALLED) : null);
        }

        public async PackageDetails get_details (PackageRef r, Cancellable? c = null) throws Error {
            var d = new PackageDetails (tool (PackageState.INSTALLED));
            d.add_own_fact ("Shelf", "3");
            return d;
        }

        public async Plan plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            var plan = new Plan (id);
            foreach (var a in actions) { plan.requested.add (a); plan.to_remove.add (tool (PackageState.INSTALLED)); }
            plan.warn (WarningKind.OWN_TEXT, { "The shelf stays empty." });
            return plan;
        }

        public async void execute (Plan plan, ProgressSink sink, Cancellable? c = null) throws Error {
            sink.set_phase (Phase.REMOVING);
        }

        public string file_format () { return "Drop-in"; }
        public string[] file_types () { return { "application/x-drop-in" }; }
        public string[] file_suffixes () { return { ".dropin" }; }
        public async Package open_file (File file, Cancellable? c = null) throws Error {
            var p = tool (PackageState.AVAILABLE);
            p.file_build = FileBuild.OLDER;   // only the backend knows how its versions compare
            return p;
        }
    }
}
