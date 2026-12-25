/* Moving the settings, cache and file types of solus-sm (0.2.0 and older) to sol-sm. */
using SolSM.App;
using SolSM.Test;

string root;

string in_root (string rest) { return Path.build_filename (root, rest); }

void write_file (string rest, string text) {
    DirUtils.create_with_parents (Path.get_dirname (in_root (rest)), 0700);
    try { FileUtils.set_contents (in_root (rest), text); } catch (Error e) { error ("%s", e.message); }
}

string content (string rest) {
    string s;
    try { FileUtils.get_contents (in_root (rest), out s); } catch (Error e) { return ""; }
    return s;
}

bool is_there (string rest) { return FileUtils.test (in_root (rest), FileTest.EXISTS); }

int main () {
    try { root = DirUtils.make_tmp ("sol-sm-folders-XXXXXX"); } catch (Error e) { error ("%s", e.message); }
    Environment.set_variable ("XDG_CONFIG_HOME", in_root ("config"), true);
    Environment.set_variable ("XDG_CACHE_HOME", in_root ("cache"), true);

    OldName.move ();
    check (!is_there ("config/sol-sm") && !is_there ("cache/sol-sm"), "first install: nothing is created");

    write_file ("config/solus-sm/settings.ini", "old settings");
    write_file ("cache/solus-sm/notified-updates", "keys");
    write_file ("cache/solus-sm/3rd-party/recipe", "recipe");
    write_file ("cache/sol-sm/updates.json", "new list");       // e.g. from a test run before the first start
    write_file ("cache/solus-sm/updates.json", "old list");
    OldName.move ();
    check (content ("config/sol-sm/settings.ini") == "old settings", "the settings are kept");
    check (!is_there ("config/solus-sm"), "the old settings folder is gone");
    check (content ("cache/sol-sm/notified-updates") == "keys" && content ("cache/sol-sm/3rd-party/recipe") == "recipe",
           "an existing new folder gets what it lacks");
    check (content ("cache/sol-sm/updates.json") == "new list", "and keeps what it has");

    write_file ("config/solus-sm/settings.ini", "stale");
    OldName.move ();
    check (content ("config/sol-sm/settings.ini") == "old settings", "newer settings are never replaced");

    write_file ("config/mimeapps.list", "[Default Applications]\napplication/vnd.flatpak=org.solus_sm.SoftwareManager.desktop\ntext/plain=org.example.Editor.desktop\n");
    OldName.move ();
    check (content ("config/mimeapps.list") == "[Default Applications]\napplication/vnd.flatpak=io.github.kubasama.SolSoftwareManager.desktop\ntext/plain=org.example.Editor.desktop\n",
           "file types that opened with the old app open with the new one, others stay");

    try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (root)); } catch (Error e) {}
    return finish ("old-name");
}
