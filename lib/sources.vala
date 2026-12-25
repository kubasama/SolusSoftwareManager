/* Repositories and remotes. The Sources dialog is built from this interface. */
namespace SolSM {

    /*
     * Opens package files from outside a source: a Flatpak bundle, a
     * .flatpakref or an .eopkg someone downloaded. The package it returns can
     * be planned and installed like any other of the backend's packages.
     */
    public interface FileProvider : Object {
        /* The package format's name, e.g. "Flatpak" or "eopkg". */
        public abstract string file_format ();
        /* Content types it opens, e.g. "application/vnd.flatpak". */
        public abstract string[] file_types ();
        /* File name endings it opens, e.g. ".flatpak". */
        public abstract string[] file_suffixes ();
        public abstract async Package open_file (File file, Cancellable? c = null) throws Error;

        /* content_type is what GIO detected; the name decides when GIO doesn't know the type. */
        public virtual bool can_open (File file, string content_type) {
            if (content_type in file_types ()) return true;
            var n = file.get_basename () ?? "";
            foreach (var s in file_suffixes ()) if (n.has_suffix (s)) return true;
            return false;
        }
    }

    public class PackageSource : Object {
        public string  backend_id { get; construct; }
        public string  name       { get; construct; }   // "Solus", "flathub"
        public string  url        { get; set; }
        public bool    enabled    { get; set; default = true; }
        public int     priority   { get; set; default = 0; } // 0 is highest
        public string? title      { get; set; default = null; } // display name, if any
        /* In the user's own installation (Flatpak), not the system's. The UI says so next to the title. */
        public bool    per_user   { get; set; default = false; }
        public DateTime? last_refreshed { get; set; default = null; }
        /* The distribution's own repository. Without it there are no system updates. */
        public bool    essential  { get; set; default = false; }

        public PackageSource (string backend_id, string name, string url) {
            Object (backend_id: backend_id, name: name, url: url);
        }
    }

    /*
     * Numbers for sources where a higher priority wins, given in the wanted order, highest
     * first: strictly falling, with as few changed as possible from the last one up.
     */
    public int[] falling_priorities (int[] now) {
        int[] r = now;
        for (int i = r.length - 2; i >= 0; i--) if (r[i] <= r[i + 1]) r[i] = r[i + 1] + 1;
        return r;
    }

    /* How the Sources dialog shows a provider's sources and its Add form. */
    public class SourceFormInfo : Object {
        public string list_title { get; set; default = _("Sources"); }        // "Solus repositories"
        public string list_note { get; set; default = ""; }
        public bool highest_priority_first { get; set; default = false; } // otherwise list order is priority
        public string add_title { get; set; default = _("Source"); }          // "Flatpak remote"
        public string url_placeholder { get; set; default = ""; }
        public string url_help { get; set; default = ""; }
        /* Regex the address must match before Add is enabled. */
        public string url_pattern { get; set; default = "^\\S+$"; }
        /* Offer "Current user only". add_source() then gets "<name> (user)" or "<name> (system)". */
        public bool per_user { get; set; default = false; }
        /* What can be done besides enabling and disabling. */
        public bool can_add { get; set; default = true; }
        public bool can_remove { get; set; default = true; }
        public bool can_reorder { get; set; default = true; }
        /* A source's address can be changed (edit_source). */
        public bool can_edit { get; set; default = false; }
        /* ...and its title. */
        public bool can_edit_title { get; set; default = false; }
        /* Regex for a changed address; empty means url_pattern. */
        public string edit_url_pattern { get; set; default = ""; }
    }

    public interface SourceProvider : Object {
        public virtual SourceFormInfo source_form () { return new SourceFormInfo (); }

        /* May be asked before the backend has loaded, so read it from the configuration. */
        public abstract async GenericArray<PackageSource> list_sources (Cancellable? c = null) throws Error;

        public abstract async void add_source (string name, string url,
                                               ProgressSink sink, Cancellable? c = null) throws Error;
        public abstract async void remove_source (string name,
                                                  ProgressSink sink, Cancellable? c = null) throws Error;
        public abstract async void set_source_enabled (string name, bool enabled,
                                                       ProgressSink sink, Cancellable? c = null) throws Error;
        public abstract async void set_source_priority (string name, int priority,
                                                        ProgressSink sink, Cancellable? c = null) throws Error;
        /* Changes the address, and the title if `title` isn't null. Only when the form has can_edit. */
        public virtual async void edit_source (string name, string url, string? title,
                                               ProgressSink sink, Cancellable? c = null) throws Error {
            throw new BackendError.UNSUPPORTED (_("This source can't be changed"));
        }
    }

    /*
     * Devices with updatable firmware, for the Firmware page. Devices are
     * Packages, UPDATABLE when there is an update. Updating is an UPGRADE.
     */
    public interface DeviceProvider : Object {
        public abstract async GenericArray<Package> list_devices (Cancellable? c = null) throws Error;
        /* What it covers, for its switch in Preferences: "Updates for hardware using fwupd." */
        public abstract string devices_summary ();
    }
}

/*
 * Flatpak has a system and a per-user installation. Its sources are named
 * "<remote> (system)" or "<remote> (user)", and its package ids are
 * "<installation>:<ref>". These helpers are the only place that knows the
 * format.
 */
namespace SolSM.Scope {
    public const string SYSTEM = "system";
    public const string USER = "user";

    /* "flathub (user)" */
    public string source_name (string name, bool user) {
        return "%s (%s)".printf (name, user ? USER : SYSTEM);
    }

    /* Splits "flathub (user)". A name without a scope is a system one. */
    public void parse_source (string scoped, out string name, out string scope) {
        name = scoped;
        scope = SYSTEM;
        var open = scoped.last_index_of (" (");
        if (open > 0 && scoped.has_suffix (")")) {
            name = scoped.substring (0, open);
            scope = scoped.substring (open + 2, scoped.length - open - 3);
        }
    }

    /* "user:app/org.gimp.GIMP/x86_64/stable" */
    public string package_id (string scope, string rest) {
        return scope + ":" + rest;
    }

    /* The installation of a package id, SYSTEM if it has none. */
    public string of_package (string id) {
        var i = id.index_of (":");
        return i > 0 ? id.substring (0, i) : SYSTEM;
    }

    /* The id without its installation. */
    public string strip_package (string id) {
        var i = id.index_of (":");
        return i >= 0 ? id.substring (i + 1) : id;
    }

}
