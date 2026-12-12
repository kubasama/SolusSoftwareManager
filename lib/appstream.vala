/*
 * A minimal AppStream catalog reader, used for Flatpak remotes and Solus's
 * swcatalog. The caller passes icon_dirs because cached icons live in
 * different places per catalog.
 */
namespace SolusSM {

    public class AppInfo {
        public string  id = "";
        public string  name = "";
        public string  summary = "";
        public string  description = "";
        public string? version = null;
        public string? bundle = null;        // flatpak ref
        public string? icon_path = null;     // cached icon file
        public string? stock_icon = null;    // themed icon name
        public string? pkgname = null;       // distribution package (swcatalog)
        public string? developer = null;
        public string? launchable = null;    // desktop file id that starts the app
        /* One URL per screenshot, the image closest to 750 px wide. */
        public GenericArray<string> shots = new GenericArray<string> ();
        public GenericArray<string> shot_captions = new GenericArray<string> ();

        public string[] screenshots { owned get { string[] r = {}; foreach (var x in shots) r += x; return r; } }
        public string[] captions { owned get { string[] r = {}; foreach (var x in shot_captions) r += x; return r; } }
        public string? homepage = null;
        public string? license = null;
        public uint64  installed_size = 0;
    }

    public class AppStream : XmlReader {
        private GenericArray<AppInfo> apps = new GenericArray<AppInfo> ();
        private string[] icon_dirs;
        private string origin = "";
        /* Base for relative screenshot and icon URLs. */
        private string media_base = "";
        private string? shot_best = null;
        private int shot_best_score = int.MAX;
        private string? shot_caption = null;
        private int img_width = 0;
        private AppInfo? cur = null;
        /*
         * Depth of the element that started a translation, -1 outside one.
         * Its contents are skipped. Newer catalogs set xml:lang on
         * <description>, not on each paragraph.
         */
        private int foreign_depth = -1;
        private string? attr_type = null;
        private string? icon_size = null;
        private bool seen_release = false;
        private bool last_was_li = false;
        private StringBuilder desc = new StringBuilder ();

        /* In icon_dirs, "%s" is replaced by the size ("64x64") and "@origin@" by the catalog origin. */
        /* A catalog in memory, gzipped or not (a Flatpak bundle's). */
        public static GenericArray<AppInfo> parse_bytes (Bytes data, string[] icon_dirs) throws Error {
            InputStream s = new MemoryInputStream.from_bytes (data);
            if (data.length > 2 && data[0] == 0x1f && data[1] == 0x8b)
                s = new ConverterInputStream (s, new ZlibDecompressor (ZlibCompressorFormat.GZIP));
            var out_s = new MemoryOutputStream.resizable ();
            out_s.splice (s, OutputStreamSpliceFlags.CLOSE_SOURCE | OutputStreamSpliceFlags.CLOSE_TARGET);
            var bytes = out_s.steal_as_bytes ();
            var p = new AppStream ();
            p.icon_dirs = icon_dirs;
            p.parse_data ((string) bytes.get_data ()[0:bytes.length]);
            return p.apps;
        }

        public static GenericArray<AppInfo> parse (File file, string[] icon_dirs) throws Error {
            var p = new AppStream ();
            p.icon_dirs = icon_dirs;
            p.parse_file (file.get_path ());
            return p.apps;
        }

        protected override void start (string el, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) throws MarkupError {
            attr_type = null;
            string? height = null;
            img_width = 0;
            for (int i = 0; i < names.length; i++) {
                if (names[i] == "xml:lang") {
                    if (values[i] != "en" && values[i] != "C" && foreign_depth < 0) foreign_depth = depth;
                }
                else if (names[i] == "type") attr_type = values[i];
                else if (names[i] == "height") height = values[i];
                else if (names[i] == "width") img_width = int.parse (values[i]);
                else if (names[i] == "origin" && el == "components") origin = values[i];
                else if (names[i] == "media_baseurl" && el == "components") media_base = values[i];
                else if (names[i] == "version" && el == "release" && cur != null && !seen_release) {
                    cur.version = values[i];
                    seen_release = true;
                }
            }
            if (el == "component") {
                cur = new AppInfo ();
                seen_release = false;
                last_was_li = false;
                desc.truncate ();
            } else if (el == "icon") {
                icon_size = height;
            } else if (el == "screenshot") {
                shot_best = null;
                shot_best_score = int.MAX;
                shot_caption = null;
            }
        }

        protected override void end (string el) throws MarkupError {
            bool lang_ok = foreign_depth < 0;
            if (depth == foreign_depth) foreign_depth = -1;
            if (cur == null) return;
            unowned string p = parent ();
            if (el == "component") {
                if (desc.len > 0) cur.description = desc.str.strip ();
                if (cur.id != "") apps.add (cur);
                cur = null;
                return;
            }
            if (p == "component" && lang_ok) {
                var v = text ();
                switch (el) {
                case "id":              cur.id = v; break;
                case "name":            if (cur.name == "") cur.name = v; break;
                case "summary":         if (cur.summary == "") cur.summary = v; break;
                case "project_license": cur.license = v; break;
                case "bundle":          if (attr_type == "flatpak") cur.bundle = v; break;
                case "url":             if (attr_type == "homepage") cur.homepage = v; break;
                case "pkgname":         cur.pkgname = v; break;
                case "launchable":      if (attr_type == "desktop-id" && cur.launchable == null) cur.launchable = v; break;
                case "developer_name":  if (cur.developer == null) cur.developer = v; break;
                case "icon":
                    if (attr_type == "stock" && v != "") cur.stock_icon = v;
                    else if (attr_type == "cached" && v != "" && (cur.icon_path == null || icon_size == "128"))
                        resolve_icon (v, icon_size ?? "64");
                    break;
                }
            } else if (el == "name" && p == "developer" && lang_ok) {
                if (cur.developer == null) cur.developer = text ();
            } else if (el == "image" && p == "screenshot") {
                // Prefer an image near 750 px. Source images are often huge.
                var v = text ();
                int w = img_width > 0 ? img_width : 1600;
                int score = (w - 750).abs () + (attr_type == "source" ? 200 : 0);
                if (v != "" && score < shot_best_score) { shot_best = absolute (v); shot_best_score = score; }
            } else if (el == "caption" && p == "screenshot" && lang_ok) {
                shot_caption = text ();
            } else if (el == "screenshot") {
                if (shot_best != null) {
                    cur.shots.add (shot_best);
                    cur.shot_captions.add (shot_caption ?? "");
                }
            } else if ((el == "p" || el == "li") && lang_ok && depth > 1 && inside ("description")) {
                // Blank line between paragraphs, not between list items.
                if (desc.len > 0) desc.append (el == "li" && last_was_li ? "\n" : "\n\n");
                desc.append ((el == "li" ? "• " : "") + text ());
                last_was_li = el == "li";
            } else if (el == "size" && p == "sizes" && attr_type == "installed") {
                cur.installed_size = uint64.parse (text ());
            }
        }

        private string absolute (string url) {
            if ("://" in url || media_base == "") return url;
            string sep = "/";
            if (media_base.has_suffix ("/") || url.has_prefix ("/")) sep = "";
            return media_base + sep + url;
        }

        private void resolve_icon (string file, string size) {
            foreach (var d in icon_dirs) {
                var dir = d.replace ("@origin@", origin).replace ("%s", size + "x" + size);
                var path = Path.build_filename (dir, file);
                if (FileUtils.test (path, FileTest.EXISTS)) { cur.icon_path = path; return; }
            }
            if (cur.icon_path == null && icon_dirs.length > 0) {
                // Keep the first guess for catalogs installed without icons.
                var d = icon_dirs[0].replace ("@origin@", origin).replace ("%s", size + "x" + size);
                cur.icon_path = Path.build_filename (d, file);
            }
        }
    }
}
