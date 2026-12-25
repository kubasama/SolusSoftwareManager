/* A backend the app knows nothing about works through the registry, with words of its own. */
using SolSM;
using SolSM.App;
using SolSM.Test;

async void run () throws Error {
    var reg = new BackendRegistry ();
    DropIn.register (reg, null);
    SourceKinds.load (reg);
    yield reg.load_all ();
    var found = yield reg.search ("tool");
    check (found.length == 1, "found in a search");
    check (SourceKinds.option (SourceKinds.of (found[0])) != null, "has its row, badge and filter");
    var d = yield reg.get_backend ("drop-in").get_details (found[0].pkg_ref);
    check (Format.fact_label (d.facts[0]) == "Shelf" && Format.fact_value (d.facts[0]) == "3", "a fact of its own");
    var plans = yield reg.plan ({ new PackageAction (ActionKind.REMOVE, found[0].pkg_ref) });
    check (plans.length == 1 && Format.warning (plans[0].warnings[0]) == "The shelf stays empty.", "a warning of its own");
    FileIOStream io;
    var on_disk = File.new_tmp ("sol-sm-XXXXXX.dropin", out io);
    var file = yield reg.open_file (on_disk);
    on_disk.delete ();
    check (Format.install_label (file) == "Downgrade", "says itself how versions compare: " + Format.install_label (file));
}

int main () {
    var loop = new MainLoop ();
    run.begin ((o, r) => {
        try { run.end (r); } catch (Error e) { check (false, e.message); }
        loop.quit ();
    });
    loop.run ();
    return finish ("drop-in");
}
