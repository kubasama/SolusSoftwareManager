/*
 * The example package manager end to end: lists, plans, changes, sources,
 * history and rolling back, package files and the lock, in a temporary
 * state folder. A backend's own tests belong in its folder like this one.
 */
using SolusSM;
using SolusSM.Test;

class Sink : Object, ProgressSink {
    public GenericArray<string> lines = new GenericArray<string> ();
    public Phase last = Phase.QUEUED;
    public void set_phase (Phase p) { last = p; }
    public void set_progress (double f) {}
    public void set_current_item (string? s) {}
    public void log_line (string l) { lines.add (l); }
}

Package? named (GenericArray<Package> l, string id) {
    foreach (var p in l) if (p.pkg_ref.id == id) return p;
    return null;
}

async void apply (Example.ExampleBackend be, ActionKind kind, string id) throws Error {
    var plan = yield be.plan ({ new PackageAction (kind, new PackageRef (be.id, id)) });
    yield be.execute (plan, new Sink ());
    yield be.load ();
}

async void run (string repo, string state) {
    var be = new Example.ExampleBackend (repo, state);
    be.step_ms = 0;
    try {
        check (be.is_available (), "repository folder found");
        yield be.load ();
        var keys = "";
        foreach (var o in be.source_options ()) keys += o.key + " ";
        check (keys == "example example-local example-extras ", "source options: " + keys);

        // Search, then install with a dependency.
        var hits = yield be.search ("the world");
        check (hits.length == 1 && hits[0].pkg_ref.id == "hello" && hits[0].state == PackageState.AVAILABLE,
               "search by summary: " + names (hits));
        check (hits[0].source_key == Example.ExampleBackend.KEY_REPOSITORY, "repository key");
        var plan = yield be.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef (be.id, "hello")) });
        check (names (plan.to_install) == "Hello,hello-data", "dependency planned: " + names (plan.to_install));
        check (plan.download_size == 1450000 && !plan.needs_root, "sizes and no root");
        yield be.execute (plan, new Sink ());
        yield be.load ();
        var inst = yield be.list_installed ();
        check (inst.length == 2 && named (inst, "hello-data").is_auto_installed && !named (inst, "hello").is_auto_installed,
               "installed, the dependency as automatic");
        check (named (inst, "hello").installed_at > 0, "install date");

        // Removing hello offers to remove hello-data too.
        plan = yield be.plan ({ new PackageAction (ActionKind.REMOVE, new PackageRef (be.id, "hello")) });
        check (plan.to_remove.length == 1 && names (plan.unneeded) == "hello-data", "unneeded: " + names (plan.unneeded));

        // The base system can't be removed.
        yield apply (be, ActionKind.INSTALL, "base-files");
        plan = yield be.plan ({ new PackageAction (ActionKind.REMOVE, new PackageRef (be.id, "base-files")) });
        check (plan.is_empty () && plan.warnings.length == 1 && plan.warnings[0].kind == WarningKind.BASE_SYSTEM, "base system kept");

        // An update: a second repository with a newer hello, higher priority.
        var newer = Path.build_filename (state, "newer.json");
        FileUtils.set_contents (newer, """{ "packages": [ { "name": "hello", "title": "Hello", "version": "2.13",
            "release": 5, "summary": "Greets the world", "size": 260000, "depends": ["hello-data"] } ] }""");
        yield be.add_source ("newer", newer, new Sink ());
        yield be.set_source_priority ("newer", 0, new Sink ());
        var sources = yield be.list_sources ();
        check (sources[0].name == "newer" && sources[1].name == "main", "priority order");
        var ups = yield be.list_updates ();
        check (ups.length == 1 && ups[0].available_version == "2.13", "update from the new source");
        yield apply (be, ActionKind.UPGRADE, "hello");
        check ((yield be.list_updates ()).length == 0, "updated");

        // History, and rolling back the update from the cache.
        var history = yield be.list_history ();
        check (history.length == 3 && history[0].kind == "upgrade" && history[0].can_roll_back, "history newest first");
        var rb = yield be.check_rollback (history[0]);
        check (rb.needed == 1 && rb.cached == 1, "older version cached");
        yield be.roll_back (history[0], new Sink ());
        yield be.load ();
        check (named (yield be.list_installed (), "hello").installed_version == "2.12", "rolled back to 2.12");

        // A source can't be removed while essential; others can.
        try {
            yield be.remove_source ("main", new Sink ());
            check (false, "essential source removed");
        } catch (BackendError.FAILED e) { }
        yield be.remove_source ("newer", new Sink ());

        // Extras only with the catalog on, in their own update group.
        check ((yield be.search ("tunebox")).length == 0, "catalog off: not found");
        be.set_catalog_enabled (Example.ExampleBackend.CATALOG_EXTRAS, true);
        var tb = (yield be.search ("tunebox"))[0];
        check (tb.source_key == Example.ExampleBackend.KEY_EXTRAS && tb.update_group == Example.ExampleBackend.CATALOG_EXTRAS,
               "extras key and group");
        plan = yield be.plan ({ new PackageAction (ActionKind.INSTALL, tb.pkg_ref) });
        check (plan.warnings.length == 2 && plan.warnings[0].kind == WarningKind.THIRD_PARTY_SOURCE
               && plan.warnings[1].kind == WarningKind.RESTRICTED_SOURCE, "extras: warnings before installing");
        check (named (yield be.list_installed (), "base-files").origin_detail != null, "badge tooltip names the repository file");

        // A package file installs as local.
        var file = Path.build_filename (state, "mytool.expkg");
        FileUtils.set_contents (file, """{ "name": "mytool", "title": "My Tool", "version": "0.1", "release": 1 }""");
        var fp = yield be.open_file (File.new_for_path (file));
        check (fp.source_key == Example.ExampleBackend.KEY_LOCAL && fp.origin == "mytool.expkg", "file package");
        plan = yield be.plan ({ new PackageAction (ActionKind.INSTALL, fp.pkg_ref) });
        check (plan.warnings.length == 1 && plan.warnings[0].kind == WarningKind.FROM_FILE, "from-file warning");
        yield be.execute (plan, new Sink ());
        yield be.load ();
        var mine = named (yield be.list_installed (), "mytool");
        check (mine != null && mine.is_local && mine.source_key == Example.ExampleBackend.KEY_LOCAL, "installed as local");

        // Maintenance: the cache has the downloads.
        var est = yield be.get_maintenance_tasks ()[0].estimate ();
        check (est.reclaimable_bytes > 0, "cache has packages");

        // Another process holding the lock makes changes wait.
        var sleeper = new Subprocess (SubprocessFlags.NONE, "sleep", "30");
        FileUtils.set_contents (Path.build_filename (state, "lock"), sleeper.get_identifier ());
        check (be.is_busy (), "busy while another process holds the lock");
        try {
            yield apply (be, ActionKind.INSTALL, "pixel-paint");
            check (false, "changed while locked");
        } catch (BackendError.LOCKED e) { }
        sleeper.force_exit ();
        yield sleeper.wait_async ();
        check (!be.is_busy (), "a lock of an ended process doesn't count");
    } catch (Error e) {
        check (false, "error: " + e.message);
    }
}

int main (string[] args) {
    string state;
    try { state = DirUtils.make_tmp ("solus-sm-example-XXXXXX"); } catch (Error e) { print ("%s\n", e.message); return 1; }
    var loop = new MainLoop ();
    run.begin (args[1], state, () => loop.quit ());
    loop.run ();
    try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (state)); } catch (Error e) { }
    return finish ("example");
}
