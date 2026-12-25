/* Downloads for things that are nice to have: icons, screenshots, news. With GIO, or curl where GIO can't. */
namespace SolSM.Web {

    /*
     * Saves url as path and returns whether it worked. The file appears only when
     * it is whole; nothing is left behind otherwise. Empty files and files of more
     * than `largest` bytes count as failed.
     */
    public async bool download (string url, string path, int64 largest, Cancellable? c = null, string accept = "*/*") {
        var part = path + ".part";
        bool ok = false;
        var stop = new Cancellable ();
        ulong outer = c != null ? c.connect (() => stop.cancel ()) : 0;
        try {
            yield File.new_for_uri (url).copy_async (File.new_for_path (part), FileCopyFlags.OVERWRITE, Priority.LOW, stop,
                (done, total) => { if (done > largest || total > largest) stop.cancel (); });
            ok = true;
        } catch (Error e) {
            debug ("%s: %s, trying curl", url, e.message);
        }
        if (!ok && !stop.is_cancelled () && (url.has_prefix ("https://") || url.has_prefix ("http://"))) {
            try {
                var r = yield Command.run ({ "curl", "-sfL", "--proto", "=http,https", "--max-time", "20",
                    "--max-filesize", largest.to_string (), "-H", "Accept: " + accept, "-o", part, "--", url }, null, stop);
                ok = r.status == 0;
            } catch (Error e) {
                debug ("%s: %s", url, e.message);
            }
        }
        if (c != null) c.disconnect (outer);
        if (ok) {
            try {
                int64 size = File.new_for_path (part).query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size ();
                if (size > 0 && size <= largest && FileUtils.rename (part, path) == 0) return true;
            } catch (Error e) { }
        }
        FileUtils.remove (part);
        return false;
    }
}
