/* BackendRegistry: SourceKind order, extensions attaching whatever the registration order. */
using SolusSM;
using SolusSM.Test;

class Notes : Object, UpdateNotesProvider {
    public string title { get { return "Notes"; } }
    public string description { get { return ""; } }
    public async UpdateNotes? fetch_notes (Cancellable? c = null) { return null; }
}

string ids (Backend[] list) {
    var sb = new StringBuilder ();
    foreach (var b in list) { if (sb.len > 0) sb.append (","); sb.append (b.id); }
    return sb.str;
}

int main () {
    // Registered firmware, Flatpak, system: kept in SourceKind order.
    var reg = new BackendRegistry ();
    reg.register (new Mock.MockBackend ("fw", SourceKind.FIRMWARE));
    reg.register (new Mock.MockBackend ("fp", SourceKind.FLATPAK));
    var sys = new Mock.MockBackend ("sys", SourceKind.SYSTEM);
    reg.register (sys);
    reg.register (new Mock.MockBackend ("snap", SourceKind.SNAP));
    check (ids (reg.get_backends ()) == "sys,fp,snap,fw", "SourceKind order: " + ids (reg.get_backends ()));
    check (reg.system_backend () == sys, "system backend");

    // An extension added after the backend it extends still finds it...
    int seen = 0;
    reg.when_registered ((b) => {
        seen++;
        var host = b as UpdateNotesHost;
        if (host != null && b.source == SourceKind.SYSTEM) host.notes_provider = new Notes ();
    });
    check (seen == 4 && sys.update_notes () != null, "hook runs for the backends already there");

    // ...and one added before it, too.
    var reg2 = new BackendRegistry ();
    bool attached = false;
    reg2.when_registered ((b) => { if (b.id == "sys2") attached = true; });
    reg2.register (new Mock.MockBackend ("sys2", SourceKind.SYSTEM));
    check (attached, "hook runs for backends registered later");
    check (reg2.system_backend () != null && reg2.first_busy () == null, "nothing busy");

    // No system backend: the app falls back to generic texts.
    var reg3 = new BackendRegistry ();
    reg3.register (new Mock.MockBackend ("fp", SourceKind.FLATPAK));
    check (reg3.system_backend () == null, "no system backend");
    return finish ("registry");
}
