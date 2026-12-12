/*
 * Base class for the streaming XML readers (eopkg index and metadata,
 * history, repos, pspec, AppStream). It keeps the element path and the
 * text, so subclasses only say what an element means.
 *
 * Element names are interned, so keeping the path allocates nothing for the
 * millions of elements in a repo index. During start () and end () the
 * current element is on the path: parent (0) is the element itself,
 * parent (1) its parent and so on.
 */
namespace SolusSM {

    public abstract class XmlReader {
        private Quark[] path = new Quark[32];
        /* Number of open elements, the current one included. */
        protected int depth { get; private set; default = 0; }
        private StringBuilder buf = new StringBuilder ();
        /* Collect text only while true. Readers that need little text turn it off. */
        protected bool collect_text = true;

        protected abstract void start (string el, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) throws MarkupError;
        protected abstract void end (string el) throws MarkupError;

        /* The element `up` levels above the current one, "" above the root. */
        protected unowned string parent (int up = 1) {
            int i = depth - 1 - up;
            return i >= 0 ? path[i].to_string () : "";
        }

        /* Whether an element of this name is open, the current one included. */
        protected bool inside (string el) {
            var q = Quark.try_string (el);
            if (q == 0) return false;
            for (int i = 0; i < depth; i++) if (path[i] == q) return true;
            return false;
        }

        /* The current element's text, stripped. Text of child elements isn't included. */
        protected string text () {
            return buf.str.strip ();
        }

        /* The value of an attribute, or null. */
        protected static unowned string? attr ([CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values, string name) {
            for (int i = 0; i < names.length; i++) if (names[i] == name) return values[i];
            return null;
        }

        /* Streams a file. Files ending in .gz are decompressed. */
        public void parse_file (string path) throws Error {
            var file = File.new_for_path (path);
            InputStream s = file.read ();
            if (path.has_suffix (".gz"))
                s = new ConverterInputStream (s, new ZlibDecompressor (ZlibCompressorFormat.GZIP));
            // GMarkup keeps a pointer to the callbacks, so the context lives only in this function.
            reset ();
            Markup.Parser callbacks = { on_start, on_end, on_text, null, null };
            var ctx = Markup.new_context (callbacks, MarkupParseFlags.TREAT_CDATA_AS_TEXT, this, null);
            var chunk = new uint8[256 * 1024];
            ssize_t n;
            while ((n = s.read (chunk)) > 0) ctx.parse ((string) chunk, n);
            ctx.end_parse ();
        }

        /* Parses a whole document. GMarkup rejects <!DOCTYPE>, so it's dropped first. */
        public void parse_data (string xml) throws Error {
            string data = xml;
            int dt = data.index_of ("<!DOCTYPE");
            if (dt >= 0) {
                int close = data.index_of (">", dt);
                if (close > dt) data = data.substring (0, dt) + data.substring (close + 1);
            }
            reset ();
            Markup.Parser callbacks = { on_start, on_end, on_text, null, null };
            var ctx = Markup.new_context (callbacks, MarkupParseFlags.TREAT_CDATA_AS_TEXT, this, null);
            ctx.parse (data, data.length);
            ctx.end_parse ();
        }

        private void reset () {
            depth = 0;
            buf.truncate ();
        }

        private void on_start (MarkupParseContext c, string el,
                               [CCode (type = "const gchar**")] string[] names,
                               [CCode (type = "const gchar**")] string[] values) throws MarkupError {
            if (depth >= path.length) path.resize (path.length * 2);
            path[depth] = Quark.from_string (el);
            depth++;
            buf.truncate ();
            start (el, names, values);
        }

        private void on_text (MarkupParseContext c, string t, size_t len) throws MarkupError {
            if (collect_text) buf.append_len (t, (ssize_t) len);
        }

        private void on_end (MarkupParseContext c, string el) throws MarkupError {
            end (el);
            depth--;
            buf.truncate ();
        }
    }
}
