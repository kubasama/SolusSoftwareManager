/*
 * The interface every package source implements.
 *
 * Reads (list, search, details) have no side effects and don't need root.
 * Changes are planned first: plan() resolves dependencies and sizes so the
 * UI can ask for confirmation, then execute() runs it. Backends report
 * progress through a ProgressSink and never touch the UI.
 */
namespace SolusSM {

    /* One user request, before resolution. */
    public class PackageAction : Object {
        public ActionKind kind    { get; construct; }
        public PackageRef pkg_ref { get; construct; }

        public PackageAction (ActionKind kind, PackageRef pkg_ref) {
            Object (kind: kind, pkg_ref: pkg_ref);
        }
    }

    /* What will happen once dependencies are resolved. */
    public class Plan : Object {
        public string backend_id { get; construct; }
        public GenericArray<PackageAction>  requested    { get; default = new GenericArray<PackageAction> (); }
        public GenericArray<Package> to_install   { get; default = new GenericArray<Package> (); }
        public GenericArray<Package> to_upgrade   { get; default = new GenericArray<Package> (); }
        public GenericArray<Package> to_remove    { get; default = new GenericArray<Package> (); }
        /*
         * Removals only: installed dependencies nothing else will need
         * afterwards. The confirmation dialog offers to remove them too.
         */
        public GenericArray<Package> unneeded     { get; default = new GenericArray<Package> (); }
        public uint64 download_size  { get; set; default = 0; }
        /* Sizes aren't known before running (Flatpak). */
        public bool   download_size_unknown { get; set; default = false; }
        /* download_size is an upper bound. Flatpak only fetches what changed. */
        public bool   download_size_is_maximum { get; set; default = false; }
        public int64  disk_delta     { get; set; default = 0; } // can be negative
        public bool   needs_reboot   { get; set; default = false; }
        public bool   needs_root     { get; set; default = true; }
        public GenericArray<PlanWarning> warnings { get; default = new GenericArray<PlanWarning> (); }

        public Plan (string backend_id) {
            Object (backend_id: backend_id);
        }

        public void warn (WarningKind kind, string[] args = {}) {
            warnings.add (new PlanWarning (kind, args));
        }

        public bool is_empty () {
            return to_install.length == 0 && to_upgrade.length == 0 && to_remove.length == 0;
        }
    }

    public enum Phase {
        QUEUED,
        WAITING_FOR_LOCK,
        AUTHORIZING,   // polkit prompt is shown
        DOWNLOADING,
        INSTALLING,
        REMOVING,
        CONFIGURING,   // usysconf triggers
        BUILDING,      // building Third Party packages
        CHECKING,      // verifying installed files
        FINISHED,
        FAILED,
        CANCELLED
    }

    /*
     * How a backend reports progress. A fraction below 0 means the
     * progress is unknown.
     */
    public interface ProgressSink : Object {
        public abstract void set_phase (Phase phase);
        public abstract void set_progress (double fraction);
        public abstract void set_current_item (string? item);
        public abstract void log_line (string line);          // raw output for the details view

        /*
         * Per-file progress for package managers that download several files
         * at once. Sizes in bytes, total 0 if unknown. Optional.
         */
        public virtual void item_started (string name, int64 total) {}
        public virtual void item_progress (string name, int64 completed) {}
        public virtual void item_finished (string name) {}

        /* Items done and total in the current phase, total 0 for no count. */
        public virtual void set_counts (int done, int total) {}
    }

    /*
     * One step of a plan on the progress screen. `group` is the update group
     * the step is for, if not the backend's own (Third Party builds). The UI
     * puts the label in words.
     */
    public class PlanStep : Object {
        public Phase phase { get; construct; }
        public string? group { get; construct; }
        /* Set by the UI. */
        public string? label { get; set; default = null; }

        public PlanStep (Phase phase, string? group = null) {
            Object (phase: phase, group: group);
        }
    }

    /*
     * A group on the Updates page. A package goes into the group named by
     * Package.update_group, or else into its backend's group.
     */
    public class UpdateGroupInfo : Object {
        public string id { get; construct; }
        public string title { get; construct; }
        public string note { get; set; default = ""; }
        /* Updated together only, since a partial eopkg upgrade can break the system. */
        public bool all_or_nothing { get; set; default = false; }
        public SourceKind source { get; set; default = SourceKind.OTHER; }

        public UpdateGroupInfo (string id, string title) {
            Object (id: id, title: title);
        }
    }

    /*
     * Extra software a backend can offer in Browse when turned on in
     * Preferences (eopkg's Third Party recipes).
     */
    public class CatalogInfo : Object {
        public string id { get; construct; }
        public string title { get; construct; }
        public string description { get; set; default = ""; }
        /* Shown as a warning next to the switch, "" for none. */
        public string warning { get; set; default = ""; }
        /* Help link, "" for none. */
        public string help_url { get; set; default = ""; }

        public CatalogInfo (string id, string title) {
            Object (id: id, title: title);
        }
    }

    public interface Backend : Object {
        public abstract string     id           { get; }  // "eopkg"
        public abstract string     display_name { get; }  // "Solus repository"
        public abstract SourceKind source       { get; }

        /* Only one transaction may run at a time system-wide (eopkg). */
        public abstract bool exclusive { get; }

        /* False if the package manager isn't installed. */
        public abstract bool is_available ();

        /* Loads or reloads the package indexes. */
        public abstract async void load (Cancellable? cancellable = null) throws Error;

        /* Fetches new repo metadata. */
        public abstract async void refresh (ProgressSink sink, Cancellable? cancellable = null) throws Error;


        public abstract async GenericArray<Package> list_installed (Cancellable? cancellable = null) throws Error;
        public abstract async GenericArray<Package> list_updates   (Cancellable? cancellable = null) throws Error;
        public abstract async GenericArray<Package> search (string query, Cancellable? cancellable = null) throws Error;
        public abstract async PackageDetails get_details (PackageRef pkg_ref, Cancellable? cancellable = null) throws Error;


        public abstract async Plan plan (PackageAction[] actions, Cancellable? cancellable = null) throws Error;
        public abstract async void execute (Plan plan, ProgressSink sink, Cancellable? cancellable = null) throws Error;

        /* Updates must be installed all together (eopkg). */
        public virtual bool updates_all_or_nothing () { return false; }
        /* Installs need pending updates done first (eopkg). */
        public virtual bool installs_need_current_system () { return false; }
        /* Short name for headers and badges. */
        public virtual string short_name () { return display_name; }
        /* Whether its packages can be removed. Firmware can't be. */
        public virtual bool can_remove () { return true; }
        /* Whether it can be switched off in Preferences. */
        public virtual bool can_be_disabled () { return true; }
        /* Notes shown above this backend's updates. */
        public virtual UpdateNotesProvider? update_notes () { return null; }
        /* A line under the group header on the Updates page, "" for none. */
        public virtual string updates_note () { return ""; }

        /*
         * Groups on the Updates page, in order. By default one group named
         * after the backend.
         */
        public virtual UpdateGroupInfo[] update_groups () {
            var g = new UpdateGroupInfo (id, short_name ());
            g.note = updates_note ();
            g.all_or_nothing = updates_all_or_nothing ();
            g.source = source;
            return { g };
        }

        /* The steps of a plan for the progress screen. Other phases are added as they happen. */
        public virtual PlanStep[] plan_steps (Plan p) {
            PlanStep[] r = {};
            if (p.to_remove.length > 0) r += new PlanStep (Phase.REMOVING);
            if (p.to_install.length + p.to_upgrade.length > 0) {
                if (p.download_size > 0 || p.download_size_unknown) r += new PlanStep (Phase.DOWNLOADING);
                r += new PlanStep (Phase.INSTALLING);
            }
            return r;
        }

        /* Optional Browse catalogs. search() includes the enabled ones. */
        public virtual CatalogInfo[] optional_catalogs () { return {}; }
        public virtual void set_catalog_enabled (string catalog_id, bool enabled) {}

        /*
         * How the UI names this backend, so the app never has to know which
         * distribution it runs on. Only the system package manager (SourceKind.SYSTEM)
         * is asked for these.
         */
        /* The entry in the Browse and Installed source filters: "Solus repository". */
        public virtual string repository_title () { return display_name; }
        /* A line under it in Preferences: "Apps from the Solus repository." */
        public virtual string repository_note () { return ""; }
        /* Placeholder of the Browse search box, "" for the generic one. */
        public virtual string search_hint () { return ""; }
        /* The command line tool behind it, for badges: "eopkg", "apt". */
        public virtual string tool_name () { return short_name (); }

        /* What to tell the user when the package manager is busy; "" for the app's generic text. */
        public virtual string busy_message () { return ""; }

        /* Whether another process is using the package manager right now. */
        public virtual bool is_busy () { return false; }

        /* Whether refresh() can run without a password prompt. */
        public virtual bool can_refresh_silently () { return true; }
    }
}
