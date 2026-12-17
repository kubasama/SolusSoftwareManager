/*
 * Updating the recipe checkout: a shallow clone, then new commits upstream
 * (which a fast-forward pull of a shallow clone refuses), then a local change
 * in the cache, which an update discards.
 */
using SolusSM;
using SolusSM.Test;
using SolusSM.ThirdParty;

class NullSink : Object, ProgressSink {
    public void set_phase (Phase p) {}
    public void set_progress (double f) {}
    public void set_current_item (string? s) {}
    public void log_line (string l) {}
}

const string PSPEC = """<PISI><Source><Name>%s</Name><Summary>%s</Summary></Source>
<Package><Name>%s</Name></Package>
<History><Update release="%d"><Date>2026-12-01</Date><Version>%s</Version></Update></History></PISI>""";

void sh (string dir, string[] argv) {
    string[] full = { "git", "-C", dir, "-c", "user.email=t@t", "-c", "user.name=t" };
    foreach (var a in argv) full += a;
    int status;
    try {
        Process.spawn_sync (null, full, null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                            null, null, null, out status);
        check (status == 0, string.joinv (" ", full));
    } catch (Error e) { check (false, e.message); }
}

void publish (string upstream, string version, int release) {
    var d = Path.build_filename (upstream, "network", "web", "browser", "google-chrome-stable");
    DirUtils.create_with_parents (d, 0755);
    try {
        FileUtils.set_contents (Path.build_filename (d, "pspec.xml"),
            PSPEC.printf ("google-chrome-stable", "Chrome", "google-chrome-stable", release, version));
    } catch (Error e) { check (false, e.message); }
    sh (upstream, { "add", "-A" });
    sh (upstream, { "commit", "-q", "-m", version });
}

async void run (string tmp) {
    var upstream = Path.build_filename (tmp, "upstream");
    DirUtils.create_with_parents (upstream, 0755);
    sh (upstream, { "init", "-q", "-b", "master" });
    publish (upstream, "1.0", 1);
    publish (upstream, "2.0", 2);

    var recipes = new Recipes (Path.build_filename (tmp, "cache", "3rd-party"), "file://" + upstream);
    var sink = new NullSink ();
    try {
        yield recipes.refresh (sink);
        recipes.load ();
        var r = recipes.lookup ("google-chrome-stable");
        check (r != null && r.version == "2.0", "first clone: %s".printf (r != null ? r.version : "none"));

        publish (upstream, "3.0", 3);
        publish (upstream, "4.0", 4);
        yield recipes.refresh (sink);
        recipes.load ();
        r = recipes.lookup ("google-chrome-stable");
        check (r != null && r.version == "4.0" && r.release == 4, "update past the shallow history: %s".printf (r != null ? r.version : "none"));

        var url = recipes.recipe_url ("google-chrome-stable") ?? "";
        check (url.has_suffix ("/network/web/browser/google-chrome-stable/pspec.xml") && !("/master/" in url),
               "recipe URL names the commit: " + url);

        // A changed file in the cache doesn't stop the next update.
        FileUtils.set_contents (Path.build_filename (recipes.dir, "network", "web", "browser", "google-chrome-stable", "pspec.xml"), "junk");
        publish (upstream, "5.0", 5);
        yield recipes.refresh (sink);
        recipes.load ();
        r = recipes.lookup ("google-chrome-stable");
        check (r != null && r.version == "5.0", "local changes are discarded: %s".printf (r != null ? r.version : "none"));
    } catch (Error e) {
        check (false, "refresh: " + e.message);
    }
}

int main () {
    string tmp;
    try { tmp = DirUtils.make_tmp ("solus-sm-recipes-XXXXXX"); } catch (Error e) { print ("%s\n", e.message); return 1; }
    var loop = new MainLoop ();
    run.begin (tmp, () => loop.quit ());
    loop.run ();
    try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp)); } catch (Error e) { }
    return finish ("recipes");
}
