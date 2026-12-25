#!/bin/sh
# Builds a throwaway Flatpak user installation in $1 (used as HOME): an empty
# local repo added as remote "testhub", plus an AppStream catalog where
# libflatpak looks for it. Enough to test loading, search, sources and
# maintenance without network or real apps.
set -e
H="$1"; rm -rf "$H"; mkdir -p "$H"
export HOME="$H" XDG_DATA_HOME="$H/.local/share" FLATPAK_USER_DIR="$H/.local/share/flatpak"
ostree init --repo="$H/repo" --mode=archive >/dev/null
flatpak build-update-repo "$H/repo" >/dev/null
mkdir -p "$FLATPAK_USER_DIR"
[ -d "$FLATPAK_USER_DIR/repo" ] || ostree init --repo="$FLATPAK_USER_DIR/repo" --mode=bare-user-only >/dev/null
# Remotes are written with ostree directly: on a desktop, `flatpak remote-add`
# for a system installation goes through flatpak's system helper (D-Bus,
# polkit), which ignores FLATPAK_SYSTEM_DIR ("Remote testhub not found").
add_remote() {
  ostree remote add --repo="$1/repo" --no-gpg-verify --set=xa.title="Test Hub" testhub "file://$H/repo" >/dev/null
}
add_remote "$FLATPAK_USER_DIR"
ARCH=$(flatpak --default-arch)
AS="$FLATPAK_USER_DIR/appstream/testhub/$ARCH/active"
mkdir -p "$AS/icons/64x64"
cat > "$AS/appstream.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<components version="0.14" origin="testhub" media_baseurl="https://dl.example.org/media">
  <component type="desktop-application">
    <id>org.gimp.GIMP</id>
    <name>GNU Image Manipulation Program</name>
    <name xml:lang="pl">Program do obróbki obrazów</name>
    <summary>Create images and edit photographs</summary>
    <description><p>GIMP is an image editor.</p><ul><li>Layers</li><li>Filters</li></ul></description>
    <icon type="cached" height="64" width="64">org.gimp.GIMP.png</icon>
    <bundle type="flatpak">app/org.gimp.GIMP/$ARCH/stable</bundle>
    <url type="homepage">https://www.gimp.org/</url>
    <project_license>GPL-3.0-or-later</project_license>
    <releases><release version="3.2.0" timestamp="1760000000"/><release version="3.0.6"/></releases>
    <screenshots>
      <screenshot type="default"><caption>Editing</caption>
        <image type="source">org/gimp/GIMP/abc/screenshots/image-1_orig.png</image>
        <image type="thumbnail" width="752" height="423">org/gimp/GIMP/abc/screenshots/image-1_752x423@1.png</image>
      </screenshot>
    </screenshots>
  </component>
  <component type="desktop-application">
    <id>com.spotify.Client</id>
    <name>Spotify</name>
    <summary>Online music streaming service</summary>
    <bundle type="flatpak">app/com.spotify.Client/$ARCH/stable</bundle>
    <releases><release version="1.3.8"/></releases>
  </component>
  <component type="runtime">
    <id>org.freedesktop.Platform</id>
    <name>Freedesktop Platform</name>
    <summary>Runtime</summary>
  </component>
</components>
XML
gzip -f "$AS/appstream.xml"

# Same remote in the system installation too (like flathub configured for
# both), so search must still return each app once.
export FLATPAK_SYSTEM_DIR="$H/system"
# Newer flatpak (1.18) doesn't create the repo of a fresh installation dir.
mkdir -p "$FLATPAK_SYSTEM_DIR"
[ -d "$FLATPAK_SYSTEM_DIR/repo" ] || ostree init --repo="$FLATPAK_SYSTEM_DIR/repo" --mode=bare-user-only >/dev/null
add_remote "$FLATPAK_SYSTEM_DIR"
SAS="$FLATPAK_SYSTEM_DIR/appstream/testhub/$ARCH/active"
mkdir -p "$SAS"
cp "$AS/appstream.xml.gz" "$SAS/"
echo "fixture in $H"

# A .flatpakrepo file for the "add a source" test (same local repo, new name).
cat > "$H/extra.flatpakrepo" <<REPO
[Flatpak Repo]
Title=Extra Hub
Url=file://$H/repo
REPO

# A .flatpak bundle, like the ones projects attach to their releases. Its
# runtime (org.test.Platform) is in testhub; the app itself comes from a
# repo that no installation knows yet, so installing it adds that remote.
B="$H/bundle-src"
mkdir -p "$B/runtime/files/bin" "$B/app/files/bin"
mkdir -p "$B/runtime/usr/bin"   # build-export wants files/; a runtime is exported from usr/
cat > "$B/runtime/metadata" <<META
[Runtime]
name=org.test.Platform
runtime=org.test.Platform/$ARCH/1
sdk=org.test.Platform/$ARCH/1
META
flatpak build-export --runtime "$H/repo" "$B/runtime" 1 >/dev/null 2>&1
flatpak build-update-repo "$H/repo" >/dev/null
cat > "$B/app/metadata" <<META
[Application]
name=org.test.Hello
runtime=org.test.Platform/$ARCH/1
command=hello
META
printf '#!/bin/sh\necho hello\n' > "$B/app/files/bin/hello"
chmod +x "$B/app/files/bin/hello"
# Composed AppStream data, as flatpak-builder makes it; build-update-repo
# puts it in the repo's appstream branch and build-bundle into the bundle.
mkdir -p "$B/app/files/share/app-info/xmls"
cat > "$B/app/files/share/app-info/xmls/org.test.Hello.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<components version="0.14" origin="flatpak">
  <component type="desktop-application">
    <id>org.test.Hello</id>
    <name>Hello Test</name>
    <summary>Says hello</summary>
    <description><p>A test app from a bundle.</p></description>
    <bundle type="flatpak">app/org.test.Hello/$ARCH/stable</bundle>
    <releases><release version="0.4.0"/></releases>
  </component>
</components>
XML
gzip -f "$B/app/files/share/app-info/xmls/org.test.Hello.xml"
flatpak build-finish --command=hello "$B/app" >/dev/null 2>&1
ostree init --repo="$H/hello-repo" --mode=archive >/dev/null
flatpak build-export "$H/hello-repo" "$B/app" stable >/dev/null 2>&1
flatpak build-update-repo "$H/hello-repo" >/dev/null
flatpak build-bundle --repo-url="file://$H/hello-repo" "$H/hello-repo" "$H/hello.flatpak" org.test.Hello stable
# A .flatpakref for the same app (what "Install" buttons on websites download).
cat > "$H/hello.flatpakref" <<REF
[Flatpak Ref]
Name=org.test.Hello
Branch=stable
Title=Hello Test
Url=file://$H/hello-repo
IsRuntime=false
RuntimeRepo=file://$H/more.flatpakrepo
REF
cat > "$H/more.flatpakrepo" <<REPO
[Flatpak Repo]
Title=More
Url=file://$H/more-repo
REPO
