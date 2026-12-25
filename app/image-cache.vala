/*
 * Images from the web (store icons, screenshots), kept in ~/.cache/sol-sm.
 * Each folder has a size limit: past it, the images not used for the longest
 * time are deleted.
 */
namespace SolSM.App.Images {

    /* One kind of image: its folder, how much of it is kept, and the largest file accepted. */
    public class Folder {
        public string name;
        public int64 keep;
        public int64 largest;
        /* Downloads since the last clean-up. */
        internal int added = 0;

        public Folder (string name, int64 keep, int64 largest) {
            this.name = name;
            this.keep = keep;
            this.largest = largest;
        }

        public string path () {
            return Path.build_filename (Environment.get_user_cache_dir (), "sol-sm", name);
        }
    }

    private const int64 MB = 1024 * 1024;
    private const int CLEAN_EVERY = 200;          // downloads
    private const int64 DAY = 24 * 3600;
    private const int64 RETRY_AFTER = 5 * 60;     // seconds until a failed address is tried again

    private Folder? icons_folder = null;
    private Folder? screenshots_folder = null;

    public unowned Folder icons () {
        if (icons_folder == null) icons_folder = new Folder ("icons", 20 * MB, 2 * MB);
        return icons_folder;
    }

    public unowned Folder screenshots () {
        if (screenshots_folder == null) screenshots_folder = new Folder ("screenshots", 100 * MB, 20 * MB);
        return screenshots_folder;
    }

    /* Whoever waits for a download that is already running. */
    private class Waiting {
        public SourceFunc resume;
        public Waiting (owned SourceFunc resume) { this.resume = (owned) resume; }
    }

    private HashTable<string, GenericArray<Waiting>>? running = null;
    private HashTable<string, int64?>? failed = null;

    /* The file for url, downloaded first if it isn't there. It is missing if that failed. */
    public async string fetch (string url, Folder folder) {
        var path = Path.build_filename (folder.path (), Checksum.compute_for_string (ChecksumType.SHA1, url));
        Posix.Stat st;
        if (Posix.stat (path, out st) == 0) {
            // The clean-up goes by the time of last use. A day is close enough.
            if (now () - (int64) st.st_mtime > DAY) {
                try {
                    File.new_for_path (path).set_attribute_uint64 (FileAttribute.TIME_MODIFIED, (uint64) now (),
                                                                   FileQueryInfoFlags.NONE);
                } catch (Error e) { }   // read-only: it just counts as older
            }
            return path;
        }
        if (running == null) {
            running = new HashTable<string, GenericArray<Waiting>> (str_hash, str_equal);
            failed = new HashTable<string, int64?> (str_hash, str_equal);
        }
        var last = failed.lookup (path);
        if (last != null && now () - last < RETRY_AFTER) return path;

        var others = running.lookup (path);
        if (others != null) {
            others.add (new Waiting (fetch.callback));
            yield;
            return path;
        }
        others = new GenericArray<Waiting> ();
        running.insert (path, others);
        DirUtils.create_with_parents (folder.path (), 0755);
        if (yield Web.download (url, path, folder.largest)) {
            failed.remove (path);
            if (++folder.added >= CLEAN_EVERY) {
                folder.added = 0;
                clean_up.begin (folder);
            }
        } else {
            failed.insert (path, now ());
        }
        running.remove (path);
        foreach (var w in others) Idle.add ((owned) w.resume);
        return path;
    }

    private int64 now () {
        return get_real_time () / 1000000;
    }

    private class Kept {
        public string path;
        public int64 size;
        public int64 used;
    }

    /* Both folders, a while after the start. */
    public void clean_up_later () {
        Timeout.add_seconds (15, () => {
            clean_up.begin (icons ());
            clean_up.begin (screenshots ());
            return Source.REMOVE;
        });
    }

    /* Deletes what an interrupted download left, and the least recently used files over the limit. */
    public async void clean_up (Folder folder) {
        try {
            yield Async.exec (() => clean (folder.path (), folder.keep));
        } catch (Error e) {
            debug ("image clean-up: %s", e.message);
        }
    }

    private void clean (string dir_path, int64 keep) throws Error {
        if (!FileUtils.test (dir_path, FileTest.IS_DIR)) return;
        var files = new GenericArray<Kept> ();
        int64 total = 0;
        var dir = Dir.open (dir_path);
        string? name;
        while ((name = dir.read_name ()) != null) {
            var path = Path.build_filename (dir_path, name);
            Posix.Stat st;
            if (Posix.lstat (path, out st) != 0 || !Posix.S_ISREG (st.st_mode)) continue;
            if ("." in name) {   // .part, and .gio of older versions
                if (now () - (int64) st.st_mtime > 3600) FileUtils.remove (path);
                continue;
            }
            var f = new Kept ();
            f.path = path;
            f.size = (int64) st.st_size;
            f.used = (int64) st.st_mtime;
            total += f.size;
            files.add (f);
        }
        if (total <= keep) return;
        files.sort ((a, b) => a.used < b.used ? -1 : (a.used > b.used ? 1 : 0));
        // Some room, so this doesn't happen again right away.
        foreach (var f in files) {
            if (total <= keep / 4 * 3) break;
            if (FileUtils.remove (f.path) == 0) total -= f.size;
        }
    }
}
