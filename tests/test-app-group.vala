/* Grouping apps across sources, and source kinds. */
using SolusSM;
using SolusSM.App;
using SolusSM.Test;
using SolusSM.Mock;

Package solus (string name, string? appstream_id = null, PackageState st = PackageState.AVAILABLE) {
    var p = pkg ("eopkg", SourceKind.SYSTEM, name, name, st);
    p.appstream_id = appstream_id;
    p.origin = "Solus";
    return p;
}

AppGroup? find (GenericArray<AppGroup> gs, string name) {
    foreach (var g in gs) foreach (var m in g.members) if (m.name == name) return g;
    return null;
}

int main () {
    var l = new GenericArray<Package> ();
    var blender_s = solus ("blender");                                   // no AppStream id in Solus
    var blender_f = flatpak_app ("org.blender.Blender", "Blender", null, PackageState.AVAILABLE);
    var gimp_s = solus ("gimp", "org.gimp.GIMP", PackageState.INSTALLED);
    var gimp_dev = solus ("gimp-devel");
    var gimp_f = flatpak_app ("org.gimp.GIMP", "GNU Image Manipulation Program", null, PackageState.AVAILABLE);
    var gimp_fu = flatpak_app ("org.gimp.GIMP", "GNU Image Manipulation Program", null, PackageState.AVAILABLE, "user");
    var steam_s = solus ("steam");
    var steam_f = flatpak_app ("com.valvesoftware.Steam", "Steam", null, PackageState.AVAILABLE);
    var kate_f = flatpak_app ("org.kde.kate", "Kate", null, PackageState.AVAILABLE);
    foreach (var p in new Package[] { blender_s, blender_f, gimp_s, gimp_dev, gimp_f, steam_s, steam_f, kate_f }) l.add (p);

    var gs = AppGroup.group (l, { "solus", "flatpak", "snap", "third" });
    check (gs.length == 5, "blender, gimp, gimp-devel, steam, kate: %u groups".printf (gs.length));
    var b = find (gs, "blender");
    check (b != null && b.members.length == 2, "blender merged by the tail of org.blender.Blender");
    check (b.primary == blender_s, "Solus preferred by default");
    check (b.display_name == "Blender", "AppStream name shown");
    var g = find (gs, "gimp");
    check (g != null && g.members.length == 2, "gimp merged by AppStream id");
    check (g.primary == gimp_s && g.installed_member () == gimp_s, "installed copy is primary");
    check (find (gs, "gimp-devel").members.length == 1, "gimp-devel stays alone (same backend never merges)");
    check (find (gs, "steam").members.length == 2, "steam merged by name");

    var pf = AppGroup.group (l, { "flatpak", "solus", "snap", "third" });
    check (find (pf, "blender").primary == blender_f, "prefer Flatpak picks Flathub");
    check (find (pf, "gimp").primary == gimp_s, "but the installed copy still wins");
    var sf = AppGroup.group (l, { "snap", "solus", "flatpak", "third" });
    check (find (sf, "blender").primary == blender_s, "order: Solus before Flatpak when Snap (absent) is first");
    var ff = AppGroup.group (l, { "snap", "flatpak", "solus", "third" });
    check (find (ff, "steam").primary == steam_f, "order: Flatpak second still beats Solus third");

    // System and user Flatpak copies of one app.
    var two = new GenericArray<Package> ();
    two.add (gimp_fu); two.add (gimp_f);
    var tg = AppGroup.group (two, { "flatpak", "solus", "snap", "third" });
    check (tg.length == 2, "one backend's own duplicates are left to that backend (Flatpak search dedupes them)");

    check (SourceKinds.of (gimp_s) == SourceKinds.SOLUS, "solus kind");
    check (SourceKinds.of (gimp_f) == SourceKinds.FLATPAK, "flatpak kind");
    check (SourceKinds.of (flatpak_runtime ("org.kde.Platform/x86_64/6.9")) == SourceKinds.RUNTIMES, "runtime kind");
    var local = solus ("my-tool", null, PackageState.INSTALLED);
    local.is_local = true;
    check (SourceKinds.of (local) == SourceKinds.LOCAL, "local kind");
    var third = solus ("google-chrome-stable", null, PackageState.INSTALLED);
    third.origin = "3rd-party";
    check (SourceKinds.of (third) == SourceKinds.THIRD, "3rd-party kind");
    check (SourceKinds.of (snap_pkg ("spotify", "Spotify")) == SourceKinds.SNAP, "snap kind");

    // The same app from Solus, Flathub and the Snap Store.
    var three = new GenericArray<Package> ();
    three.add (solus ("firefox"));
    three.add (flatpak_app ("org.mozilla.firefox", "Firefox", null, PackageState.AVAILABLE));
    three.add (snap_pkg ("firefox", "Firefox", PackageState.AVAILABLE));
    var tg3 = AppGroup.group (three, { "solus", "flatpak", "snap", "third" });
    check (tg3.length == 1 && tg3[0].members.length == 3, "firefox from three sources is one row");
    return finish ("app-group");
}
