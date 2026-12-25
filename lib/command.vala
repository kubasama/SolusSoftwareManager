/* Running another program: its output line by line, or all at once. */
namespace SolSM {

    public class CommandResult {
        /* The exit code, -1 if a signal ended it. */
        public int status = -1;
        /* What it printed: with a sink stdout and stderr, without one only stdout. */
        public string output = "";
    }

    namespace Command {

        /*
         * Runs argv, without a shell. With a sink every line goes to the log as
         * it comes, also those a program redraws with "\r". locale is LC_ALL for
         * the program, for output that is parsed. Throws only if it can't start.
         */
        public async CommandResult run (string[] argv_in, ProgressSink? sink = null, Cancellable? c = null,
                                        string? locale = null) throws Error {
            string[] argv = argv_in;   // async methods don't copy array parameters
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE
                | (sink != null ? SubprocessFlags.STDERR_MERGE : SubprocessFlags.STDERR_SILENCE));
            if (locale != null) launcher.setenv ("LC_ALL", locale, true);
            var proc = Compat.launcher_spawnv (launcher, argv);
            var res = new CommandResult ();
            if (sink == null) {
                string? all;
                yield proc.communicate_utf8_async (null, c, out all, null);
                res.output = all ?? "";
            } else {
                var lines = new DataInputStream (proc.get_stdout_pipe ());
                var all = new StringBuilder ();
                string? line;
                while ((line = yield lines.read_line_utf8_async (Priority.DEFAULT, c)) != null) {
                    foreach (var part in line.split ("\r")) {
                        var t = part.strip ();
                        if (t != "") sink.log_line (t);
                    }
                    all.append (line).append_c ('\n');
                }
                yield proc.wait_async (c);
                res.output = all.str;
            }
            if (proc.get_if_exited ()) res.status = proc.get_exit_status ();
            return res;
        }
    }
}
