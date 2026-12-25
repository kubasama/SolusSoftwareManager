/* eopkg history, the rollback check and the takeback request. */
using SolSM;
using SolSM.Test;

async void run (string root, string helper, string fake) {
    var be = new Eopkg.EopkgBackend (root);
    try {
        var h = yield be.list_history ();
        check (h.length == 5, "5 operations: %u".printf (h.length));
        check (h[0].id == 1002 && h[0].kind == "upgrade", "newest first, numerically (1002 after 999)");
        check (h[0].when != null && h[0].when.get_day_of_month () == 28, "date parsed");
        check (h[0].changes.length == 1 && h[0].changes[0].name == "firefox"
               && h[0].changes[0].before == "159.0-433" && h[0].changes[0].after == "160.0.1-436", "upgrade change");
        var inst = h[2];
        check (inst.kind == "install" && inst.changes[0].before == "" && inst.changes[0].after == "2.2.5-8", "install has no before");
        check (h[1].changes.length == 0 && !h[1].can_roll_back, "repo-only operation can't be rolled back");
        check (!h[4].can_roll_back, "first operation can't be rolled back");
        check (h[0].can_roll_back && h[3].can_roll_back, "later ones can");

        var c5 = yield be.check_rollback (h[0]);
        check (c5.needed == 1 && c5.cached == 1, "undoing 005 needs firefox 159.0-433, which is cached");
        var c2 = yield be.check_rollback (h[3]);
        // firefox -> 158.0-430 (not cached), mesalib -> 25.2.0-200 (not cached), figlet removed
        check (c2.undone.length == 3 && c2.needed == 2 && c2.cached == 0,
               "undoing from 002: %u changes, %d needed, %d cached".printf (c2.undone.length, c2.needed, c2.cached));
        foreach (var ch in c2.undone) if (ch.name == "firefox") check (ch.before == "158.0-430", "oldest before wins");

        // The helper gets takeback to the operation before.
        Environment.set_variable ("SOL_SM_HELPER", helper, true);
        Environment.set_variable ("SOL_SM_HELPER_DIRECT", "1", true);
        Environment.set_variable ("SOL_SM_HELPER_TEST", "1", true);
        Environment.set_variable ("PYTHONPATH", fake, true);
        var log = Path.build_filename (Environment.get_tmp_dir (), "sol-sm-history-test.log");
        FileUtils.remove (log);
        Environment.set_variable ("FAKE_PISI_LOG", log, true);
        yield be.roll_back (h[0], new LogOnly ());
        string calls;
        FileUtils.get_contents (log, out calls);
        check ("[\"takeback\", [1001]]" in calls, "takeback 1001: " + calls.strip ());

        // Repository management through the helper.
        var state = DirUtils.make_tmp ("sol-sm-repos-XXXXXX");
        Environment.set_variable ("FAKE_PISI_STATE", state, true);
        FileUtils.remove (log);
        yield be.add_source ("Local", "file:///home/me/repo/eopkg-index.xml.xz", new LogOnly ());
        yield be.set_source_enabled ("Local", false, new LogOnly ());
        yield be.set_source_priority ("Local", 0, new LogOnly ());
        FileUtils.get_contents (log, out calls);
        check ("add_repo" in calls && "set_repo_activity" in calls && !("remove_repo" in calls), "repo calls: " + calls.strip ());
        string list;
        FileUtils.get_contents (Path.build_filename (state, "info", "repos"), out list);
        check (list.index_of (">Local<") > 0 && list.index_of (">Local<") < list.index_of (">Solus<"), "moved to the front: " + list.strip ());
        Process.spawn_command_line_sync ("rm -rf " + Shell.quote (state));
    } catch (Error e) {
        check (false, "threw: " + e.message);
    }
}

class LogOnly : Object, ProgressSink {
    public void set_phase (Phase p) {}
    public void set_progress (double f) {}
    public void set_current_item (string? s) {}
    public void log_line (string l) {}
}

int main (string[] args) {
    var loop = new MainLoop ();
    run.begin (args[1], args[2], args[3], () => loop.quit ());
    loop.run ();
    return finish ("eopkg-history");
}
