/* AppStream parsing skips translations wherever xml:lang is set. */
using SolusSM;
using SolusSM.Test;

const string XML = """<?xml version="1.0" encoding="UTF-8"?>
<components version="0.14" origin="test">
  <component type="desktop-application">
    <id>org.kde.spectacle</id>
    <launchable type="desktop-id">org.kde.spectacle.desktop</launchable>
    <name>Spectacle</name>
    <name xml:lang="ar">لاقط الشاشة</name>
    <summary>Screenshot capture utility</summary>
    <summary xml:lang="az">Ekran şəkli</summary>
    <description>
      <p>Spectacle is a simple application for capturing desktop screenshots.</p>
      <p>Features:</p>
      <ul><li>Capture the entire desktop</li><li>Capture a rectangular region</li></ul>
    </description>
    <description xml:lang="ar">
      <p>لاقط الشاشة هو تطبيق</p>
      <ul><li>التقط كامل سطح المكتب</li></ul>
    </description>
    <description xml:lang="az"><p>Spectacle ekran şəkillərini çəkmək üçün sadə tətbiqdir.</p></description>
  </component>
  <component type="desktop-application">
    <id>org.old.style</id>
    <name>Old</name>
    <description>
      <p>English paragraph.</p>
      <p xml:lang="de">Deutscher Absatz.</p>
      <ul><li>One</li><li xml:lang="de">Eins</li></ul>
    </description>
  </component>
</components>
""";

int main () {
    try {
        string path;
        FileUtils.close (FileUtils.open_tmp ("appstream-XXXXXX.xml", out path));
        FileUtils.set_contents (path, XML);
        var apps = AppStream.parse (File.new_for_path (path), {});
        FileUtils.remove (path);
        check (apps.length == 2, "two components");
        var s = apps[0];
        check (s.name == "Spectacle" && s.summary == "Screenshot capture utility", "English name and summary");
        check (s.description == "Spectacle is a simple application for capturing desktop screenshots.\n\nFeatures:\n\n"
               + "• Capture the entire desktop\n• Capture a rectangular region", "translated <description> blocks skipped: " + s.description);
        check (s.launchable == "org.kde.spectacle.desktop" && apps[1].launchable == null, "desktop-id launchable");
        check (apps[1].description == "English paragraph.\n\n• One", "translated <p>/<li> skipped: " + apps[1].description);
    } catch (Error e) {
        check (false, "threw: " + e.message);
    }
    return finish ("appstream");
}
