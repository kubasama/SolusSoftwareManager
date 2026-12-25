/*
 * Up to 0.2.0 the app was called solus-sm. At the first start of the app or
 * the notifier, before anything reads them, its settings and cache move to the
 * sol-sm folders, and file types that open with the old app id open with the
 * new one.
 */
namespace SolSM.App.OldName {

    public void move () {
        move_folder (Environment.get_user_config_dir ());
        move_folder (Environment.get_user_cache_dir ());
        move_file_types ();
    }

    const string OLD_DESKTOP_FILE = "org.solus_sm.SoftwareManager.desktop";
    const string DESKTOP_FILE = "io.github.kubasama.SolSoftwareManager.desktop";

    /* The user's default apps, where the desktop and Preferences save them. */
    private void move_file_types () {
        var path = Path.build_filename (Environment.get_user_config_dir (), "mimeapps.list");
        try {
            string text;
            if (!FileUtils.test (path, FileTest.EXISTS)) return;
            FileUtils.get_contents (path, out text);
            if (OLD_DESKTOP_FILE in text) FileUtils.set_contents (path, text.replace (OLD_DESKTOP_FILE, DESKTOP_FILE));
        } catch (Error e) { warning ("moving file types: %s", e.message); }
    }

    private void move_folder (string parent) {
        var old = Path.build_filename (parent, "solus-sm");
        var dir = Path.build_filename (parent, "sol-sm");
        if (!FileUtils.test (old, FileTest.IS_DIR)) return;
        if (!FileUtils.test (dir, FileTest.EXISTS)) {
            if (FileUtils.rename (old, dir) != 0) warning ("moving %s: %s", old, strerror (errno));
            return;
        }
        // The new folder is already there: move what it lacks, never replace anything.
        try {
            var d = Dir.open (old);
            string? name;
            while ((name = d.read_name ()) != null) {
                var target = Path.build_filename (dir, name);
                if (!FileUtils.test (target, FileTest.EXISTS)) FileUtils.rename (Path.build_filename (old, name), target);
            }
        } catch (Error e) { warning ("moving %s: %s", old, e.message); }
        DirUtils.remove (old);   // only if empty
    }
}
