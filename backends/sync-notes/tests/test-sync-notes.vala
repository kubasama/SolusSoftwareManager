/* Picking the weekly sync post out of a Flarum discussions reply, and turning it into markup. */
using SolusSM;
using SolusSM.Test;

const string REPLY = """{
  "data": [
    {"type":"discussions","id":"13170","attributes":{"title":"Help: wifi after update","slug":"13170-help-wifi-after-update",
      "createdAt":"2026-11-28T10:00:00+00:00","isSticky":false},
      "relationships":{"firstPost":{"data":{"type":"posts","id":"900"}}}},
    {"type":"discussions","id":"13168","attributes":{"title":"Week  48, 2026","slug":"13168-week-48-2026",
      "createdAt":"2026-11-27T21:30:00+00:00","isSticky":true},
      "relationships":{"firstPost":{"data":{"type":"posts","id":"901"}}}},
    {"type":"discussions","id":"13101","attributes":{"title":"Week 47 2026","slug":"13101-week-47-2026",
      "createdAt":"2026-11-20T21:30:00+00:00","isSticky":false},
      "relationships":{"firstPost":{"data":{"type":"posts","id":"902"}}}}
  ],
  "included": [
    {"type":"posts","id":"901","attributes":{"contentHtml":"<p>The weekly sync is out &amp; it is big.</p><h2>Highlights</h2><ul><li>Mesa 25.3</li><li>Linux 6.20</li></ul>"}},
    {"type":"posts","id":"902","attributes":{"contentHtml":"<p>Last week.</p>"}}
  ]
}""";

/* Pango markup is XML, so a GLib markup parser checks it's well-formed. */
bool well_formed (string markup) {
    MarkupParser p = {};
    var ctx = new MarkupParseContext (p, 0, null, null);
    try { return ctx.parse ("<markup>" + markup + "</markup>", -1) && ctx.end_parse (); }
    catch (MarkupError e) { print ("    %s\n", e.message); return false; }
}

int main (string[] args) {
    check (SyncNotes.is_sync_title ("Week 48 2026"), "plain title");
    check (SyncNotes.is_sync_title ("Sync update: week 3, 2027"), "other wording");
    check (!SyncNotes.is_sync_title ("Help: wifi after update"), "not a sync post");
    check (!SyncNotes.is_sync_title ("Weekend plans 2026"), "no week number");

    var n = SyncNotes.parse (REPLY);
    check (n != null, "found one");
    check (n.title == "Week 48, 2026" && n.sticky, "the pinned one wins, title tidied: " + n.title);
    check (n.url == "https://discuss.getsol.us/d/13168-week-48-2026", "forum link: " + n.url);
    check (n.excerpt.has_prefix ("The weekly sync is out & it is big.") && "• Mesa 25.3" in n.excerpt,
           "excerpt as text: " + n.excerpt);
    check ("Linux 6.20" in n.full_text && "Highlights" in n.full_text, "full text for Show more");
    check (n.is_current (new DateTime.from_iso8601 ("2026-11-28T12:00:00Z", null)), "current the day after");
    check (!n.is_current (new DateTime.from_iso8601 ("2026-12-12T12:00:00Z", null)), "stale two weeks later");

    check (SyncNotes.parse ("{\"data\":[]}") == null, "nothing found");

    // Without included posts, Flarum's own firstPostExcerpt is used.
    var bare = SyncNotes.parse ("""{"data":[{"type":"discussions","id":"13168","attributes":{"title":"Week  48, 2026",
        "slug":"13168-week-48-2026","createdAt":"2026-11-27T23:56:37+00:00","isSticky":true,
        "firstPostExcerpt":"Hi everyone. We have a cornucopia of updates for you this week!"}}]}""");
    check (bare != null && bare.excerpt.has_prefix ("Hi everyone."), "excerpt from firstPostExcerpt");
    check (SyncNotes.parse ("not json") == null, "garbage");
    var long_html = "<p>" + string.nfill (500, 'a').replace ("aaaaa", "aaaa ") + "</p>";
    check (SyncNotes.excerpt_of (long_html).has_suffix ("…"), "long posts are cut");

    // Markup from small pieces.
    var m = SyncNotes.markup_of ("<p>A &amp; B <strong>bold</strong></p><h2>Head</h2><p>x</p><ul><li><p>one</p></li><li>two</li></ul>");
    check (m == "A &amp; B <b>bold</b>\n\n<b>Head</b>\nx\n\n• one\n• two", "markup: " + m);
    m = SyncNotes.markup_of ("<p><a href=\"/d/1-x\">a <em>b</em></a> <a href=\"javascript:x\">c</a></p><ol><li>x</li><li>y</li></ol>");
    check (m == "<a href=\"https://discuss.getsol.us/d/1-x\">a <i>b</i></a> c\n\n1. x\n2. y", "links and numbers: " + m);
    m = SyncNotes.markup_of ("<p><b>open <i>never closed</p><p>next</b> &lt;tag&gt; &#8217; &#x2014;</p>");
    check (well_formed (m) && "&lt;tag&gt; \u2019 \u2014" in m, "broken html still gives valid markup: " + m);
    // The Solus blog: typographic entities, and links ending in an inline SVG icon.
    m = SyncNotes.markup_of ("<p>It&rsquo;s &ldquo;sync&rdquo; day</p>", 0, "https://getsol.us");
    check (m == "It\u2019s \u201Csync\u201D day", "quotes decoded: " + m);
    m = SyncNotes.markup_of ("<p>now at <a href=\"https://k.org/7.3.8\">7.3.8 <svg class=\"x\"><path d=\"M1\"/></svg></a>, and <b>LTS</b> at <a href=\"/x\">6.18 <svg/></a>.</p>",
                             0, "https://getsol.us");
    check (m == "now at <a href=\"https://k.org/7.3.8\">7.3.8</a>, and <b>LTS</b> at <a href=\"https://getsol.us/x\">6.18</a>.",
           "no space or icon at the end of a link: " + m);
    m = SyncNotes.markup_of ("<p>a <a href=\"https://x.org\">link</a> <a href=\"https://y.org\">two</a> end</p>");
    check (m == "a <a href=\"https://x.org\">link</a> <a href=\"https://y.org\">two</a> end", "spaces between links kept: " + m);

    // A real post: Week 49, 2026 Updates.
    string html;
    try { FileUtils.get_contents (args[1], out html); } catch (Error e) { html = ""; }
    check (html != "", "real post read");
    var full = SyncNotes.markup_of (html);
    var ex = SyncNotes.markup_of (html, 300);
    check (well_formed (full), "real post: valid markup");
    check (well_formed (ex), "real post: valid excerpt");
    check (full.has_prefix ("<a href=\"https://getsol.us/2026/12/week-49-2026-updates/\">Original article</a>"), "starts with the article link");
    check ("<b>Security updates</b>" in full, "headings bold");
    check ("• bluez was updated to 5.88-67 (<a href=\"https://github.com/getsolus/packages/commit/" in full, "list item with link");
    check ("We\u2019re" in full, "UTF-8 kept");
    check (ex.has_suffix (" …") && ex.char_count () < 400, "excerpt cut: " + ex);
    check (SyncNotes.text_of (html).has_prefix ("Original article\nHeya folks!"), "plain text");

    // The blog's feed: the newest item, the whole post, and the forum thread of the same week.
    check (n.links.length == 1 && n.links[0].url == n.url, "forum post links to itself");
    var feed = """<?xml version="1.0" encoding="utf-8"?><rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"><channel>
      <title>Sync Updates on Solus</title><link>https://getsol.us/syncnotes/</link>
      <item><title>Week 48, 2026 Updates</title><link>https://getsol.us/2026/11/week-48-2026-updates/</link>
        <pubDate>Fri, 27 Nov 2026 00:00:00 +0000</pubDate><guid>https://getsol.us/2026/11/week-48-2026-updates/</guid>
        <description>%s</description></item>
      <item><title>Week 47, 2026 Updates</title><link>https://getsol.us/2026/11/week-47-2026-updates/</link>
        <pubDate>Fri, 20 Nov 2026 00:00:00 +0000</pubDate><description>&lt;p&gt;older&lt;/p&gt;</description></item>
    </channel></rss>""".printf (Markup.escape_text (html));
    var b = SyncNotes.from_replies (feed, REPLY);
    check (b != null && b.title == "Week 48, 2026 Updates", "blog post read: " + (b != null ? b.title : "null"));
    check (b.links.length == 2 && b.links[0].url == "https://getsol.us/2026/11/week-48-2026-updates/"
           && b.links[1].url == "https://discuss.getsol.us/d/13168-week-48-2026", "links to the post and the forum thread of week 48");
    check (b.created != null && b.created.get_day_of_month () == 27 && b.is_current (new DateTime.from_iso8601 ("2026-11-28T12:00:00Z", null)),
           "pubDate read");
    check (well_formed (b.markup) && "<b>Security updates</b>" in b.markup, "post as markup");
    var no_thread = SyncNotes.from_replies (feed.replace ("Week 48", "Week 50"), REPLY);
    check (no_thread.links[1].url == SyncNotes.FORUM, "no thread for that week: the forum itself");
    check (SyncNotes.from_replies (null, REPLY).url == n.url, "without the blog, the forum post");
    check (SyncNotes.from_replies ("<rss>broken", REPLY).url == n.url, "a broken feed: the forum post");
    var d = SyncNotes.rfc822 ("Fri, 11 Dec 2026 21:30:05 +0100");
    check (d != null && d.to_utc ().get_hour () == 20 && d.get_minute () == 30, "RFC 822 dates");
    int w, y;
    check (SyncNotes.week_of ("Week 50, 2026 Updates", out w, out y) && w == 50 && y == 2026, "week and year");
    return finish ("sync-notes");
}
