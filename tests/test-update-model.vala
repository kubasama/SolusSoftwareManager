/* Update grouping and selection. */
using SolSM;
using SolSM.App;
using SolSM.Test;
using SolSM.Mock;

void test_solus_all_or_none () {
    var ups = new GenericArray<Package> ();
    var ff = solus_update ("firefox");
    var gl = solus_update ("glibc");
    ups.add (gl); ups.add (ff);
    var m = new UpdateModel (ups, demo_groups ());
    var g = m.group ("mock-solus");
    check (g != null && g.all_or_none, "solus group is all-or-none");
    check (names (g.items) == "firefox,glibc", "sorted by name: " + names (g.items));
    check (g.state () == CheckState.ALL, "selected by default");

    g.set_selected (ff, false);   // deselects the whole group
    check (g.state () == CheckState.NONE, "deselecting one package deselects all of Solus");
    check (m.selected_packages ().length == 0, "nothing to update");
    g.set_selected (gl, true);
    check (g.state () == CheckState.ALL && m.selected_packages ().length == 2, "selecting one selects all");
    check (m.all_selected (), "all selected");
}

void test_flatpak_runtimes_follow_apps () {
    var ups = new GenericArray<Package> ();
    var kden = flatpak_app ("org.kde.kdenlive", "Kdenlive", "org.kde.Platform/x86_64/6.9");
    var gimp = flatpak_app ("org.gimp.GIMP", "GIMP", "org.gnome.Platform/x86_64/49");
    var kplat = flatpak_runtime ("org.kde.Platform/x86_64/6.9");
    var kloc = flatpak_runtime ("org.kde.Platform.Locale/x86_64/6.9");
    var kold = flatpak_runtime ("org.kde.Platform.Locale/x86_64/6.8");   // a different branch
    var gloc = flatpak_runtime ("org.gimp.GIMP.Locale/x86_64/stable");
    var gl = flatpak_runtime ("org.freedesktop.Platform.GL.default/x86_64/25.08");
    foreach (var p in new Package[] { kden, gimp, kplat, kloc, kold, gloc, gl }) ups.add (p);

    var m = new UpdateModel (ups, demo_groups ());
    var g = m.group ("mock-flatpak");
    check (g != null && !g.all_or_none, "flatpak group picks one by one");
    check (g.items.length == 2 && g.companions.length == 5, "apps are items, runtimes companions");
    check (names (g.companions_for (kden)) == "org.kde.Platform,org.kde.Platform.Locale",
           "kdenlive's runtime + its locale on the same branch: " + names (g.companions_for (kden)));
    check (names (g.companions_for (gimp)) == "org.gimp.GIMP.Locale", "gimp's own extension: " + names (g.companions_for (gimp)));
    check (names (g.unclaimed_companions ()) == "org.freedesktop.Platform.GL.default,org.kde.Platform.Locale",
           "unclaimed: other branch + GL driver: " + names (g.unclaimed_companions ()));
    check (g.count () == 2, "sidebar counts apps, not runtimes");

    check (g.selected_packages ().length == 7, "everything by default");
    check (g.selected_count () == 2, "two apps selected");
    g.set_selected (kden, false);
    check (g.state () == CheckState.SOME, "some selected");
    check (g.selected_count () == 1, "one app selected");
    check (g.selected_packages ().length == 6, "runtimes still go with gimp");
    g.set_selected (gimp, false);
    check (g.state () == CheckState.NONE && g.selected_packages ().length == 0,
           "no apps selected: runtimes are not updated on their own");
    g.set_all (true);
    check (g.selected_packages ().length == 7, "select all brings runtimes back");
}

void test_runtimes_only () {
    var ups = new GenericArray<Package> ();
    ups.add (flatpak_runtime ("org.kde.Platform/x86_64/6.9"));
    ups.add (flatpak_runtime ("org.freedesktop.Platform.GL.default/x86_64/25.08"));
    var m = new UpdateModel (ups, demo_groups ());
    var g = m.group ("mock-flatpak");
    check (g.count () == 1, "runtimes alone count as one update");
    check (g.state () == CheckState.ALL && g.selected_packages ().length == 2, "runtimes alone are selected");
    g.set_all (false);
    check (g.state () == CheckState.NONE && g.selected_packages ().length == 0, "and can be switched off as a group");
}

void test_third_party_and_mixed () {
    var ups = new GenericArray<Package> ();
    ups.add (third_party_update ("google-chrome-stable"));
    ups.add (third_party_update ("spotify"));
    ups.add (solus_update ("firefox"));
    ups.add (pkg ("unknown-backend", SourceKind.OTHER, "thing", "thing", PackageState.UPDATABLE));

    var m = new UpdateModel (ups, demo_groups ());
    check (m.groups.length == 3, "solus, third party, other");
    check (m.groups[0].id == "mock-solus" && m.groups[1].id == "3rd-party" && m.groups[2].id == "other",
           "group order follows the backends, unknown last");
    check (!m.groups[1].all_or_none, "Third Party picks one by one");
    check (names (m.selected_packages ()) == "firefox,google-chrome-stable,spotify,thing", names (m.selected_packages ()));
    m.group ("3rd-party").set_selected (m.group ("3rd-party").items[0], false);
    check (names (m.selected_packages ()) == "firefox,spotify,thing", "one Third Party app left out");
    check (new UpdateModel (new GenericArray<Package> (), demo_groups ()).groups.length == 0, "no updates, no groups");
}

void test_snap_group () {
    var ups = new GenericArray<Package> ();
    ups.add (snap_pkg ("spotify", "Spotify"));
    ups.add (snap_pkg ("vlc", "VLC"));
    ups.add (solus_update ("firefox"));
    var m = new UpdateModel (ups, demo_groups ());
    check (m.groups.length == 2 && m.groups[1].id == "mock-snap", "snap group after solus");
    var g = m.group ("mock-snap");
    check (!g.all_or_none && g.items.length == 2, "snaps pick one by one");
    g.set_selected (g.items[0], false);
    check (g.state () == CheckState.SOME, "partial snap selection");
}

void test_runtime_key () {
    check (UpdateGroup.runtime_key (flatpak_runtime ("org.kde.Platform/x86_64/6.9")) == "org.kde.Platform/x86_64/6.9", "runtime key");
}

class SomeNotes : Object, NotesProvider {
    public string id { get { return "some"; } }
    public string title { get { return "Some"; } }
    public string description { get { return ""; } }
    public NotesTiming when;
    public string[] groups;
    public SomeNotes (NotesTiming when, string[] groups = {}) { this.when = when; this.groups = groups; }
    public bool is_available () { return true; }
    public NotesTiming timing () { return when; }
    public string[] updates_of () { return groups; }
    public async Notes? fetch_notes (Cancellable? c = null) { return null; }
}

void test_which_notes () {
    var reg = new BackendRegistry ();
    reg.register (flatpak_backend ());
    reg.register (solus_backend ());
    var ups = new GenericArray<Package> ();
    var none = new UpdateModel (ups, demo_groups ());
    ups.add (flatpak_app ("org.gimp.GIMP", "GIMP", "org.gnome.Platform/x86_64/49"));
    var flatpak = new UpdateModel (ups, demo_groups ());
    ups.add (solus_update ("firefox"));
    var both = new UpdateModel (ups, demo_groups ());

    var always = new SomeNotes (NotesTiming.ALWAYS);
    check (none.wants_notes (always, reg) && both.wants_notes (always, reg), "notes: always");
    var system = new SomeNotes (NotesTiming.WITH_SYSTEM_UPDATES);
    check (!none.wants_notes (system, reg) && !flatpak.wants_notes (system, reg) && both.wants_notes (system, reg),
           "notes: with the system's updates");
    var one = new SomeNotes (NotesTiming.WITH_UPDATES_OF, { "mock-flatpak" });
    check (!none.wants_notes (one, reg) && flatpak.wants_notes (one, reg), "notes: with one backend's updates");
    var absent = new SomeNotes (NotesTiming.WITH_UPDATES_OF, { "aur" });
    check (!both.wants_notes (absent, reg), "notes: about a backend that isn't there");
    var either = new SomeNotes (NotesTiming.WITH_UPDATES_OF, { "aur", "mock-solus" });
    check (!flatpak.wants_notes (either, reg) && both.wants_notes (either, reg), "notes: any of several");
}

int main () {
    test_solus_all_or_none ();
    test_which_notes ();
    test_flatpak_runtimes_follow_apps ();
    test_runtimes_only ();
    test_third_party_and_mixed ();
    test_snap_group ();
    test_runtime_key ();
    return finish ("update-model");
}
