/* Noticing that the running program was replaced by an update. */
using SolSM.App;
using SolSM.Test;

int main () {
    try {
        var dir = DirUtils.make_tmp ("sol-sm-program-XXXXXX");
        var path = Path.build_filename (dir, "program");
        FileUtils.set_contents (path, "old");
        var p = new ProgramFile (path);
        check (!p.replaced (), "the same file");
        FileUtils.rename (path, path + ".old");
        check (!p.replaced (), "missing in the middle of an update");
        FileUtils.set_contents (path, "new");
        check (p.replaced (), "another file in its place");
        check (!(new ProgramFile (path)).replaced (), "the new program is up to date");
        check (!(new ProgramFile ()).replaced (), "this test itself");
        FileUtils.remove (path);
        FileUtils.remove (path + ".old");
        DirUtils.remove (dir);
    } catch (Error e) { check (false, e.message); }
    return finish ("program-file");
}
