/*
 * eopkg maintenance tasks: package cache, orphans, verifying files.
 * Estimates don't need root, running them goes through the helper.
 */
namespace SolSM.Eopkg {

    /* What the eopkg tasks share: the backend, and running through the helper. */
    public abstract class EopkgTask : Object, MaintenanceTask {
        protected EopkgBackend backend;
        /* The helper's maintenance step, e.g. "delete-cache". */
        protected abstract string step { get; }

        protected EopkgTask (EopkgBackend backend) {
            this.backend = backend;
        }

        public abstract string id { get; }
        public abstract string title { get; }
        public abstract string description { get; }
        public abstract TaskImpact impact { get; }
        public abstract TaskCategory category { get; }
        public bool needs_root { get { return true; } }

        public abstract async TaskEstimate estimate (Cancellable? c = null) throws Error;

        public virtual async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            yield backend.run_maintenance (step, sink, c);
        }

        /* What the last run found. Declared here so subclasses can override it. */
        public virtual string? outcome () { return null; }
    }

    /* Downloaded packages kept after installing. */
    public class DeleteCacheTask : EopkgTask {
        public DeleteCacheTask (EopkgBackend b) { base (b); }

        protected override string step { get { return "delete-cache"; } }
        public override string id { get { return "eopkg.delete-cache"; } }
        public override string title { get { return _("Clear the package cache"); } }
        public override string description {
            get { return _("Package files kept after installing."); }
        }
        public override TaskImpact impact { get { return TaskImpact.SAFE; } }
        public override TaskCategory category { get { return TaskCategory.FREE_SPACE; } }

        /* Counted off the main loop, since there can be thousands of files. */
        public override async TaskEstimate estimate (Cancellable? c = null) throws Error {
            uint64 bytes = 0;
            string[] dirs = { backend.path ("var/cache/eopkg/packages"), backend.path ("var/cache/eopkg/archives") };
            var files = yield Async.run<int> (() => {
                int n = 0;
                foreach (var path in dirs) {
                    try {
                        var dir = Dir.open (path);
                        string? name;
                        while ((name = dir.read_name ()) != null) {
                            Posix.Stat st;
                            if (Posix.stat (Path.build_filename (path, name), out st) == 0 && Posix.S_ISREG (st.st_mode)) {
                                bytes += (uint64) st.st_size;
                                n++;
                            }
                        }
                    } catch (Error e) { /* missing dir: nothing cached */ }
                }
                return n;
            }, c);
            var est = new TaskEstimate ();
            est.reclaimable_bytes = bytes;
            est.summary = files == 0 ? _("Nothing cached") : ngettext ("%d file", "%d files", files).printf (files);
            return est;
        }
    }

    /* Dependencies that nothing needs anymore. */
    public class RemoveOrphansTask : EopkgTask {
        public RemoveOrphansTask (EopkgBackend b) { base (b); }

        protected override string step { get { return "remove-orphans"; } }
        public override string id { get { return "eopkg.remove-orphans"; } }
        public override string title { get { return _("Remove unneeded dependencies"); } }
        public override string description {
            get { return _("Dependencies no installed package needs any more."); }
        }
        public override TaskImpact impact { get { return TaskImpact.REVIEW; } }
        public override TaskCategory category { get { return TaskCategory.FREE_SPACE; } }

        /* The packages of the last estimate: nothing else may be removed. */
        private string[] shown = {};

        public override async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            yield backend.run_maintenance (step, sink, c, shown);
        }

        public override async TaskEstimate estimate (Cancellable? c = null) throws Error {
            uint64 bytes = 0;
            string[] items = {};
            yield Async.exec (() => { items = backend.find_orphans (out bytes); }, c);
            var est = new TaskEstimate ();
            est.items = items;
            shown = items;
            est.reclaimable_bytes = bytes;
            est.summary = items.length == 0 ? _("None found")
                                            : ngettext ("%d package", "%d packages", items.length).printf (items.length);
            return est;
        }
    }

    /*
     * Checks every installed file (eopkg check) and reinstalls broken
     * packages. Reads every file, so there's no estimate.
     */
    public class VerifyTask : EopkgTask {
        private string? last = null;
        public VerifyTask (EopkgBackend b) { base (b); }

        protected override string step { get { return "verify"; } }
        public override string id { get { return "eopkg.verify"; } }
        public override string title { get { return _("Check installed packages"); } }
        public override string description {
            get { return _("Reinstalls packages with damaged or missing files."); }
        }
        public override TaskImpact impact { get { return TaskImpact.REPAIR; } }
        public override TaskCategory category { get { return TaskCategory.REPAIR; } }

        public override async TaskEstimate estimate (Cancellable? c = null) throws Error {
            var est = new TaskEstimate ();
            est.summary = last ?? _("Finds and repairs damaged packages");
            return est;
        }

        public override string? outcome () { return last; }

        public override async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            var r = yield backend.run_maintenance (step, sink, c);
            last = r != null ? describe (r) : null;
        }

        /* Summary of the last check. */
        public static string describe (Json.Object r) {
            int checked = (int) r.get_int_member_with_default ("checked", 0);
            var broken = strings (r, "broken");
            if (broken.length == 0) return ngettext ("%d package is intact.", "All %d packages are intact.", checked).printf (checked);
            var repaired = strings (r, "repaired");
            var skipped = strings (r, "skipped");
            var s = new StringBuilder (ngettext ("%d of %d package had missing or damaged files.", "%d of %d packages had missing or damaged files.", checked).printf (broken.length, checked));
            if (repaired.length > 0) s.append (" " + _("Reinstalled: %s.").printf (string.joinv (", ", repaired)));
            if (skipped.length > 0) s.append (" " + _("Couldn't reinstall: %s.").printf (string.joinv (", ", skipped)));
            return s.str;
        }

        private static string[] strings (Json.Object o, string key) {
            return JsonUtil.strings (o, key);
        }
    }

    /*
     * A repair that runs one fixed command through the helper: rebuilding
     * eopkg's database, running the system triggers again, updating the
     * boot entries. Shown only where the program is installed.
     */
    public class CommandTask : EopkgTask {
        private string _step;
        private string _id;
        private string _title;
        private string _description;
        private string _summary;
        private bool ran = false;

        public CommandTask (EopkgBackend b, string step, string title, string summary, string description) {
            base (b);
            _step = step;
            _id = "eopkg." + step;
            _title = title;
            _description = description;
            _summary = summary;
        }

        protected override string step { get { return _step; } }
        public override string id { get { return _id; } }
        public override string title { get { return _title; } }
        public override string description { get { return _description; } }
        public override TaskImpact impact { get { return TaskImpact.RUN; } }
        public override TaskCategory category { get { return TaskCategory.REPAIR; } }

        public override async TaskEstimate estimate (Cancellable? c = null) throws Error {
            var est = new TaskEstimate ();
            est.summary = ran ? _("Done") : _summary;
            return est;
        }

        public override async void run (ProgressSink sink, Cancellable? c = null) throws Error {
            yield backend.run_maintenance (step, sink, c);
            ran = true;
        }

        /* The repair commands available on this system. */
        public static MaintenanceTask[] available (EopkgBackend b) {
            MaintenanceTask[] out = {};
            out += new CommandTask (b, "rebuild-db", _("Rebuild the package database"),
                _("Writes the package database again"),
                _("Builds eopkg's database again from the installed packages."));
            if (FileUtils.test (b.path ("usr/bin/usysconf"), FileTest.IS_EXECUTABLE))
                out += new CommandTask (b, "system-triggers", _("Run the system triggers again"),
                    _("Updates caches and system files"),
                    _("Updates caches, fonts, icons, kernel modules and other system files."));
            if (FileUtils.test (b.path ("usr/bin/clr-boot-manager"), FileTest.IS_EXECUTABLE))
                out += new CommandTask (b, "boot-update", _("Update the boot menu"),
                    _("Writes the boot entries again"),
                    _("Writes the boot entries for the installed kernels again."));
            return out;
        }
    }
}
