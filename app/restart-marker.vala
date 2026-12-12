/*
 * Remembers that a restart is needed. After such updates the boot id is
 * written to ~/.cache/solus-sm/restart-needed. A different boot id later
 * means the computer was restarted. Shared by the app and the notifier.
 */
namespace SolusSM.App.RestartMarker {

    private string path () {
        return Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", "restart-needed");
    }

    /* Set by tests. */
    private string boot_id () {
        var f = Environment.get_variable ("SOLUS_SM_BOOT_ID_FILE") ?? "/proc/sys/kernel/random/boot_id";
        try {
            string s;
            FileUtils.get_contents (f, out s);
            return s.strip ();
        } catch (Error e) { return ""; }
    }

    public void set () {
        var id = boot_id ();
        if (id == "") return;
        try {
            DirUtils.create_with_parents (Path.get_dirname (path ()), 0700);
            FileUtils.set_contents (path (), id + "\n");
        } catch (Error e) { warning ("restart marker: %s", e.message); }
    }

    /* True until the computer is restarted. */
    public bool pending () {
        string s;
        try { FileUtils.get_contents (path (), out s); } catch (Error e) { return false; }
        var id = boot_id ();
        if (id != "" && s.strip () == id) return true;
        FileUtils.remove (path ());   // restarted
        return false;
    }
}
