/* The Snap backend against fake-snapd.py. */
using SolSM;
using SolSM.Test;

class Sink : Object, ProgressSink {
    public GenericArray<string> files = new GenericArray<string> ();
    public double last = 0;
    public bool backwards = false;
    public GenericArray<string> phases = new GenericArray<string> ();
    public void set_phase (Phase p) { phases.add (p.to_string ()); last = 0; }
    public void set_progress (double f) { if (f < 0) { unknown = true; return; } backwards |= f < last; last = f; }
    public bool unknown = false;
    public GenericArray<string> counts = new GenericArray<string> ();
    public void set_counts (int done, int total) {
        var t = "%d/%d".printf (done, total);
        if (counts.length == 0 || counts[counts.length - 1] != t) counts.add (t);
    }
    public GenericArray<string> items = new GenericArray<string> ();
    public void set_current_item (string? s) { if (s != null) items.add (s); }
    public GenericArray<string> logs = new GenericArray<string> ();
    public void log_line (string l) { logs.add (l); }
    public void item_started (string n, int64 t) { files.add ("start " + n); }
    public void item_finished (string n) { files.add ("done " + n); }
}

string join (string sep, GenericArray<string> a) {
    var sb = new StringBuilder ();
    foreach (var x in a) { if (sb.len > 0) sb.append (sep); sb.append (x); }
    return sb.str;
}

Package? named (GenericArray<Package> l, string id) {
    foreach (var p in l) if (p.pkg_ref.id == id) return p;
    return null;
}

/* A snapd that takes the connection and never answers. */
async void silent (string path) {
    try {
        var s = new Socket (SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
        s.bind (new UnixSocketAddress (path), false);
        s.listen ();
        var be = new Snap.SnapBackend (path);
        be.client.timeout = 1;
        try {
            yield be.load ();
            check (false, "a silent snapd is an error");
        } catch (Error e) {
            check (e is IOError.TIMED_OUT, "a silent snapd is given up: " + e.message);
        }
        check ((yield be.list_installed ()).length == 0, "nothing listed then");
        s.close ();
    } catch (Error e) { check (false, "silent snapd: " + e.message); }
    FileUtils.remove (path);
}

async void run (string socket) {
    yield silent (socket + "-silent");
    string data;
    try {
        data = DirUtils.make_tmp ("snapdata-XXXXXX");
    } catch (FileError e) {
        error ("temporary folder: %s", e.message);
    }
    DirUtils.create (Path.build_filename (data, "firefox"), 0755);
    var be = new Snap.SnapBackend (socket, "/nonexistent", data);
    be.poll_ms = 10;
    check (be.is_available (), "socket found");
    try {
        yield be.load ();
        var inst = yield be.list_installed ();
        check (inst.length == 2, "firefox + core22 installed: %u".printf (inst.length));
        var ff = named (inst, "firefox");
        check (ff != null && ff.name == "Firefox" && ff.source == SourceKind.SNAP, "store title as name");
        check (ff.state == PackageState.UPDATABLE && ff.installed_version == "140.0" && ff.available_version == "141.0",
               "update 140.0 -> 141.0");
        check (ff.origin == "Snap Store · Mozilla", "origin with publisher: " + ff.origin);
        check (ff.download_size == 25000000, "download size from the store");
        check (ff.updated_at == 1793956830, "updated when the current revision was installed");
        var created = File.new_for_path (Path.build_filename (data, "firefox"))
            .query_info (FileAttribute.TIME_CREATED, FileQueryInfoFlags.NONE);
        if (created.has_attribute (FileAttribute.TIME_CREATED))
            check (ff.installed_at == (int64) created.get_attribute_uint64 (FileAttribute.TIME_CREATED),
                   "installed when its data folder was made");
        DirUtils.remove (Path.build_filename (data, "firefox"));
        DirUtils.remove (data);
        var core = named (inst, "core22");
        check (core != null && core.installed_at == core.updated_at, "installed falls back to the revision without a data folder");

        check (core != null && core.icon_url == "https://dl.example.org/core22.png",
               "an installed snap keeps the store's icon: " + (core.icon_url ?? "none"));
        var again = yield be.search ("firefox");
        check (again.length == 1 && again[0].icon_url == "https://dl.example.org/firefox.png", "also when found in a search");

        var ups = yield be.list_updates ();
        check (ups.length == 1 && ups[0].pkg_ref.id == "firefox", "one update");

        var hits = yield be.search ("music");
        check (hits.length == 1 && hits[0].pkg_ref.id == "spotify" && hits[0].state == PackageState.AVAILABLE,
               "search by summary (chunked reply)");
        check (hits.length > 0 && hits[0].icon_url == "https://dl.example.org/spotify.png", "the store's icon");
        check ((yield be.search ("nothing-like-this")).length == 0, "no results is not an error");

        var d = yield be.get_details (new PackageRef ("snap", "spotify"));
        check (d.developer == "Spotify ✓", "verified publisher: " + (d.developer ?? "null"));
        check (d.screenshots.length == 1 && d.screenshots[0].has_suffix ("spotify-1.png"), "screenshots from media");
        check (d.homepage == "https://example.org/spotify" && d.license == "MPL-2.0", "website + license");
        bool classic_fact = false;
        foreach (var f in d.facts) classic_fact |= f.kind == FactKind.CONFINEMENT && f.value == "classic";
        check (classic_fact, "confinement fact");

        var est = yield be.get_maintenance_tasks ()[0].estimate ();
        check (est.items.length == 1 && est.reclaimable_bytes == 30000000, "one old firefox revision, 30 MB");

        // Install a classic snap: the plan warns, the request says classic.
        var plan = yield be.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("snap", "spotify")) });
        check (plan.to_install.length == 1 && !plan.needs_root, "install plan, no root of ours");
        check (plan.warnings.length == 1 && plan.warnings[0].kind == WarningKind.FULL_SYSTEM_ACCESS, "classic warning");
        var sink = new Sink ();
        yield be.execute (plan, sink);
        var files = join (",", sink.files);
        check (files == "start core24,start Spotify,done core24,done Spotify", "both downloads shown as file rows: " + files);
        bool bytes = false;
        foreach (var it in sink.items) if (it == "Spotify  %s of %s".printf (format_size (2000), format_size (3000))) bytes = true;
        check (bytes, "download bytes on the item line");
        // First the snap itself, while the change is asked for.
        check (sink.items.length > 1 && sink.items[1] == "core24" && sink.unknown,
               "before the size is known: the snap's name and a moving bar: " + join (" | ", sink.items));
        check (join (",", sink.phases) == Phase.DOWNLOADING.to_string () + "," + Phase.INSTALLING.to_string (),
               "Downloading, then Installing, however tasks interleave: " + join (",", sink.phases));
        check (!sink.backwards, "progress never goes backwards in a step");
        var seen = new HashTable<string, bool> (str_hash, str_equal);
        bool once = true;
        foreach (var l in sink.logs) { if (l in seen && !l.has_prefix ("snap ")) once = false; seen.insert (l, true); }
        check (once && sink.logs.length == 6, "each task logged once: " + join (" | ", sink.logs));
        var steps = be.plan_steps (plan);
        check (steps.length == 2 && steps[0].phase == Phase.DOWNLOADING && steps[1].phase == Phase.INSTALLING,
               "the same steps as Flatpak");
        check (sink.last > 0.99, "finished at 100%");
        check (named (yield be.list_installed (), "spotify") != null, "spotify installed after the change");

        // snapd restarts in the middle of a change: it goes on.
        plan = yield be.plan ({ new PackageAction (ActionKind.INSTALL, new PackageRef ("snap", "vlc")) });
        yield be.execute (plan, new Sink ());
        check (named (yield be.list_installed (), "vlc") != null, "a change survives snapd being away for a moment");
        be.away_seconds = 0;
        plan = yield be.plan ({ new PackageAction (ActionKind.REMOVE, new PackageRef ("snap", "vlc")) });
        try {
            yield be.execute (plan, new Sink ());
            check (false, "a snapd that stays away should be an error");
        } catch (Error e) { }
        be.away_seconds = 90;

        // Refresh firefox: the update goes away.
        plan = yield be.plan ({ new PackageAction (ActionKind.UPGRADE, new PackageRef ("snap", "firefox")) });
        yield be.execute (plan, new Sink ());
        check ((yield be.list_updates ()).length == 0, "no updates after refresh");

        // Remove old revisions (now two: 6000 and 5900 -> keeps the newest disabled one only).
        var task = be.get_maintenance_tasks ()[0];
        est = yield task.estimate ();
        check (est.items.length == 1, "one old revision after refresh");
        yield task.run (new Sink ());
        est = yield task.estimate ();
        check (est.items.length == 0, "old revisions removed");

        // Remove a snap.
        plan = yield be.plan ({ new PackageAction (ActionKind.REMOVE, new PackageRef ("snap", "spotify")) });
        check (plan.disk_delta < 0, "removing frees space");
        yield be.execute (plan, new Sink ());
        check (named (yield be.list_installed (), "spotify") == null, "spotify removed");

        // Several updates: one change. If snapd refuses it because of one of them, the others are still done.
        var many = new Plan ("snap");
        foreach (var n in new string[] { "firefox", "vlc" }) many.to_upgrade.add (new Package (new PackageRef ("snap", n), SourceKind.SNAP, n));
        sink = new Sink ();
        yield be.execute (many, sink);
        check (join (",", sink.phases) == Phase.DOWNLOADING.to_string () + "," + Phase.INSTALLING.to_string (),
               "two updates, two steps: " + join (",", sink.phases));
        check (join (" ", sink.counts) == "1/2 2/2" || join (" ", sink.counts).has_prefix ("1/2 "), "counted: " + join (" ", sink.counts));
        check (!sink.backwards && sink.last > 0.99, "progress to the end");
        many.to_upgrade.add (new Package (new PackageRef ("snap", "busy-app"), SourceKind.SNAP, "busy-app"));
        sink = new Sink ();
        try {
            yield be.execute (many, sink);
            check (false, "a running app's snap should be reported");
        } catch (BackendError.FAILED e) {
            check ("running apps" in e.message, "says why it wasn't updated: " + e.message);
        }
        check ("snap refresh vlc" in join ("|", sink.logs), "the others are updated: " + join ("|", sink.logs));
        check (!sink.backwards && sink.phases.length == 2, "still two steps");

        // snapd refusing (polkit canceled) is NOT_AUTHORIZED.
        try {
            var bad = new Package (new PackageRef ("snap", "denied"), SourceKind.SNAP, "denied");
            var p2 = new Plan ("snap");
            p2.to_remove.add (bad);
            yield be.execute (p2, new Sink ());
            check (false, "denied change should throw");
        } catch (BackendError.NOT_AUTHORIZED e) {
        } catch (Error e) {
            check (false, "wrong error for denied: " + e.message);
        }

        var log = yield be.client.get_json ("/v2/_log");
        bool interaction = false, classic = false;
        log.array ().foreach_element ((a, i, n) => {
            var l = n.get_string ();
            if ("interaction=true" in l) interaction = true;
            if ("spotify" in l && "\"classic\": true" in l) classic = true;
        });
        check (interaction, "requests allow polkit interaction");
        check (classic, "classic flag sent for spotify");
    } catch (Error e) {
        check (false, "threw: " + e.message);
    }
}

int main (string[] args) {
    // args: python, fake-snapd.py. The socket goes in a short temporary directory:
    // a Unix socket path is limited to 108 bytes, and build directories can be deeper.
    string dir;
    try { dir = DirUtils.make_tmp ("sol-sm-snap-XXXXXX"); } catch (Error e) { print ("%s\n", e.message); return 1; }
    var socket = Path.build_filename (dir, "snapd.socket");
    Subprocess server;
    try {
        server = new Subprocess (SubprocessFlags.STDOUT_PIPE, args[1], args[2], socket);
        var line = new DataInputStream (server.get_stdout_pipe ()).read_line ();
        if (line != "ready") { print ("fake snapd did not start\n"); return 1; }
    } catch (Error e) {
        print ("starting fake snapd: %s\n", e.message);
        return 1;
    }
    var loop = new MainLoop ();
    // Fail with a message instead of meson's bare TIMEOUT if a request hangs.
    Timeout.add_seconds (20, () => { check (false, "stuck (a snapd request never finished)"); loop.quit (); return Source.REMOVE; });
    run.begin (socket, () => loop.quit ());
    loop.run ();
    // force_exit () only queues the signal: without the wait the test can end first and
    // leave the server running, and meson waits for it until the timeout.
    server.force_exit ();
    try { server.wait (); } catch (Error e) {}
    FileUtils.remove (socket);
    DirUtils.remove (dir);
    return finish ("snap");
}
