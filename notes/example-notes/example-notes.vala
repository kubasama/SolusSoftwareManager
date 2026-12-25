/*
 * Release notes of Example OS above its updates. A real module downloads
 * them (notes/sync-notes reads the Solus blog's feed); this one reads
 * a JSON file, so it shows every part of the contract without a network:
 *
 *   { "title": "...", "date": "2026-12-18", "url": "...", "discussion": "...",
 *     "paragraphs": ["...", "## A heading", "- a list item", ...] }
 */
namespace SolSM.ExampleNotes {

    public class Provider : Object, NotesProvider {
        public string id { get { return "example-notes"; } }
        /* The switch in Preferences → Updates. */
        public string title { get { return _("Release notes"); } }
        public string description { get { return _("Shows the Example OS release notes."); } }

        /*
         * A distribution's module looks for its own system instead:
         *     return Environment.get_os_info (OsInfoKey.ID) == "example";
         */
        public bool is_available () { return FileUtils.test (path, FileTest.EXISTS); }

        /* News of its own, shown with or without updates. Notes about the updates use WITH_SYSTEM_UPDATES. */
        public NotesTiming timing () { return NotesTiming.ALWAYS; }

        public string path { get; construct; }
        /* Notes older than this are left out, 0 to always show them. Release notes go stale with their updates. */
        public int max_age_days { get; set; default = 0; }

        public Provider (string path) {
            Object (path: path);
        }

        /* null hides the card: no notes, or too old. Never throws; the updates matter more. */
        public async Notes? fetch_notes (Cancellable? cancellable = null) {
            Json.Object o;
            try {
                string text;
                FileUtils.get_contents (path, out text);
                o = JsonUtil.parse_object (text);
            } catch (Error e) {
                debug ("example notes: %s", e.message);
                return null;
            }
            var date = new DateTime.from_iso8601 (JsonUtil.str (o, "date") + "T00:00:00Z", null);
            if (max_age_days > 0 && (date == null || new DateTime.now_utc ().difference (date) > max_age_days * TimeSpan.DAY))
                return null;
            return notes_of (o);
        }

        /* The card: a title, a short excerpt, the whole text when opened, and links under it. */
        public static Notes notes_of (Json.Object o) {
            var n = new Notes ();
            n.title = JsonUtil.str (o, "title");
            var paragraphs = JsonUtil.strings (o, "paragraphs");
            var plain = new StringBuilder ();
            var markup = new StringBuilder ();
            foreach (var p in paragraphs) {
                if (plain.len > 0) { plain.append ("\n\n"); markup.append ("\n\n"); }
                if (p.has_prefix ("## ")) {
                    plain.append (p.substring (3));
                    markup.append ("<b>%s</b>".printf (Markup.escape_text (p.substring (3))));
                } else if (p.has_prefix ("- ")) {
                    plain.append ("• " + p.substring (2));
                    markup.append ("• " + Markup.escape_text (p.substring (2)));
                } else {
                    plain.append (p);
                    markup.append (Markup.escape_text (p));
                }
            }
            n.full_text = plain.str;
            n.markup = markup.str;
            if (paragraphs.length > 0) {
                n.excerpt = paragraphs[0];
                n.excerpt_markup = Markup.escape_text (paragraphs[0]);
            }
            if (JsonUtil.str (o, "url") != "") n.links.add (new NotesLink (_("Read the post"), JsonUtil.str (o, "url")));
            if (JsonUtil.str (o, "discussion") != "")
                n.links.add (new NotesLink (_("Discussion"), JsonUtil.str (o, "discussion")));
            return n;
        }
    }
}
