/* Plain data shared by the backends and the UI. */
namespace SolSM {

    /* A copy of a string list as a string array. GenericArray.data has the wrong C type for string[]. */
    public string[] strv (GenericArray<string> list) {
        string[] r = {};
        foreach (var s in list) r += s;
        return r;
    }

    /* Package.origin of local builds. */
    public const string ORIGIN_LOCAL = "local";

    /* Where a package comes from. Used for grouping and badges. */
    public enum SourceKind {
        SYSTEM,    // eopkg
        FLATPAK,
        SNAP,
        FIRMWARE,  // fwupd
        OTHER
    }

    public enum PackageState {
        AVAILABLE,  // in a repo, not installed
        INSTALLED,
        UPDATABLE   // installed, newer version available
    }

    /* An opened package file, next to the build of that package that is installed. */
    public enum FileBuild {
        NEW,     // the package isn't installed
        NEWER,
        SAME,    // the same version, built again
        OLDER
    }

    public enum ActionKind {
        INSTALL,
        REMOVE,
        UPGRADE,
        REINSTALL
    }

    /*
     * A stable handle to a package. The UI passes these instead of Package
     * objects so stale objects never reach a backend.
     */
    public class PackageRef : Object {
        public string backend_id { get; construct; }  // "eopkg", "flatpak", ...
        public string id         { get; construct; }  // "firefox", "app/org.gimp.GIMP/x86_64/stable"

        public PackageRef (string backend_id, string id) {
            Object (backend_id: backend_id, id: id);
        }

        public string to_string () {
            return "%s:%s".printf (backend_id, id);
        }

        public static uint hash (PackageRef r) {
            return str_hash (r.to_string ());
        }

        public static bool equal (PackageRef a, PackageRef b) {
            return a.backend_id == b.backend_id && a.id == b.id;
        }
    }

    /*
     * What lists show. Lists hold thousands of these, so anything expensive
     * to get belongs in PackageDetails, which is fetched on demand.
     */
    public class Package : Object {
        public PackageRef   pkg_ref           { get; construct; }
        public SourceKind   source            { get; construct; }
        public string       name              { get; set; }
        public string       summary           { get; set; default = ""; }
        public string?      installed_version { get; set; default = null; }
        public string?      available_version { get; set; default = null; }
        public PackageState state             { get; set; }
        public uint64       installed_size    { get; set; default = 0; }
        public uint64       download_size     { get; set; default = 0; }
        public string?      appstream_id      { get; set; default = null; }
        /* The desktop file id that starts the app, if it has one ("org.gimp.GIMP.desktop"). */
        public string?      launchable        { get; set; default = null; }
        /*
         * Source of the available version ("Solus", "flathub"). With several
         * eopkg repos the highest-priority one wins, as in eopkg.
         */
        public string?      origin            { get; set; default = null; }
        /*
         * One line for the origin badge's tooltip: where exactly the version comes
         * from ("universe, noble-updates"). null for the generic text.
         */
        public string?      origin_detail     { get; set; default = null; }
        /* The key of the backend's SourceOption it belongs to: "flatpak", "runtimes". */
        public string       source_key        { get; set; default = ""; }
        /* eopkg release numbers. Updates are decided on these, not on versions. */
        public int          installed_release { get; set; default = 0; }
        public int          available_release { get; set; default = 0; }
        /*
         * Identifies the offered build where a rebuild can keep its version:
         * Flatpak's commit, Snap's revision. null if the version and release do.
         */
        public string?      available_build   { get; set; default = null; }
        /* Not from any enabled source, or a local build of a repo package. */
        public bool         is_local          { get; set; default = false; }
        /* Installed as a dependency. */
        public bool         is_auto_installed { get; set; default = false; }
        /* Flatpak runtimes and extensions. Hidden unless asked for. */
        /* Something apps run on (Flatpak runtimes). Updated along with its apps. */
        public bool         is_runtime { get; set; default = false; }
        /* No download size is known before the change runs. */
        public bool         size_unknown { get; set; default = false; }
        /* download_size is an upper bound: Flatpak only fetches what changed. */
        public bool         size_is_maximum { get; set; default = false; }
        /* Updates page group if not the backend's own, e.g. "third-party". */
        public string?      update_group { get; set; default = null; }
        /* Why it can't be removed. The UI says it in words. */
        public RemovalBlock removal_block { get; set; default = RemovalBlock.NONE; }
        /* Flatpak apps: their runtime, e.g. "org.kde.Platform/x86_64/6.9". */
        public string?      runtime           { get; set; default = null; }
        /* Icon file from AppStream. */
        public string?      icon_path         { get; set; default = null; }
        /* Icon in an online store, used when there is no other: "https://…". */
        public string?      icon_url          { get; set; default = null; }
        /* Unix times, 0 if unknown. */
        /* Of an opened file. The backend sets it, as only it can compare its versions. */
        public FileBuild    file_build        { get; set; default = FileBuild.NEW; }
        public int64        installed_at      { get; set; default = 0; }
        public int64        updated_at        { get; set; default = 0; }
        /* Themed icon name, for things that aren't apps (devices). */
        public string?      icon_name         { get; set; default = null; }

        /* Health of installed packages */
        /* Date of the installed build's newest release entry. */
        public DateTime?    last_release      { get; set; default = null; }
        /* Listed in the repo's <Obsoletes>, so retired by the distribution. */
        public bool         is_obsolete       { get; set; default = false; }
        /* Local, with no release for a long time. */
        public bool         is_stale          { get; set; default = false; }
        /* Runtime dependencies that are neither installed nor available. */
        public string[]     missing_deps      { get; set; default = {}; }
        public bool         is_security       { get; set; default = false; }
        public bool         needs_reboot      { get; set; default = false; }

        public Package (PackageRef pkg_ref, SourceKind source, string name) {
            Object (pkg_ref: pkg_ref, source: source, name: name);
        }
    }

    public enum RemovalBlock {
        NONE,
        BASE_SYSTEM   // the package manager refuses, e.g. eopkg's system.base
    }

    /*
     * Something the details page lists about a package. Backends give the
     * kind and the raw value; the UI chooses the words.
     */
    public enum FactKind {
        PACKAGE,        // "firefox 146.0-302"
        RELEASED,       // a date
        COMPONENT,      // "network.web.browser"
        DEPENDENCIES,   // a count
        PACKAGER,       // "Name <email>"
        MISSING,        // dependency names
        RECIPE,         // "spotify 1.2-3"
        BUILT_LOCALLY,  // no value: built on this computer from the vendor's download
        INSTALLATION,   // Scope.SYSTEM or Scope.USER
        REMOTE,         // "flathub"
        CONFINEMENT,    // "strict", "classic"
        CHANNEL,        // "latest/stable"
        REVISION,       // "123"
        UPDATED_BY,     // "fwupd (uefi_capsule)"
        APPLIED_ON_RESTART,  // no value
        OWN             // the backend's own label, translated: add_own_fact ()
    }

    public class Fact : Object {
        public FactKind kind { get; construct; }
        public string value { get; construct; }
        /* For OWN. */
        public string label { get; construct; default = ""; }
        public Fact (FactKind kind, string value = "") { Object (kind: kind, value: value); }
        public Fact.own (string label, string value) { Object (kind: FactKind.OWN, label: label, value: value); }
    }

    /*
     * A note for the confirmation dialog. Backends give the kind and its
     * arguments (package names, numbers); the UI chooses the words.
     */
    public enum WarningKind {
        ALREADY_INSTALLED,       // package
        NO_UPDATE,               // package
        NOT_INSTALLED,           // package
        BASE_SYSTEM,             // package: the package manager will refuse to remove it
        DEPENDENCY_UNAVAILABLE,  // package, dependency
        DEPENDENCY_TOO_OLD,      // package, dependency, minimum release
        NO_RECIPE,               // package: nothing to build it from, skipped
        BUILD_TOOL_MISSING,      // tool package: needed for building, in no repository
        EXTRA_DOWNLOADS,         // runtimes or other parts may be downloaded too
        FULL_SYSTEM_ACCESS,      // package: not sandboxed (classic snap)
        KEEP_POWERED,            // device: keep the computer plugged in
        UNUSABLE_DURING_UPDATE,  // device
        FROM_FILE,               // package, file name: from a file, not from a source
        THIRD_PARTY_SOURCE,      // package, source: not part of the distribution (a PPA)
        RESTRICTED_SOURCE,       // package, source: licensing restrictions or limited support
        ALSO_NEEDED,             // packages: found out only when running it, after the first confirmation
        OWN_TEXT                 // a sentence of the backend's own, translated
    }

    public class PlanWarning : Object {
        public WarningKind kind { get; construct; }
        public string[] args { get; construct; }
        public PlanWarning (WarningKind kind, string[] args = {}) { Object (kind: kind, args: args); }

        /* The argument at i, "" if missing. */
        public string arg (int i) { return i < args.length ? args[i] : ""; }
    }

    public class ChangelogEntry : Object {
        public string    version  { get; set; }
        public string    release  { get; set; default = ""; }
        public DateTime? date     { get; set; default = null; }
        public string    text     { get; set; default = ""; }
    }

    /* Extra info for the details page, fetched on demand. */
    public class PackageDetails : Object {
        public Package  package     { get; construct; }
        public string   description { get; set; default = ""; }
        public string?  homepage    { get; set; default = null; }
        public string?  license     { get; set; default = null; }
        public string?  developer   { get; set; default = null; }
        /* Screenshot URLs and their captions ("" if none). */
        public string[] screenshots { get; set; default = {}; }
        public string[] captions    { get; set; default = {}; }
        /* Extra facts for the details page. */
        public GenericArray<Fact> facts { get; default = new GenericArray<Fact> (); }
        public string?  packager    { get; set; default = null; }  // "Name <email>"
        public string[] depends     { get; set; default = {}; }
        public GenericArray<ChangelogEntry> changelog { get; default = new GenericArray<ChangelogEntry> (); }

        public PackageDetails (Package package) {
            Object (package: package);
        }

        public void add_fact (FactKind kind, string value = "") {
            facts.add (new Fact (kind, value));
        }

        /* One that only this package manager has. The backend translates the label. */
        public void add_own_fact (string label, string value) {
            facts.add (new Fact.own (label, value));
        }
    }

    public errordomain BackendError {
        LOCKED,          // another package manager holds the lock
        NOT_AUTHORIZED,  // polkit denied or dismissed
        NETWORK,
        CONFLICT,        // dependency or file conflict
        NOT_FOUND,
        UNSUPPORTED,     // the backend can't do this
        PLAN_CHANGED,    // execute () would do more than the plan said, so it did nothing. The plan
                         // now has everything: show it again before running it
        UNSURE,          // the backend met something it doesn't know and stopped
        FAILED           // anything else, see the message
    }
}
