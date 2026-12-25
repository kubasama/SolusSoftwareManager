/* BackendRegistry: SourceKind order, and notes next to the backends. */
using SolSM;
using SolSM.Test;

class TestNotes : Object, NotesProvider {
    private bool here;
    public TestNotes (bool here) { this.here = here; }
    public string id { get { return "test"; } }
    public bool is_available () { return here; }
    public string title { get { return "Notes"; } }
    public string description { get { return ""; } }
    public async Notes? fetch_notes (Cancellable? c = null) { return null; }
}

string ids (Backend[] list) {
    var sb = new StringBuilder ();
    foreach (var b in list) { if (sb.len > 0) sb.append (","); sb.append (b.id); }
    return sb.str;
}

/* Moving a source where the higher number wins. */
void priorities () {
    string[] seen = {};
    foreach (var t in new string[] { "1 1 1", "3 1 2", "3 2 1", "0 5", "7", "2 2 9 1" }) {
        int[] n = {};
        foreach (var x in t.split (" ")) n += int.parse (x);
        string[] r = {};
        foreach (var x in SolSM.falling_priorities (n)) r += x.to_string ();
        seen += string.joinv (" ", r);
    }
    check (string.joinv (", ", seen) == "3 2 1, 4 3 2, 3 2 1, 6 5, 7, 11 10 9 1", "priorities: " + string.joinv (", ", seen));
}

int main () {
    priorities ();
    // Registered firmware, Flatpak, system: kept in SourceKind order.
    var reg = new BackendRegistry ();
    reg.register (new Mock.MockBackend ("fw", SourceKind.FIRMWARE));
    reg.register (new Mock.MockBackend ("fp", SourceKind.FLATPAK));
    var sys = new Mock.MockBackend ("sys", SourceKind.SYSTEM);
    reg.register (sys);
    reg.register (new Mock.MockBackend ("snap", SourceKind.SNAP));
    check (ids (reg.get_backends ()) == "sys,fp,snap,fw", "SourceKind order: " + ids (reg.get_backends ()));
    check (reg.system_backend () == sys, "system backend");
    int before = reg.get_backends (true).length;
    GLib.Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*the second is ignored*");
    reg.register (new Mock.MockBackend (sys.id, SourceKind.SYSTEM));
    check (reg.get_backends (true).length == before, "an id registers only once");

    check (reg.first_busy () == null, "nothing busy");

    // Notes stand on their own: they need no backend, only a system they are for.
    var reg2 = new BackendRegistry ();
    reg2.register_notes (new TestNotes (true));
    reg2.register_notes (new TestNotes (false));
    check (reg2.notes_providers ().length == 1, "only notes for this system are kept");
    check (reg2.notes_providers ()[0].timing () == NotesTiming.ALWAYS, "shown on their own by default");

    // No system backend: the app falls back to generic texts.
    var reg3 = new BackendRegistry ();
    reg3.register (new Mock.MockBackend ("fp", SourceKind.FLATPAK));
    check (reg3.system_backend () == null, "no system backend");
    return finish ("registry");
}
