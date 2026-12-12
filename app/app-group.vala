/* Groups the same app from several sources into one entry, by AppStream id or name. */
namespace SolusSM.App {

    /* The source kinds offered in the Browse and Installed filters. */
    namespace SourceKinds {
        public const string SOLUS = "solus";
        public const string THIRD = "third";
        public const string LOCAL = "local";
        public const string FLATPAK = "flatpak";
        public const string RUNTIMES = "runtimes";
        public const string SNAP = "snap";
        public const string OTHER = "other";

        /* The kind of a package. */
        public string of (Package p) {
            if (p.source == SourceKind.FLATPAK) return p.is_runtime ? RUNTIMES : FLATPAK;
            if (p.source == SourceKind.SNAP) return SNAP;
            if (p.source != SourceKind.SYSTEM) return OTHER;
            if (p.origin == ORIGIN_THIRD_PARTY) return THIRD;
            if (p.is_local) return LOCAL;
            return SOLUS;
        }
    }


    public class AppGroup : Object {
        public GenericArray<Package> members = new GenericArray<Package> ();
        /* The installed package, or else the one from the preferred source. */
        public Package primary;

        public string display_name {
            get {
                // Prefer AppStream names over package names.
                foreach (var m in members) if (m.source == SourceKind.FLATPAK) return m.name;
                return primary.name;
            }
        }

        public bool has_backend (string id) {
            foreach (var m in members) if (m.pkg_ref.backend_id == id) return true;
            return false;
        }

        public string summary {
            get {
                if (primary.summary != "") return primary.summary;
                foreach (var m in members) if (m.summary != "") return m.summary;
                return "";
            }
        }

        public bool contains_ref (PackageRef r) {
            foreach (var m in members) if (PackageRef.equal (m.pkg_ref, r)) return true;
            return false;
        }

        public static AppGroup single (Package p) {
            var g = new AppGroup ();
            g.primary = p;
            g.members.add (p);
            return g;
        }

        public Package? installed_member () {
            foreach (var m in members) if (m.state != PackageState.AVAILABLE) return m;
            return null;
        }

        public Package icon_source () {
            if (primary.icon_path != null) return primary;
            foreach (var m in members) if (m.icon_path != null) return m;
            return primary;
        }

        private static string norm_id (string? id) {
            if (id == null || id == "") return "";
            var s = id.down ();
            if (s.has_suffix (".desktop")) s = s.substring (0, s.length - 8);
            return "id:" + s;
        }

        private static string norm_name (string name) {
            var b = new StringBuilder ("name:");
            unichar c;
            int i = 0;
            while (name.down ().get_next_char (ref i, out c)) if (c.isalnum ()) b.append_unichar (c);
            return b.str;
        }

        private static string tail_key (string? id) {
            if (id == null) return "";
            var s = id;
            if (s.has_suffix (".desktop")) s = s.substring (0, s.length - 8);
            var dot = s.last_index_of (".");
            if (dot < 0) return "";   // not reverse-DNS
            return norm_name (s.substring (dot + 1));
        }

        /* Lower is better. Installed first, then by source order, then system-wide Flatpak. */
        private static int rank (Package p, string[] order) {
            int r = 0;
            if (p.state == PackageState.AVAILABLE) r += 1000;
            var k = SourceKinds.of (p);
            int pos = order.length;
            for (int i = 0; i < order.length; i++) if (order[i] == k) { pos = i; break; }
            r += pos * 10;
            if (p.source == SourceKind.FLATPAK && Scope.of_package (p.pkg_ref.id) == Scope.USER) r += 1;
            return r;
        }

        public static GenericArray<AppGroup> group (GenericArray<Package> pkgs, string[] order) {
            var groups = new GenericArray<AppGroup> ();
            var by_key = new HashTable<string, AppGroup> (str_hash, str_equal);
            foreach (var p in pkgs) {
                var idk = norm_id (p.appstream_id);
                var nk = norm_name (p.name);
                // org.gimp.GIMP matches the Solus package "gimp".
                var tk = tail_key (p.appstream_id);
                AppGroup? g = null;
                if (idk != "") g = by_key.lookup (idk);
                if (g == null) g = by_key.lookup (nk);
                if (g == null && tk != "") g = by_key.lookup (tk);
                // Never group two packages from the same backend.
                if (g != null && g.has_backend (p.pkg_ref.backend_id)) g = null;
                if (g == null) {
                    g = new AppGroup ();
                    g.primary = p;
                    groups.add (g);
                }
                g.members.add (p);
                if (rank (p, order) < rank (g.primary, order)) g.primary = p;
                if (idk != "" && !by_key.contains (idk)) by_key.insert (idk, g);
                if (!by_key.contains (nk)) by_key.insert (nk, g);
                if (tk != "" && !by_key.contains (tk)) by_key.insert (tk, g);
            }
            return groups;
        }
    }
}
