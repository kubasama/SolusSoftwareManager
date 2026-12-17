/* Maps the helper's JSON events to ProgressSink calls, including parallel downloads. */
using SolusSM;
using SolusSM.Test;

class RecordingSink : Object, ProgressSink {
    public GenericArray<string> calls = new GenericArray<string> ();
    public double last = -2;
    public void set_phase (Phase p) { calls.add ("phase " + p.to_string ()); }
    public void set_progress (double f) { last = f; }
    public string item = "";
    public void set_current_item (string? s) { item = s ?? ""; }
    public void log_line (string l) { calls.add ("log " + l); }
    public void item_started (string n, int64 t) { calls.add ("start %s ".printf (n) + t.to_string ()); }
    public void item_progress (string n, int64 c) { calls.add ("progress %s ".printf (n) + c.to_string ()); }
    public void item_finished (string n) { calls.add ("done " + n); }
}

bool has (RecordingSink s, string c) {
    foreach (var x in s.calls) if (x == c) return true;
    return false;
}

int main () {
    var h = new Eopkg.HelperClient ();
    var s = new RecordingSink ();
    string[] lines = {
        """{"ev":"phase","op":"download","items":2,"total":300}""",
        """{"ev":"item","name":"a.eopkg","total":100}""",
        """{"ev":"item","name":"b.eopkg","total":200}""",
        """{"ev":"progress","name":"a.eopkg","completed":50}""",
        """{"ev":"progress","name":"b.eopkg","completed":100}""",
        """{"ev":"item_done","name":"a.eopkg"}""",
        """{"ev":"log","level":"warning","msg":"slow mirror"}""",
        "plain text from eopkg",
    };
    foreach (var l in lines) h.handle_line (l, s);
    check (has (s, "start a.eopkg 100") && has (s, "start b.eopkg 200"), "both files started");
    check (has (s, "progress b.eopkg 100"), "per-file progress");
    check (has (s, "done a.eopkg"), "file finished");
    check ((s.last - 0.6667).abs () < 0.001, "overall = 200 of 300 bytes (a finished counts in full): %f".printf (s.last));
    check (has (s, "log [warning] slow mirror"), "warnings keep their level");
    check (has (s, "log plain text from eopkg"), "non-JSON output is logged, not dropped");

    // A Third Party build downloading the vendor's file: item line and step bar.
    var s5 = new RecordingSink ();
    var h5 = new Eopkg.HelperClient ();
    h5.handle_line ("""{"ev":"phase","op":"build","items":2,"total":null}""", s5);
    h5.handle_line ("""{"ev":"item","name":"google-chrome-stable","total":null}""", s5);
    h5.handle_line ("""{"ev":"fetch","file":"chrome.deb","percent":50}""", s5);
    check (s5.item == _("Downloading %s · %d%%").printf ("chrome.deb", 50), "fetch item line: " + s5.item);
    check ((s5.last - 0.25).abs () < 0.001, "half of the first of two builds: %f".printf (s5.last));
    h5.handle_line ("""{"ev":"fetch","file":"pspec.xml","percent":-1}""", s5);
    check (s5.item == _("Downloading %s").printf ("pspec.xml"), "unknown amount: " + s5.item);
    check ((s5.last - 0.25).abs () < 0.001, "an unknown amount leaves the bar: %f".printf (s5.last));
    h5.handle_line ("""{"ev":"label","msg":"google-chrome-stable"}""", s5);
    check (s5.item == "google-chrome-stable", "after the download: " + s5.item);

    // One item line: the oldest file downloading, how many others, and the bytes so far.
    var s3 = new RecordingSink ();
    h.handle_line ("""{"ev":"phase","op":"download","items":2,"total":null}""", s3);
    h.handle_line ("""{"ev":"item","name":"a","total":4000000}""", s3);
    h.handle_line ("""{"ev":"item","name":"b","total":2000000}""", s3);
    h.handle_line ("""{"ev":"progress","name":"a","completed":1000000}""", s3);
    h.handle_line ("""{"ev":"progress","name":"b","completed":500000}""", s3);
    check (s3.item == "a + 1 more  %s".printf (format_size (1500000)), "downloads: " + s3.item);
    h.handle_line ("""{"ev":"item_done","name":"a"}""", s3);
    h.handle_line ("""{"ev":"progress","name":"b","completed":1500000}""", s3);
    check (s3.item == "b  %s".printf (format_size (5500000)), "next download: " + s3.item);
    // With the plan's download size, the bar follows the bytes.
    var h2 = new Eopkg.HelperClient ();
    h2.download_total = 6000000;
    var s4 = new RecordingSink ();
    h2.handle_line ("""{"ev":"phase","op":"download","items":2,"total":null}""", s4);
    h2.handle_line ("""{"ev":"item","name":"a","total":4000000}""", s4);
    h2.handle_line ("""{"ev":"item","name":"b","total":2000000}""", s4);
    h2.handle_line ("""{"ev":"progress","name":"a","completed":1000000}""", s4);
    h2.handle_line ("""{"ev":"progress","name":"b","completed":500000}""", s4);
    check ((s4.last - 0.25).abs () < 0.001, "download bar by bytes: %f".printf (s4.last));
    check (s4.item == "a + 1 more  %s of %s".printf (format_size (1500000), format_size (6000000)), "one line with the total: " + s4.item);
    h2.handle_line ("""{"ev":"item_done","name":"b"}""", s4);
    check ((s4.last - 0.5).abs () < 0.001, "finished file counts in full: %f".printf (s4.last));

    // Installing shows just the name, the counts are on the step.
    h.handle_line ("""{"ev":"phase","op":"install","items":2,"total":null}""", s3);
    h.handle_line ("""{"ev":"item","name":"a","total":null}""", s3);
    check (s3.item == "a", "install item: " + s3.item);

    // No items and no total: the bar pulses until a phase reports its own fraction (verify).
    var s2 = new RecordingSink ();
    h.handle_line ("""{"ev":"phase","op":"verify","items":0,"total":null}""", s2);
    check (s2.last < 0, "unknown progress pulses");
    h.handle_line ("""{"ev":"item","name":"c","total":null}""", s2);
    check (has (s2, "start c 0"), "unknown size is 0");
    h.handle_line ("""{"ev":"fraction","value":0.25}""", s2);
    check ((s2.last - 0.25).abs () < 0.001, "fraction passed through");
    return finish ("helper-events");
}
