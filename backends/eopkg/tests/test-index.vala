/*
 * The loader's caches and the backend's load coalescing, against a copy of
 * the fixture so the test can change files.
 */
using SolusSM;
using SolusSM.Test;

/* A reader that records element paths, for XmlReader itself. */
class PathRecorder : XmlReader {
    public GenericArray<string> seen = new GenericArray<string> ();
    protected override void start (string el, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] names, [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] values) throws MarkupError {}
    protected override void end (string el) throws MarkupError {
        seen.add ("%s<%s %s%s".printf (el, parent (), inside ("b") ? "in-b" : "-", text () != "" ? " " + text () : ""));
    }
}

/*
 * Copies the fixture without var/cache: the cached packages are sparse files
 * of up to 2.4 GB, which a copy would write out in full.
 */
void copy_tree (string from, string to, string rel = "") throws Error {
    DirUtils.create_with_parents (to, 0755);
    var d = Dir.open (from);
    string? n;
    while ((n = d.read_name ()) != null) {
        var r = rel == "" ? n : rel + "/" + n;
        if (r == "var/cache") continue;
        var a = Path.build_filename (from, n);
        var b = Path.build_filename (to, n);
        if (FileUtils.test (a, FileTest.IS_DIR)) copy_tree (a, b, r);
        else File.new_for_path (a).copy (File.new_for_path (b), FileCopyFlags.OVERWRITE);
    }
}

void remove_tree (string path) {
    try {
        var d = Dir.open (path);
        string? n;
        while ((n = d.read_name ()) != null) {
            var p = Path.build_filename (path, n);
            if (FileUtils.test (p, FileTest.IS_DIR) && !FileUtils.test (p, FileTest.IS_SYMLINK)) remove_tree (p);
            else FileUtils.unlink (p);
        }
    } catch (Error e) {}
    DirUtils.remove (path);
}

string? tmp_root = null;

async void run (string fixture) throws Error {
    var root = DirUtils.make_tmp ("solus-sm-index-XXXXXX");
    tmp_root = root;
    copy_tree (fixture, root);
    var be = new Eopkg.EopkgBackend (root);

    // Three loads at once: one runs, the others wait for a fresh one. All finish.
    int finished = 0;
    for (int i = 0; i < 3; i++) be.load.begin (null, (o, r) => {
        try { be.load.end (r); } catch (Error e) { check (false, "load: " + e.message); }
        finished++;
    });
    yield be.load ();
    while (finished < 3) {
        Idle.add (run.callback);
        yield;
    }
    check (finished == 3, "concurrent loads all finish");
    var before = yield be.list_installed ();
    check (before.length > 0, "installed packages read");

    // Unchanged files come from the cache: same results.
    yield be.load ();
    var again = yield be.list_installed ();
    check (again.length == before.length, "reload from cache gives the same list");

    // A changed index is read again: rename an available package in it.
    var index = Path.build_filename (root, "var/lib/eopkg/index/Solus/eopkg-index.xml");
    string xml;
    FileUtils.get_contents (index, out xml);
    string? victim = null;
    foreach (var p in yield be.search ("")) {
        if (p.state == PackageState.AVAILABLE && p.origin == "Solus" && ("<Name>%s</Name>".printf (p.name) in xml)) {
            victim = p.name;
            break;
        }
    }
    check (victim != null, "an available package to rename");
    if (victim != null) {
        var cut = xml.replace ("<Name>%s</Name>".printf (victim), "<Name>renamed-by-test</Name>");
        Thread.usleep (1100000);   // a new mtime even on filesystems with second resolution
        FileUtils.set_contents (index, cut);
        yield be.load ();
        bool still = false, renamed = false;
        foreach (var p in yield be.search ("")) {
            still |= p.name == victim && p.state == PackageState.AVAILABLE;
            renamed |= p.name == "renamed-by-test";
        }
        check (renamed && !still, "a changed index is parsed again (" + victim + ")");
    }

    // Third Party recipe URLs name the checkout's commit.
    var tp = Path.build_filename (root, "3rd-party");
    if (FileUtils.test (tp, FileTest.IS_DIR)) {
        var sha = "0123456789abcdef0123456789abcdef01234567";
        DirUtils.create_with_parents (Path.build_filename (tp, ".git"), 0755);
        FileUtils.set_contents (Path.build_filename (tp, ".git", "HEAD"), "ref: refs/heads/master\n");
        FileUtils.set_contents (Path.build_filename (tp, ".git", "packed-refs"),
                                "# pack-refs with: peeled\n%s refs/heads/master\n".printf (sha));
        check (ThirdParty.ThirdPartyIndex.read_head (tp) == sha, "commit from packed-refs");
        var recipes = new ThirdParty.Recipes (tp);
        recipes.load ();
        var names = recipes.all_names ();
        if (names.length > 0) {
            var url = recipes.recipe_url (names[0]);
            check (url != null && ("/3rd-party/" + sha + "/") in url, "recipe URL pinned: " + (url ?? "null"));
        }
        FileUtils.set_contents (Path.build_filename (tp, ".git", "HEAD"), "not a commit\n");
        check (ThirdParty.ThirdPartyIndex.read_head (tp) == null, "no commit, no pin");
    }

    // XmlReader: path, ancestors and text of the element itself.
    var rec = new PathRecorder ();
    rec.parse_data ("<!DOCTYPE x SYSTEM \"x.dtd\"><a><b><c>one</c></b><c>two</c></a>");
    check (string.joinv ("|", strv (rec.seen)) == "c<b in-b one|b<a in-b|c<a - two|a< -",
           "xml paths: " + string.joinv ("|", strv (rec.seen)));
}

int main (string[] args) {
    var loop = new MainLoop ();
    run.begin (args[1], (o, r) => {
        try { run.end (r); } catch (Error e) { check (false, e.message); }
        loop.quit ();
    });
    loop.run ();
    if (tmp_root != null) remove_tree (tmp_root);
    return finish ("eopkg-index");
}
