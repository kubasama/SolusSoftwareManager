/*
 * For modules that know where packages outside the repos come from.
 *
 * eopkg records no origin. For an installed package that no repo has, the
 * backend asks each provider. A provider that knows it gives the current
 * version and a build recipe, which the helper builds with eopkg.py.
 */
namespace SolSM.Eopkg {

    public class ExternalInfo {
        public string name = "";
        public string version = "";
        public int    release = 0;
        public string summary = "";
        public string description = "";
        public string homepage = "";
        public string license = "";
        /* What building and running it needs from the repositories. */
        public GenericArray<string> depends = new GenericArray<string> ();
        /* Minimum release for each, 0 if none. */
        public GenericArray<int> depends_min = new GenericArray<int> ();
    }

    public interface OriginProvider : Object {
        /* Shown as the package origin, e.g. "3rd-party". */
        public abstract string id { get; }

        /* Reads local data. Runs on the loader thread. */
        public abstract void load () throws Error;

        /* Fetches new data. Called from EopkgBackend.refresh(). */
        public abstract async void refresh (ProgressSink sink, Cancellable? c = null) throws Error;

        /* null if unknown. Must be thread-safe after load(). */
        public abstract ExternalInfo? lookup (string name);

        /* Everything it can install, for Browse. */
        public virtual string[] all_names () { return {}; }

        /* Package.source_key of its packages. */
        public virtual string source_key () { return id; }

        /*
         * Its row in Preferences → Sources and its badge. The backend makes it
         * the switch of this provider's catalog.
         */
        public virtual SourceOption source_option () { return new SourceOption (source_key (), group_title ()); }


        /* Title of this provider's group on the Updates page. */
        public virtual string group_title () { return id; }

        /* A line under its group on the Updates page. */
        public virtual string group_note () { return ""; }

        /*
         * URL of the pspec.xml for the current version, or null. The helper
         * only accepts URLs matching THIRD_PARTY_RE.
         */
        public virtual string? recipe_url (string name) { return null; }
    }
}
