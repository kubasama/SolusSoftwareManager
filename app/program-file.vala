/*
 * The program's own file. An update of the app, by itself or by eopkg in a
 * terminal, replaces it while the old program keeps running.
 */
namespace SolSM.App {
    public class ProgramFile : Object {
        private string path = "";
        private string first = "";

        /* path: another file, for tests. */
        public ProgramFile (string? path = null) {
            try {
                this.path = path ?? FileUtils.read_link ("/proc/self/exe");
            } catch (FileError e) {
                debug ("own program file: %s", e.message);
            }
            first = stamp ();
        }

        /* Identifies the file that is there now, "" if there is none. */
        private string stamp () {
            if (path == "") return "";
            try {
                var i = File.new_for_path (path).query_info ("unix::device,unix::inode,time::modified,time::modified-usec",
                                                             FileQueryInfoFlags.NONE);
                return "%u:%s:%s.%u".printf (i.get_attribute_uint32 ("unix::device"),
                    i.get_attribute_uint64 ("unix::inode").to_string (),
                    i.get_attribute_uint64 ("time::modified").to_string (),
                    i.get_attribute_uint32 ("time::modified-usec"));
            } catch (Error e) {
                return "";
            }
        }

        /* Another version is installed than the one running. False while the file is missing. */
        public bool replaced () {
            var now = stamp ();
            return first != "" && now != "" && now != first;
        }

        /*
         * Turns this process into the program that is installed now. Returns only if that fails.
         * bus: closed first, or the new program would find its name taken by this one.
         */
        public void run_installed (string[] args, DBusConnection? bus) {
            if (bus != null) {
                bus.exit_on_close = false;
                try { bus.close_sync (); } catch (Error e) { debug ("closing the bus: %s", e.message); }
            }
            string[] argv = { path };
            foreach (var a in args) argv += a;
            Posix.execv (path, argv);
            warning ("couldn't start %s again: %s", path, strerror (errno));
        }
    }
}
