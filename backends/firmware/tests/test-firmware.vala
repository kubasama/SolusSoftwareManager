/* FwupdBackend against tests/fake-fwupdmgr. */
using SolusSM;
using SolusSM.Test;

class LogSink : Object, ProgressSink {
    public GenericArray<string> logs = new GenericArray<string> ();
    public GenericArray<Phase?> phases = new GenericArray<Phase?> ();
    public void set_phase (Phase p) { phases.add (p); }
    public void set_progress (double f) {}
    public void set_current_item (string? i) {}
    public void log_line (string l) { logs.add (l); }
    public bool has (string s) { foreach (var l in logs) if (s in l) return true; return false; }
}

async void run_tests (string fake) {
    var state = Path.build_filename (Environment.get_tmp_dir (), "solus-sm-fwupd-%d".printf ((int) Random.next_int () % 100000));
    FileUtils.remove (state);
    Environment.set_variable ("FAKE_FWUPD_STATE", state, true);
    var be = new Firmware.FwupdBackend (fake);
    check (be.is_available (), "available with fwupdmgr");
    check (!new Firmware.FwupdBackend ("/nonexistent/fwupdmgr").is_available (), "not available without");
    try {
        yield be.load ();
        var ups = yield be.list_updates ();
        check (ups.length == 2, "two firmware updates");
        Package? sys = null, dock = null;
        foreach (var u in ups) { if (u.name == "System Firmware") sys = u; else dock = u; }
        check (sys != null && sys.installed_version == "0.1.42" && sys.available_version == "0.1.46"
               && sys.download_size == 33554432 && sys.origin == "LVFS" && sys.source == SourceKind.FIRMWARE,
               "versions, size, origin");
        check (sys.needs_reboot && !dock.needs_reboot, "UEFI capsule applies on restart");
        check (sys.icon_name == "computer", "device icon");
        check ((yield be.list_installed ()).length == 0 && (yield be.search ("dock")).length == 0,
               "firmware isn't browsed or listed as software");

        // Firmware page: every updatable device, up to date or not, and fwupd's remotes.
        var devs = yield be.list_devices ();
        check (devs.length == 3, "three updatable devices (the webcam isn't): %u".printf (devs.length));
        Package? ssd = null;
        foreach (var d in devs) if (d.name == "Samsung SSD 980") ssd = d;
        check (ssd != null && ssd.state == PackageState.INSTALLED && ssd.installed_version == "3B4QFXO7"
               && ssd.available_version == null, "up-to-date device listed as installed");
        check (!be.can_remove (), "firmware can't be removed");
        var form = be.source_form ();
        check (!form.can_add && !form.can_remove && !form.can_reorder, "firmware sources: switch on/off only");
        var remotes = yield be.list_sources ();
        check (remotes.length == 4, "four remotes");
        PackageSource? testing = null;
        foreach (var r in remotes) if (r.name == "lvfs-testing") testing = r;
        check (testing != null && !testing.enabled && testing.title == "Linux Vendor Firmware Service (testing)",
               "remote title and state (\"false\" as a string)");
        yield be.set_source_enabled ("lvfs-testing", true, new LogSink ());
        remotes = yield be.list_sources ();
        foreach (var r in remotes) if (r.name == "lvfs-testing") testing = r;
        check (testing.enabled, "remote switched on through fwupdmgr");
        try {
            yield be.plan ({ new PackageAction (ActionKind.UPGRADE, ssd.pkg_ref) });
            check (false, "no update for an up-to-date device");
        } catch (BackendError.NOT_FOUND e) { check (true, "no update for an up-to-date device"); }

        var g = be.update_groups ();
        check (g.length == 1 && g[0].title == "Firmware" && !g[0].all_or_nothing && g[0].source == SourceKind.FIRMWARE,
               "one Firmware group, picked one by one");

        var det = yield be.get_details (sys.pkg_ref);
        check (det.description == "Security fixes:\n• CVE-2026-1234\n• Better battery life", "release notes as text: " + det.description);

        var plan = yield be.plan ({ new PackageAction (ActionKind.UPGRADE, sys.pkg_ref),
                                    new PackageAction (ActionKind.UPGRADE, dock.pkg_ref) });
        check (plan.to_upgrade.length == 2 && plan.needs_reboot && !plan.needs_root, "plan");
        check (plan.warnings.length == 1 && plan.warnings[0].kind == WarningKind.KEEP_POWERED, "plugged-in warning for internal firmware");
        try {
            yield be.plan ({ new PackageAction (ActionKind.REMOVE, sys.pkg_ref) });
            check (false, "removing firmware refused");
        } catch (BackendError.UNSUPPORTED e) { check (true, "removing firmware refused"); }

        var sink = new LogSink ();
        yield be.refresh (sink);
        check (sink.has ("Successfully downloaded new metadata"), "refresh logs fwupdmgr's output");

        Environment.set_variable ("FAKE_FWUPD_FAIL", "1", true);
        try {
            yield be.execute (plan, new LogSink ());
            check (false, "failed update reported");
        } catch (BackendError.FAILED e) { check ("System Firmware" in e.message, "failed update reported: " + e.message); }
        Environment.unset_variable ("FAKE_FWUPD_FAIL");

        sink = new LogSink ();
        yield be.execute (plan, sink);
        check (sink.has ("Writing") && sink.has ("Successfully installed firmware"), "live log, \\r progress split into lines");
        check ((yield be.list_updates ()).length == 0, "no updates left (fwupdmgr exit 2 is not an error)");
        devs = yield be.list_devices ();
        bool all_current = devs.length == 3;
        foreach (var d in devs) all_current &= d.state == PackageState.INSTALLED;
        check (all_current, "after updating, all three devices up to date");
    } catch (Error e) {
        check (false, "threw: " + e.message);
    }
    FileUtils.remove (state);
}

int main (string[] args) {
    var loop = new MainLoop ();
    run_tests.begin (args[1], () => loop.quit ());
    loop.run ();
    return finish ("firmware");
}
