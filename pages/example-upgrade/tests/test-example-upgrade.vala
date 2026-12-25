/* The example page: registered, shown, and its task run through the app's PageContext. */
using SolSM;
using SolSM.Test;

class Sink : Object, ProgressSink {
    public double last = 0;
    public void set_phase (Phase p) {}
    public void set_progress (double f) { last = f; }
    public void set_current_item (string? s) {}
    public void log_line (string l) {}
}

class FakeApp : Object, PageContext {
    private BackendRegistry reg = new BackendRegistry ();
    public BackendRegistry registry { get { return reg; } }
    public bool busy { get { return false; } }
    public string badge = "";
    public Sink sink = new Sink ();
    public async bool run_task (MaintenanceTask task, TaskEstimate? est = null) {
        try { yield task.run (sink); return true; } catch (Error e) { return false; }
    }
    public void show_error (string m) {}
    public void show_toast (string m) {}
    public void set_badge (string t) { badge = t; }
}

async void run_all () {
    var reg = new PageRegistry ();
    ExampleUpgrade.register (reg);
    check (reg.providers ().length == 1, "registered");
    var page = (ExampleUpgrade.Provider) reg.providers ()[0];
    var app = new FakeApp ();
    check (page.create (app) is Gtk.Widget, "makes its widget");
    yield page.reload ();
    check (app.badge == "3", "badge: the next release");
    yield page.upgrade ();
    yield page.reload ();
    check (page.release == 3 && app.sink.last == 1.0 && app.badge == "", "upgraded, nothing newer");
    check (new ExampleUpgrade.UpgradeTask (page).needs_restart (), "asks for a restart");
}

int main (string[] args) {
    Gtk.init (ref args);
    run_all.begin (() => Gtk.main_quit ());
    Gtk.main ();
    return finish ("example upgrade");
}
