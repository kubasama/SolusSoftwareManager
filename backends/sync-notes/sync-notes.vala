/*
 * The weekly sync notes, shown above the Solus updates. They come from the
 * Solus blog's sync notes feed (getsol.us/syncnotes), with a link to the
 * forum thread of the same week; if the blog can't be reached, from the
 * forum post itself (Flarum's JSON API). Replies are cached for a few hours.
 */
namespace SolusSM {

    public class SyncNotesProvider : Object, UpdateNotesProvider {
        public string title { get { return _("Weekly sync notes"); } }
        public string description { get { return _("Shows the weekly Solus update post."); } }

        public async UpdateNotes? fetch_notes (Cancellable? cancellable = null) {
            var n = yield SyncNotes.fetch (cancellable);
            if (n == null || !n.is_current (new DateTime.now_utc ())) return null;
            return n;
        }
    }

    public class SyncNotes : UpdateNotes {
        public const string SITE = "https://getsol.us";
        public const string FEED = SITE + "/syncnotes/index.xml";
        public const string FORUM = "https://discuss.getsol.us";
        public const string API = FORUM + "/api/discussions?include=firstPost&page%5Blimit%5D=25";

        /* The post itself, on the blog or the forum. */
        public string url = "";
        public DateTime? created = null;
        public bool sticky = false;

        /* Every pattern used on post HTML, compiled once. */
        private static Regex? space_re = null;      // runs of white space
        private static Regex? break_re = null;      // tags that end a line
        private static Regex? li_re = null;
        private static Regex? any_tag_re = null;
        private static Regex? blank_lines_re = null;
        private static Regex? inline_space_re = null;
        private static Regex? element_re = null;    // a tag or a comment, for markup_of
        private static Regex? entity_re = null;
        private static Regex? href_re = null;

        internal static void compile_patterns () {
            if (space_re != null) return;
            try {
                space_re = new Regex ("\\s+", RegexCompileFlags.OPTIMIZE);
                break_re = new Regex ("<(br|/p|/li|/h[1-6])\\s*/?>", RegexCompileFlags.CASELESS | RegexCompileFlags.OPTIMIZE);
                li_re = new Regex ("<li[^>]*>", RegexCompileFlags.CASELESS | RegexCompileFlags.OPTIMIZE);
                any_tag_re = new Regex ("<[^>]+>", RegexCompileFlags.OPTIMIZE);
                inline_space_re = new Regex ("[ \\t]+", RegexCompileFlags.OPTIMIZE);
                blank_lines_re = new Regex ("\\n\\s*\\n+", RegexCompileFlags.OPTIMIZE);
                element_re = new Regex ("<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|<!--.*?-->",
                                        RegexCompileFlags.DOTALL | RegexCompileFlags.OPTIMIZE);
                entity_re = new Regex ("&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);", RegexCompileFlags.OPTIMIZE);
                href_re = new Regex ("\\bhref\\s*=\\s*(\"([^\"]*)\"|'([^']*)')", RegexCompileFlags.CASELESS | RegexCompileFlags.OPTIMIZE);
            } catch (RegexError e) {
                error ("sync notes patterns: %s", e.message);   // fixed patterns, a bug if they don't compile
            }
        }

        /* Runs of white space as one space. */
        internal static string collapse_space (string s) {
            compile_patterns ();
            try { return space_re.replace (s, -1, 0, " "); } catch (RegexError e) { return s; }
        }

        /* Matches titles like "Week 48 2026" and "Sync update - week 48 (2026)". */
        public static bool is_sync_title (string t) {
            int w, y;
            return week_of (t, out w, out y);
        }

        /* The newest sync post in a forum discussions reply, pinned ones first. */
        public static SyncNotes? parse (string json) {
            SyncNotes? best = null;
            foreach (var s in forum_posts (json))
                if (best == null || (s.sticky && !best.sticky) ||
                    (s.sticky == best.sticky && s.created != null && best.created != null && s.created.compare (best.created) > 0))
                    best = s;
            if (best != null) best.links.add (new NotesLink (_("Read on the Solus forum"), best.url));
            return best;
        }

        /* Every sync post in a forum discussions reply. */
        public static GenericArray<SyncNotes> forum_posts (string json) {
            var found = new GenericArray<SyncNotes> ();
            var p = new Json.Parser ();
            try { p.load_from_data (json); } catch (Error e) { return found; }
            var root = p.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) return found;
            var o = root.get_object ();
            if (!o.has_member ("data")) return found;

            var posts = new HashTable<string, string> (str_hash, str_equal);
            if (o.has_member ("included")) {
                o.get_array_member ("included").foreach_element ((a, i, n) => {
                    var inc = n.get_object ();
                    if (inc.get_string_member_with_default ("type", "") != "posts") return;
                    var at = inc.get_object_member ("attributes");
                    posts.insert (inc.get_string_member_with_default ("id", ""),
                                  at != null ? at.get_string_member_with_default ("contentHtml", "") : "");
                });
            }

            o.get_array_member ("data").foreach_element ((a, i, n) => {
                var d = n.get_object ();
                var at = d.get_object_member ("attributes");
                if (at == null) return;
                var title = at.get_string_member_with_default ("title", "");
                if (!is_sync_title (title)) return;
                var s = new SyncNotes ();
                s.title = collapse_space (title.strip ());
                s.excerpt = excerpt_of (at.get_string_member_with_default ("firstPostExcerpt", ""));
                var slug = at.get_string_member_with_default ("slug", "");
                var id = d.get_string_member_with_default ("id", "");
                s.url = "%s/d/%s".printf (FORUM, slug.has_prefix (id) ? slug : (slug != "" ? id + "-" + slug : id));
                s.sticky = at.has_member ("isSticky") && !at.get_null_member ("isSticky") && at.get_boolean_member ("isSticky");
                var created = at.get_string_member_with_default ("createdAt", "");
                if (created != "") s.created = new DateTime.from_iso8601 (created, null);
                if (d.has_member ("relationships")) {
                    var rel = d.get_object_member ("relationships");
                    if (rel.has_member ("firstPost")) {
                        var fp = rel.get_object_member ("firstPost").get_object_member ("data");
                        var html = fp != null ? posts.lookup (fp.get_string_member_with_default ("id", "")) : null;
                        if (html != null && html != "") {
                            s.excerpt = excerpt_of (html);
                            s.full_text = text_of (html);
                            s.markup = markup_of (html);
                            s.excerpt_markup = markup_of (html, EXCERPT_CHARS);
                        }
                    }
                }
                found.add (s);
            });
            return found;
        }

        /* The newest post in the blog's sync notes feed (RSS 2.0, the whole post as HTML). */
        public static SyncNotes? parse_feed (string xml) {
            var r = new FeedReader ();
            try { r.parse_data (xml); } catch (Error e) {
                if (r.title == null || r.html == null) return null;   // a broken end after the first item is fine
            }
            string? title = r.title, link = r.link, date = r.date, html = r.html;
            if (title == null || link == null || html == null) return null;
            var s = new SyncNotes ();
            s.title = collapse_space (decode (title));
            s.url = link;
            s.created = date != null ? rfc822 (date) : null;
            s.excerpt = excerpt_of (html);
            s.full_text = text_of (html);
            s.markup = markup_of (html, 0, SITE);
            s.excerpt_markup = markup_of (html, EXCERPT_CHARS, SITE);
            return s;
        }

        /*
         * The notes from a blog feed reply and a forum reply, either may be
         * null: the blog post with links to it and to the forum thread of the
         * same week, or the forum post if there is no blog post.
         */
        public static SyncNotes? from_replies (string? feed, string? forum) {
            var blog = feed != null ? parse_feed (feed) : null;
            if (blog == null) return forum != null ? parse (forum) : null;
            blog.links.add (new NotesLink (_("Read on the Solus blog"), blog.url));
            string thread = FORUM;
            int week = 0, year = 0;
            if (forum != null && week_of (blog.title, out week, out year)) {
                foreach (var f in forum_posts (forum)) {
                    int w, y;
                    if (week_of (f.title, out w, out y) && w == week && y == year) { thread = f.url; break; }
                }
            }
            blog.links.add (new NotesLink (_("Discuss on the forum"), thread));
            return blog;
        }

        /* The week and year in "Week 50, 2026 Updates". */
        public static bool week_of (string title, out int week, out int year) {
            week = year = 0;
            MatchInfo m;
            try {
                if (!new Regex ("\\bweek\\s*(\\d{1,2})\\b.*\\b(20\\d\\d)\\b", RegexCompileFlags.CASELESS).match (title, 0, out m))
                    return false;
            } catch (RegexError e) { return false; }
            week = int.parse (m.fetch (1));
            year = int.parse (m.fetch (2));
            return true;
        }

        /* "Fri, 11 Dec 2026 00:00:00 +0000", RSS's date format. */
        public static DateTime? rfc822 (string s) {
            const string MONTHS = "JanFebMarAprMayJunJulAugSepOctNovDec";
            var t = s.contains (",") ? s.substring (s.index_of (",") + 1).strip () : s.strip ();
            var f = t.split (" ");
            if (f.length < 4) return null;
            int mon = MONTHS.index_of (f[1]) / 3 + 1;
            if (mon < 1 || f[1].length != 3) return null;
            var zone = f.length > 4 ? f[4] : "+0000";
            if (zone == "GMT" || zone == "UT" || zone == "Z") zone = "+0000";
            if (zone.length == 5) zone = zone.substring (0, 3) + ":" + zone.substring (3);
            return new DateTime.from_iso8601 ("%s-%02d-%02dT%s%s".printf (f[2], mon, int.parse (f[0]), f[3], zone), null);
        }

        /* The first paragraphs as plain text, about three lines. */
        public static string excerpt_of (string html) {
            var t = text_of (html);
            // At most 3 lines or about 320 characters.
            var lines = t.split ("\n");
            if (lines.length > 3) t = string.joinv ("\n", lines[0:3]) + " …";
            if (t.char_count () > 320) {
                var cut = t.substring (0, t.index_of_nth_char (320));
                var sp = cut.last_index_of (" ");
                t = (sp > 200 ? cut.substring (0, sp) : cut) + "…";
            }
            return t;
        }

        /* Post HTML as text, with paragraphs and list items on their own lines. */
        public static string text_of (string html) {
            compile_patterns ();
            var t = html;
            try {
                t = break_re.replace (t, -1, 0, "\n");
                t = li_re.replace (t, -1, 0, "• ");
                t = any_tag_re.replace (t, -1, 0, "");
                t = inline_space_re.replace (t, -1, 0, " ");
                t = blank_lines_re.replace (t, -1, 0, "\n");
            } catch (RegexError e) { }
            t = t.replace ("&amp;", "&").replace ("&lt;", "<").replace ("&gt;", ">").replace ("&quot;", "\"")
                 .replace ("&#39;", "'").replace ("&nbsp;", " ").strip ();
            return t;
        }

        const int EXCERPT_CHARS = 300;

        /*
         * Post HTML as Pango markup. Headings are bold, lists get bullets or
         * numbers, links stay links. Other tags are dropped and only their
         * text is kept. With a limit, stops after about that many characters.
         */
        /* base: the site the post is on, for links like "/d/123". */
        public static string markup_of (string html, int limit = 0, string base_url = FORUM) {
            compile_patterns ();
            var w = new MarkupWriter (limit, base_url);
            var src = html;
            MatchInfo m;
            int pos = 0;
            element_re.match (src, 0, out m);
            while (m.matches () && !w.done) {
                int start, end;
                m.fetch_pos (0, out start, out end);
                if (start > pos) w.text (decode (src.substring (pos, start - pos)));
                var name = m.fetch (2);
                if (name != null && name != "") {
                    var attrs = m.fetch (3) ?? "";
                    if (m.fetch (1) == "/") w.close (name.down ());
                    else {
                        w.open (name.down (), attrs);
                        if (attrs.strip ().has_suffix ("/")) w.close (name.down ());   // <svg ... />
                    }
                }
                pos = end;
                try { m.next (); } catch (RegexError e) { break; }
            }
            if (pos < src.length && !w.done) w.text (decode (src.substring (pos)));
            return w.finish ();
        }

        /* Decodes HTML entities, named and numeric. */
        public static string decode (string s) {
            if (!("&" in s)) return s;
            compile_patterns ();
            var sb = new StringBuilder ();
            MatchInfo m;
            int pos = 0;
            entity_re.match (s, 0, out m);
            while (m.matches ()) {
                int start, end;
                m.fetch_pos (0, out start, out end);
                sb.append (s.substring (pos, start - pos));
                var c = entity (m.fetch (1));
                if (c != 0) sb.append_unichar (c);
                else sb.append (m.fetch (0));
                pos = end;
                try { m.next (); } catch (RegexError e) { break; }
            }
            sb.append (s.substring (pos));
            return sb.str;
        }

        /* The character of an entity name without & and ;, or 0. */
        private static unichar entity (string e) {
            unichar c = 0;
            if (e.has_prefix ("#x") || e.has_prefix ("#X")) c = (unichar) uint64.parse ("0x" + e.substring (2));
            else if (e.has_prefix ("#")) c = (unichar) uint64.parse (e.substring (1));
            else switch (e) {
            case "amp":    c = '&'; break;
            case "lt":     c = '<'; break;
            case "gt":     c = '>'; break;
            case "quot":   c = '"'; break;
            case "apos":   c = '\''; break;
            case "nbsp":   c = ' '; break;
            case "ndash":  c = 0x2013; break;
            case "mdash":  c = 0x2014; break;
            case "hellip": c = 0x2026; break;
            case "lsquo":  c = 0x2018; break;
            case "rsquo":  c = 0x2019; break;
            case "sbquo":  c = 0x201A; break;
            case "ldquo":  c = 0x201C; break;
            case "rdquo":  c = 0x201D; break;
            case "bdquo":  c = 0x201E; break;
            case "laquo":  c = 0x00AB; break;
            case "raquo":  c = 0x00BB; break;
            case "bull":   c = 0x2022; break;
            case "middot": c = 0x00B7; break;
            case "times":  c = 0x00D7; break;
            case "rarr":   c = 0x2192; break;
            case "larr":   c = 0x2190; break;
            case "deg":    c = 0x00B0; break;
            case "copy":   c = 0x00A9; break;
            case "reg":    c = 0x00AE; break;
            case "trade":  c = 0x2122; break;
            case "euro":   c = 0x20AC; break;
            case "shy":    c = 0x00AD; break;
            case "zwj":    c = 0x200D; break;
            }
            return c.validate () ? c : 0;
        }

        /* The href of a tag's attributes, decoded, or "". */
        internal static string href_of (string attrs) {
            compile_patterns ();
            MatchInfo m;
            if (!href_re.match (attrs, 0, out m)) return "";
            var v = m.fetch (2);
            if (v == null || v == "") v = m.fetch (3) ?? "";
            return decode (v);
        }

        /* Syncs are weekly; a post this old no longer belongs to the pending updates. */
        public const int CURRENT_DAYS = 10;
        /* How long a fetched reply is reused before asking again. */
        public const int CACHE_HOURS = 3;

        /* Recent enough to belong to the pending updates. Syncs are weekly. */
        public bool is_current (DateTime now) {
            if (created == null) return sticky;
            return now.difference (created) < CURRENT_DAYS * TimeSpan.DAY;
        }

        /* Fetching, with GIO or curl, cached in ~/.cache/solus-sm */

        public static async SyncNotes? fetch (Cancellable? c = null) {
            // Tests and the mock app use saved replies, and nothing else.
            var fixed_forum = Environment.get_variable ("SOLUS_SM_SYNC_NOTES_FILE");
            var fixed_feed = Environment.get_variable ("SOLUS_SM_SYNC_FEED_FILE");
            if (fixed_forum != null || fixed_feed != null)
                return from_replies (read_file (fixed_feed), read_file (fixed_forum));
            var feed = yield get_cached (FEED, "sync-notes.xml", "application/rss+xml", c);
            var forum = yield get_cached (API, "sync-notes.json", "application/vnd.api+json", c);
            return from_replies (feed, forum);
        }

        private static string? read_file (string? path) {
            if (path == null) return null;
            try { string data; FileUtils.get_contents (path, out data); return data; } catch (Error e) { return null; }
        }

        /* url's body, from the cache if it's younger than CACHE_HOURS. null if it can't be had. */
        private static async string? get_cached (string url, string cache_name, string accept, Cancellable? c) {
            var cache = Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", cache_name);
            try {
                var info = File.new_for_path (cache).query_info (FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE);
                if (new DateTime.now_utc ().difference (info.get_modification_date_time ()) < CACHE_HOURS * TimeSpan.HOUR)
                    return read_file (cache);
            } catch (Error e) { }

            string? body = null;
            try {
                var bytes = yield File.new_for_uri (url).load_bytes_async (c, null);
                var sb = new StringBuilder.sized (bytes.length + 1);
                sb.append_len ((string) bytes.get_data (), bytes.length);
                body = sb.str;
            } catch (Error e) {
                try {
                    var p = new Subprocess (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE,
                                            "curl", "-sfL", "--max-time", "15", "-H", "Accept: " + accept, url);
                    string out_s;
                    yield p.communicate_utf8_async (null, c, out out_s, null);
                    if (p.get_successful ()) body = out_s;
                } catch (Error e2) {
                    debug ("sync notes %s: %s / %s", url, e.message, e2.message);
                }
            }
            if (body == null || body.strip () == "") return null;
            try {
                DirUtils.create_with_parents (Path.get_dirname (cache), 0755);
                FileUtils.set_contents (cache, body);
            } catch (Error e) { }
            return body;
        }
    }

    /* The first <item> of an RSS 2.0 feed. */
    internal class FeedReader : XmlReader {
        public string? title = null;
        public string? link = null;
        public string? date = null;
        public string? html = null;
        private int items = 0;

        protected override void start (string el, string[] names, string[] values) {
            if (el == "item") items++;
        }

        protected override void end (string el) {
            if (items != 1 || parent () != "item") return;
            switch (el) {
            case "title": title = text (); break;
            case "link": link = text (); break;
            case "pubDate": date = text (); break;
            case "description": html = text (); break;
            }
        }
    }

    /*
     * Writes Pango markup for markup_of (). Every line break closes the open
     * tags and the next text opens them again, so each line is valid on its own.
     */
    private class MarkupWriter {
        private class Open {
            public string tag;
            public string open;
            public string close;
            public bool written = false;
            public Open (string tag, string open, string close) { this.tag = tag; this.open = open; this.close = close; }
        }

        public bool done = false;
        private StringBuilder sb = new StringBuilder ();
        private GenericArray<Open> stack = new GenericArray<Open> ();
        private int[] lists = {};       // 0 for a bullet list, else the next number
        private int breaks = 0;         // pending line breaks
        private bool line_start = true;
        private bool tight = false;     // no blank line right after a heading
        private bool bullet = false;    // a bullet was just written, so a <p> inside it adds no break
        private int skip = 0;           // inside script, style or svg (icons)
        private bool space = false;     // a space ended the last text; written before more text
        private int pre = 0;
        private int limit;
        private int written = 0;

        private string base_url;
        public MarkupWriter (int limit, string base_url) { this.limit = limit; this.base_url = base_url; }

        private void brk (int n) {
            space = false;
            if (bullet) return;
            if (tight && n > 1) n = 1;
            if (n > breaks) breaks = n;
            line_start = true;
        }

        private void push (string tag, string open, string close) { stack.add (new Open (tag, open, close)); }

        /* Writes pending breaks and the tags that aren't written yet. */
        private void flush () {
            if (breaks > 0 && sb.len > 0) {
                for (int i = (int) stack.length - 1; i >= 0; i--)
                    if (stack[i].written) { sb.append (stack[i].close); stack[i].written = false; }
                sb.append (breaks > 1 ? "\n\n" : "\n");
            }
            breaks = 0;
            for (uint i = 0; i < stack.length; i++) {
                var o = stack[i];
                if (!o.written && o.open != "") { sb.append (o.open); o.written = true; }
            }
        }

        private void raw_text (string t) {
            // The space held back from the last text goes before any tag opened since.
            if (space && breaks == 0 && sb.len > 0 && !line_start) { sb.append_c (' '); written++; }
            space = false;
            flush ();
            if (limit > 0 && written + t.char_count () > limit) {
                int room = int.max (limit - written, 0);
                var cut = t.substring (0, t.index_of_nth_char (room));
                var sp = cut.last_index_of (" ");
                if (sp > room / 2) cut = cut.substring (0, sp);
                sb.append (Markup.escape_text (cut.chomp ()));
                sb.append (" …");
                done = true;
                return;
            }
            sb.append (Markup.escape_text (t));
            written += t.char_count ();
            tight = false;
            bullet = false;
        }

        public void text (string s) {
            if (skip > 0 || done) return;
            if (pre > 0) {
                var lines = s.split ("\n");
                for (int i = 0; i < lines.length; i++) {
                    if (i > 0) brk (1);
                    if (lines[i] != "") { raw_text (lines[i]); line_start = false; }
                }
                return;
            }
            string t = SyncNotes.collapse_space (s);
            if (line_start) t = t.chug ();
            if (t == "") return;
            // A trailing space is held back: at the end of a link (before its icon) it is dropped.
            bool trailing = t.has_suffix (" ");
            if (trailing) t = t.chomp ();
            if (t != "") { raw_text (t); line_start = false; }
            if (trailing && !line_start) space = true;
        }

        private bool in_list () { return lists.length > 0; }

        public void open (string tag, string attrs) {
            if (done) return;
            switch (tag) {
            case "script": case "style": case "svg": skip++; return;
            case "br": brk (1); return;
            case "hr": brk (2); return;
            case "p": case "div": brk (in_list () ? 1 : 2); return;
            case "h1": case "h2": case "h3": case "h4": case "h5": case "h6":
                tight = false;
                brk (2);
                push (tag, tag == "h1" ? "<big><b>" : "<b>", tag == "h1" ? "</b></big>" : "</b>");
                return;
            case "ul": case "ol":
                brk (in_list () ? 1 : 2);
                lists += tag == "ol" ? 1 : 0;
                return;
            case "li":
                bullet = false;
                brk (1);
                if (!in_list ()) lists += 0;
                flush ();
                var n = lists[lists.length - 1];
                var indent = string.nfill ((lists.length - 1) * 4, ' ');
                raw_text (n > 0 ? "%s%d. ".printf (indent, n) : indent + "• ");
                bullet = true;
                line_start = true;
                if (n > 0) lists[lists.length - 1] = n + 1;
                return;
            case "blockquote": brk (2); push (tag, "<i>", "</i>"); return;
            case "pre": brk (2); pre++; push (tag, "<tt>", "</tt>"); return;
            case "b": case "strong": push (tag, "<b>", "</b>"); return;
            case "i": case "em": push (tag, "<i>", "</i>"); return;
            case "code": case "kbd": push (tag, "<tt>", "</tt>"); return;
            case "s": case "del": case "strike": push (tag, "<s>", "</s>"); return;
            case "u": case "ins": push (tag, "<u>", "</u>"); return;
            case "a":
                var href = SyncNotes.href_of (attrs);
                if (href.has_prefix ("/")) href = base_url + href;
                if (href.has_prefix ("https://") || href.has_prefix ("http://"))
                    push (tag, "<a href=\"%s\">".printf (Markup.escape_text (href)), "</a>");
                else push (tag, "", "");
                return;
            }
        }

        public void close (string tag) {
            if (done) return;
            switch (tag) {
            case "script": case "style": case "svg": if (skip > 0) skip--; return;
            case "a": space = false; break;
            case "p": case "div": case "blockquote": brk (in_list () ? 1 : 2); break;
            case "h1": case "h2": case "h3": case "h4": case "h5": case "h6": brk (1); tight = true; break;
            case "ul": case "ol":
                if (lists.length > 0) lists = lists[0:lists.length - 1];
                brk (in_list () ? 1 : 2);
                return;
            case "li": brk (1); return;
            case "pre": if (pre > 0) pre--; brk (2); break;
            }
            // Close up to the matching tag, if it is open.
            int at = -1;
            for (int i = (int) stack.length - 1; i >= 0; i--) if (stack[i].tag == tag) { at = i; break; }
            if (at < 0) return;
            for (int i = (int) stack.length - 1; i >= at; i--) {
                if (stack[i].written) sb.append (stack[i].close);
                stack.remove_index (i);
            }
        }

        public string finish () {
            for (int i = (int) stack.length - 1; i >= 0; i--)
                if (stack[i].written) sb.append (stack[i].close);
            stack.remove_range (0, stack.length);
            return sb.str.strip ();
        }


    }
}
