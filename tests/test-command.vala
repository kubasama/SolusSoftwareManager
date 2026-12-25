/* Running programs (Command) with and without a log. */
using SolSM;
using SolSM.Test;

class Sink : Object, ProgressSink {
    public string[] lines = {};
    public void set_phase (Phase p) {}
    public void set_progress (double f) {}
    public void set_current_item (string? s) {}
    public void log_line (string l) { lines += l; }
}

async void run_all () {
    try {
        var r = yield Command.run ({ "sh", "-c", "echo out; echo err >&2; exit 3" });
        check (r.status == 3 && r.output == "out\n", "exit code and stdout only: " + r.output);
        var sink = new Sink ();
        r = yield Command.run ({ "sh", "-c", "printf '10%%\\r20%%\\n'; echo err >&2; echo" }, sink);
        check (r.status == 0 && string.joinv ("|", sink.lines) == "10%|20%|err", "log: " + string.joinv ("|", sink.lines));
        r = yield Command.run ({ "sh", "-c", "echo $LC_ALL" }, null, null, "C.UTF-8");
        check (r.output == "C.UTF-8\n", "locale");
        r = yield Command.run ({ "sh", "-c", "kill -9 $$" });
        check (r.status == -1, "ended by a signal");
    } catch (Error e) {
        check (false, e.message);
    }
    try {
        yield Command.run ({ "/nonexistent/program" });
        check (false, "a missing program throws");
    } catch (Error e) {
        check (true, "a missing program throws");
    }
}

int main () {
    var loop = new MainLoop ();
    run_all.begin (() => loop.quit ());
    loop.run ();
    return finish ("command");
}
