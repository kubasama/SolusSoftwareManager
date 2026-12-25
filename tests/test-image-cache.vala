/* The cache of downloaded images: its limits, and downloads that fail or are asked for twice. */
using SolSM.App;
using SolSM.Test;

string made (string dir, string name, int size) {
    var path = Path.build_filename (dir, name);
    try { FileUtils.set_contents (path, string.nfill (size, 'x')); } catch (Error e) { check (false, e.message); }
    return path;
}

void aged (string path, int days) {
    var t = (uint64) (get_real_time () / 1000000 - days * 86400);
    try {
        File.new_for_path (path).set_attribute_uint64 (FileAttribute.TIME_MODIFIED, t, FileQueryInfoFlags.NONE);
    } catch (Error e) { check (false, e.message); }
}

int count (string dir) {
    int n = 0;
    try { var d = Dir.open (dir); while (d.read_name () != null) n++; } catch (Error e) { }
    return n;
}

async void run_all (string tmp) {
    var folder = new Images.Folder ("icons", 1000, 400);
    var web = Path.build_filename (tmp, "web");
    DirUtils.create_with_parents (web, 0755);

    var one = "file://" + made (web, "one", 100);
    var path = yield Images.fetch (one, folder);
    check (FileUtils.test (path, FileTest.EXISTS) && path.has_prefix (folder.path ()), "downloaded");
    FileUtils.remove (Path.build_filename (web, "one"));
    yield Images.fetch (one, folder);
    check (FileUtils.test (path, FileTest.EXISTS), "kept: no second download");

    var big = yield Images.fetch ("file://" + made (web, "big", 401), folder);
    check (!FileUtils.test (big, FileTest.EXISTS) && count (folder.path ()) == 1, "too large: refused, nothing left behind");
    var late = "file://" + Path.build_filename (web, "late");
    var missing = yield Images.fetch (late, folder);
    made (web, "late", 10);
    yield Images.fetch (late, folder);
    check (!FileUtils.test (missing, FileTest.EXISTS), "a failed address isn't tried again right away");

    // The same image asked for by several rows at once.
    var two = "file://" + made (web, "two", 100);
    int got = 0;
    for (int i = 0; i < 5; i++) Images.fetch.begin (two, folder, (o, r) => {
        if (FileUtils.test (Images.fetch.end (r), FileTest.EXISTS)) got++;
        if (got == 5) run_all.callback ();
    });
    yield;
    check (got == 5, "asked for five times at once: everyone gets it");

    // Over the limit: the oldest go, leftovers too, the used stay.
    for (int i = 0; i < 12; i++) aged (made (folder.path (), "old%02d".printf (i), 100), 30 - i);
    aged (made (folder.path (), "x.part", 10), 1);
    made (folder.path (), "running.part", 10);
    yield Images.fetch (one, folder);
    yield Images.clean_up (folder);
    check (count (folder.path ()) == 7 + 1, "700 of 1400 bytes kept and the running download: %d".printf (count (folder.path ())));
    check (FileUtils.test (path, FileTest.EXISTS) && !FileUtils.test (Path.build_filename (folder.path (), "old00"), FileTest.EXISTS),
           "the least recently used are deleted");
    yield Images.clean_up (folder);
    check (count (folder.path ()) == 8, "under the limit nothing is deleted");

    aged (path, 40);
    yield Images.fetch (one, folder);
    Posix.Stat st;
    Posix.stat (path, out st);
    check (get_real_time () / 1000000 - (int64) st.st_mtime < 3600, "using an image counts as use");
}

int main () {
    string tmp = "";
    try { tmp = DirUtils.make_tmp ("sol-sm-images-XXXXXX"); } catch (Error e) { return 1; }
    Environment.set_variable ("XDG_CACHE_HOME", tmp, true);
    var loop = new MainLoop ();
    run_all.begin (tmp, (o, r) => { run_all.end (r); loop.quit (); });
    loop.run ();
    return finish ("image cache");
}
