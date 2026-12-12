/* The transaction queue retries while the backend is locked. */
int main () {
    var loop = new MainLoop ();
    var reg = new SolusSM.BackendRegistry ();
    var mock = SolusSM.Mock.three_updates ();
    mock.locked_attempts = 2;
    reg.queue.lock_retry_seconds = 1;
    reg.register (mock);

    reg.queue.idle.connect (() => loop.quit ());

    var go = new SolusSM.Transaction[0];
    reg.load_all.begin (null, () => {
        reg.list_updates.begin (null, (o, res) => {
            var ups = reg.list_updates.end (res);
            print ("updates: %u\n", ups.length);
            SolusSM.PackageAction[] acts = {};
            foreach (var p in ups) acts += new SolusSM.PackageAction (SolusSM.ActionKind.UPGRADE, p.pkg_ref);
            reg.plan.begin (acts, null, (o2, res2) => {
                try {
                    var plans = reg.plan.end (res2);
                    print ("plans: %d, download %" + uint64.FORMAT + " MB, reboot=%s\n", plans.length,
                           plans[0].download_size / (1024 * 1024), plans[0].needs_reboot.to_string ());
                    go = reg.execute (plans);
                    go[0].notify["phase"].connect (() => print ("phase -> %s\n", go[0].phase.to_string ()));
                    go[0].log.connect ((l) => print ("  log: %s\n", l));
                } catch (Error e) { error (e.message); }
            });
        });
    });
    loop.run ();
    assert (go[0].phase == SolusSM.Phase.FINISHED);
    print ("OK\n");
    return 0;
}
