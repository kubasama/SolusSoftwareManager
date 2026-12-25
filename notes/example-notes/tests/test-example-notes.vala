/* The notes card from a notes file, and the module registering itself. */
using SolSM;
using SolSM.Test;

async void run (string file) {
    var p = new ExampleNotes.Provider (file);
    var n = yield p.fetch_notes ();
    check (n != null && n.title == "Example OS 2026.12 is out", "title");
    check (n.excerpt.has_prefix ("This month brings"), "excerpt is the first paragraph");
    check ("<b>Highlights</b>" in n.markup && "• Hello greets" in n.full_text, "headings and list items");
    check (n.links.length == 2 && n.links[0].url == "https://example.org/news/2026-12", "links");
    p.max_age_days = 1;
    var then = new DateTime.from_iso8601 ("2026-12-18T00:00:00Z", null);
    if (new DateTime.now_utc ().difference (then) > TimeSpan.DAY)
        check ((yield p.fetch_notes ()) == null, "too old: no card");
    check ((yield new ExampleNotes.Provider ("/nonexistent").fetch_notes ()) == null, "missing file: no card");

    // Registers on its own, no package manager needed.
    Environment.set_variable ("SOL_SM_EXAMPLE_NOTES", file, true);
    var reg = new BackendRegistry ();
    ExampleNotes.register (reg);
    check (reg.notes_providers ().length == 1 && reg.system_backend () == null, "registered without a backend");
}

int main (string[] args) {
    var loop = new MainLoop ();
    run.begin (args[1], () => loop.quit ());
    loop.run ();
    return finish ("example-notes");
}
