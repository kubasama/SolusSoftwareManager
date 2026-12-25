/*
 * The interface every package source implements.
 *
 * Reads (list, search, details) have no side effects and don't need root.
 * Changes are planned first: plan() resolves dependencies and sizes so the
 * UI can ask for confirmation, then execute() runs it. Backends report
 * progress through a ProgressSink and never touch the UI.
 */
namespace SolSM {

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
     * Extra software a backend can offer in Browse when switched on in
     * Preferences (eopkg's Third Party recipes). Its row there is a
     * SourceOption with switch_kind CATALOG.
     */
    public class CatalogInfo : Object {
        public string id { get; construct; }
        public string title { get; construct; }

        public CatalogInfo (string id, string title) {
            Object (id: id, title: title);
        }
    }

    /* How a source's switch in Preferences → Sources works. */
    public enum SourceSwitch {
        FIXED,         // always on: the distribution's own repositories
        BACKEND,       // switches the whole backend on and off
        CATALOG,       // switches one of the backend's optional catalogs (catalog_id)
        LOCAL_BUILDS   // shows or hides packages installed from no source
    }

    /*
     * A kind of source a backend offers. Each is a row in Preferences →
     * Sources (switch, install order, badge color), a choice in the Browse
     * and Installed source filters, and the badge of the packages whose
     * Package.source_key is its key.
     */
    public class SourceOption : Object {
        /* Settings, badges and filters use it, so it must not change: "flatpak". */
        public string key { get; construct; }
        public string title { get; construct; }
        /* The line under its row in Preferences. */
        public string summary { get; set; default = ""; }
        /* Its entry in the Browse and Installed filters, "" for the title. */
        public string filter_label { get; set; default = ""; }
        /* Its entry in the Installed filter if different: "Flatpak apps". */
        public string installed_label { get; set; default = ""; }
        public bool in_browse { get; set; default = true; }
        public bool in_installed { get; set; default = true; }
        /* A row in Preferences. Without one it follows the backend (Flatpak runtimes). */
        public bool in_preferences { get; set; default = true; }
        /* Its place in the default install order and in the filters, lowest first. */
        public int rank { get; set; default = 50; }
        /* Default badge color "#rrggbb", "" for the theme's gray. */
        public string color { get; set; default = ""; }
        /* Uses the color of the option with this key instead of its own. */
        public string color_of { get; set; default = ""; }
        /* What the badge says, "" for Package.origin without its installation. */
        public string badge_label { get; set; default = ""; }
        public SourceSwitch switch_kind { get; set; default = SourceSwitch.BACKEND; }
        /* With CATALOG: which of the backend's optional_catalogs (). */
        public string catalog_id { get; set; default = ""; }
        /* A warning next to its title, "" for none, with a short label ("Deprecated"). */
        public string warning { get; set; default = ""; }
        public string warning_label { get; set; default = ""; }
        /* A link under it, "" for none, and its text. */
        public string help_url { get; set; default = ""; }
        public string help_label { get; set; default = _("More information"); }
        /* The backend that offers it. BackendRegistry.source_options () fills it in. */
        public string backend_id { get; set; default = ""; }

        public SourceOption (string key, string title) {
            Object (key: key, title: title);
        }

        public string browse_label () { return filter_label != "" ? filter_label : title; }
        public string installed_filter_label () { return installed_label != "" ? installed_label : browse_label (); }
    }

    /* A line on the About page, a link if url isn't "". */
    public class AboutLine : Object {
        public string text { get; construct; }
        public string url { get; construct; }
        public AboutLine (string text, string url = "") { Object (text: text, url: url); }
    }

    /*
     * Something to know before using a backend, shown as an orange bar above
     * the pages until it's closed or no longer returned.
     */
    public class Notice : Object {
        public string text { get; construct; }
        public Notice (string text) { Object (text: text); }
    }

    public interface Backend : Object {
        public abstract string     id           { get; }  // "eopkg"
        public abstract string     display_name { get; }  // "Ubuntu repositories"
        public abstract SourceKind source       { get; }

        /* False if the package manager isn't installed. Asked once, when it registers. */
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
         * The kinds of source it offers (SourceOption), by default one named
         * after the backend. Every package it lists has one of their keys as
         * Package.source_key. None for a backend outside Preferences → Sources.
         */
        public virtual SourceOption[] source_options () { return { new SourceOption (id, short_name ()) }; }

        /*
         * How the UI names this backend, so the app doesn't have to know which
         * distribution it runs on. The texts of the system package manager
         * (SourceKind.SYSTEM) name the distribution's own software.
         */
        /* Lines for the About page: credits, links, disclaimers. */
        public virtual AboutLine[] about_lines () { return {}; }
        /* The command line tool behind it, for badges: "eopkg". */
        public virtual string tool_name () { return short_name (); }
        /* Why a package is marked obsolete: "Ubuntu has retired this package." */
        public virtual string obsolete_note () { return _("No longer offered by its source."); }

        /* Asked at start and after every reload. Never throws. */
        public virtual async Notice[] notices () { return {}; }

        /* Whether another process is using the package manager right now. */
        public virtual bool is_busy () { return false; }
        /* The message while it is, "" for the app's generic one naming tool_name (). */
        public virtual string busy_message () { return ""; }

        /* Whether refresh() can run without a password prompt. */
        public virtual bool can_refresh_silently () { return true; }
    }
}
