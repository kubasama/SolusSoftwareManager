/* The install/remove/update flow, with a fake window. */
using SolusSM;
using SolusSM.App;
using SolusSM.Test;
using SolusSM.Mock;

class FakeView : Object, OperationView {
    public bool answer = true;              // what the confirmation dialogs answer
    public bool go_to_updates = false;
    public GenericArray<Package> extra = new GenericArray<Package> ();
    public int pending = 0;
    public GenericArray<string> events = new GenericArray<string> ();

    public async bool confirm_plans (Plan[] plans, Operation op, out GenericArray<Package> also_remove) {
        events.add ("confirm " + op.verb ());
        also_remove = extra;
        return answer;
    }
    public async bool offer_updates_first (Backend backend, int n) {
        events.add ("updates first %d".printf (n));
        return go_to_updates;
    }
    public async bool confirm_task (MaintenanceTask task, TaskEstimate? est) { events.add ("confirm task"); return answer; }
    public async bool confirm_rollback (HistoryEntry entry, RollbackCheck check) { events.add ("confirm rollback"); return answer; }
    public ProgressSink begin_work (string title, string icon) { events.add ("begin " + title); return new LogLines (); }
    public void add_steps (string title, PlanStep[] steps) {}
    public GenericArray<string> log = new GenericArray<string> ();
    public void track (Transaction t, int index) { t.log.connect ((l) => log.add (l)); }
    public void finish_work (string title, string? note) { events.add ("done " + title); }
    public void fail_work (ErrorInfo info) { events.add ("failed " + info.title); }
    public string[] work_log () { return strv (log); }
    public void show_error (string message) { events.add ("error"); }
    public void show_toast (string message) { events.add ("toast " + message); }
    public void show_updates () { events.add ("show updates"); }
    public void restart_needed () { events.add ("restart"); }
    public int pending_updates (string backend_id) { return pending; }
    public async void wait_for_refresh () {}
    public async void reload () { events.add ("reload"); }

    public bool saw (string e) {
        foreach (var x in events) if (x == e) return true;
        return false;
    }
}

class LogLines : Object, ProgressSink {
    public void set_phase (Phase p) {}
    public void set_progress (double f) {}
    public void set_current_item (string? s) {}
    public void log_line (string l) {}
}

async void run_all () {
    var be = solus_backend ();
    var firefox = pkg ("mock-solus", SourceKind.SYSTEM, "firefox", "firefox", PackageState.AVAILABLE);
    var old = pkg ("mock-solus", SourceKind.SYSTEM, "0ad", "0ad");
    var data = pkg ("mock-solus", SourceKind.SYSTEM, "0ad-data", "0ad-data");
    be.pkgs.add (firefox);
    be.pkgs.add (old);
    be.pkgs.add (data);
    be.leaves_unneeded.insert ("0ad", data);
    var reg = new BackendRegistry ();
    reg.register (be);
    var view = new FakeView ();
    var ops = new Operations (reg, view);
    PackageAction[] install = { new PackageAction (ActionKind.INSTALL, firefox.pkg_ref) };

    // Confirmed: planned, run, reloaded, done. Working until the progress screen closes.
    yield ops.apply (install, Operation.INSTALL);
    check (view.saw ("confirm Install") && view.saw ("begin Install") && view.saw ("reload") && view.saw ("done Installed"),
           "install runs: " + string.joinv (", ", strv (view.events)));
    check (ops.working, "working until the progress screen is closed");
    yield ops.apply (install, Operation.INSTALL);
    check (be.calls.length == 2, "nothing starts while working: " + string.joinv (", ", strv (be.calls)));
    ops.end_work ();
    check (!ops.working, "closed");

    // Canceled: nothing runs.
    view.events.remove_range (0, view.events.length);
    be.calls.remove_range (0, be.calls.length);
    view.answer = false;
    yield ops.apply (install, Operation.INSTALL);
    check (view.saw ("confirm Install") && !view.saw ("reload") && be.calls.length == 1 && be.calls[0] == "plan firefox",
           "canceled: " + string.joinv (", ", strv (be.calls)));
    view.answer = true;

    // Pending updates: installs wait, and may go to the Updates page.
    view.events.remove_range (0, view.events.length);
    be.calls.remove_range (0, be.calls.length);
    view.pending = 3;
    view.go_to_updates = true;
    yield ops.apply (install, Operation.INSTALL);
    check (view.saw ("updates first 3") && view.saw ("show updates") && be.calls.length == 0,
           "install waits for updates: " + string.joinv (", ", strv (view.events)));
    view.pending = 0;

    // Removing with an unneeded dependency picked in the dialog plans again with it.
    view.events.remove_range (0, view.events.length);
    be.calls.remove_range (0, be.calls.length);
    view.extra.add (data);
    yield ops.apply ({ new PackageAction (ActionKind.REMOVE, old.pkg_ref) }, Operation.REMOVE);
    check (view.saw ("done Removed") && "plan 0ad-data" in string.joinv (",", strv (be.calls)) && "execute 2" in string.joinv (",", strv (be.calls)),
           "remove with dependency: " + string.joinv (", ", strv (be.calls)));
    ops.end_work ();
    view.extra.remove_range (0, view.extra.length);

    // A failure, then Try Again repeats the same actions.
    Environment.set_variable ("SOLUS_SM_MOCK_FAIL", "No space left on device", true);
    view.events.remove_range (0, view.events.length);
    be.calls.remove_range (0, be.calls.length);
    yield ops.apply (install, Operation.INSTALL);
    check (view.saw ("failed Not enough disk space"), "failure explained: " + string.joinv (", ", strv (view.events)));
    ops.end_work ();
    Environment.unset_variable ("SOLUS_SM_MOCK_FAIL");
    ops.retry ();
    // retry runs in the background: wait for it to finish.
    for (int i = 0; i < 100 && !view.saw ("done Installed"); i++) {
        Timeout.add (10, run_all.callback);
        yield;
    }
    check (view.saw ("done Installed"), "try again repeats the install: " + string.joinv (", ", strv (view.events)));

    // The progress heading: the group's title when everything is from one other group.
    var tp = third_party_update ("spotify");
    var plan = new Plan (be.id);
    plan.to_upgrade.add (tp);
    check (Operations.plan_heading (be, plan) == "Third Party", "Third Party heading: " + Operations.plan_heading (be, plan));
    plan.to_upgrade.add (firefox);
    check (Operations.plan_heading (be, plan) == "Solus", "mixed plan uses the backend's name");

    check (Operation.REMOVE.destructive () && !Operation.INSTALL.destructive (), "only removing is destructive");
    check (Operation.UPDATE.done_title () == "Updates installed", "update title");
}

int main () {
    Intl.setlocale (LocaleCategory.ALL, "C");
    var loop = new MainLoop ();
    run_all.begin ((o, r) => { run_all.end (r); loop.quit (); });
    loop.run ();
    return finish ("operations");
}
