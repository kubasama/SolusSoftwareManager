#!/usr/bin/env python3
"""Build a fake eopkg root that mirrors the real on-disk format.

usage: gen-fixture.py <outdir> [filler_packages]
filler_packages=15750 gives a ~70 MB index like the real Solus one.
"""
import os, sys

out = sys.argv[1]
filler = max(30, int(sys.argv[2]) if len(sys.argv) > 2 else 50)

def w(path, text):
    path = os.path.join(out, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)

# Deps point at filler packages so they resolve (filler count must be >= 30).
DEPS = "".join(f'                <Dependency releaseFrom="1">filler-pkg-{i}</Dependency>\n' for i in range(30))

def dep_xml(d, indent):
    if isinstance(d, tuple):
        return f'{indent}        <Dependency releaseFrom="{d[1]}">{d[0]}</Dependency>\n'
    return f"{indent}        <Dependency>{d}</Dependency>\n"

def pkg(name, version, release, summary, size=1000, indent="        ", repo=True, email="harvey@getsol.us",
        date="2026-11-24", extra_deps=(), with_filler_deps=True, security=False, restart=False):
    utype = ' type="security"' if security else ""
    ureq = (f"""{indent}            <Requires>
{indent}                <Action package="{name}">systemRestart</Action>
{indent}            </Requires>
""" if restart else "")
    extra = (f"""{indent}    <PackageSize>{size}</PackageSize>
{indent}    <PackageHash>f7c77e84396363aaf19e63fbdf9947c008149712</PackageHash>
{indent}    <PackageURI>{name[0]}/{name}/{name}-{version}-{release}-1-x86_64.eopkg</PackageURI>
""" if repo else "")
    return f"""{indent}<Package>
{indent}    <Name>{name}</Name>
{indent}    <Summary xml:lang="en"><![CDATA[{summary}]]></Summary>
{indent}    <Summary xml:lang="pl"><![CDATA[Polski opis]]></Summary>
{indent}    <Description xml:lang="en"><![CDATA[Long description of {name}.]]></Description>
{indent}    <PartOf>network.web.browser</PartOf>
{indent}    <License>GPL-2.0-or-later</License>
{indent}    <License>MPL-2.0</License>
{indent}    <RuntimeDependencies>
{DEPS if with_filler_deps else ""}{"".join(dep_xml(d, indent) for d in extra_deps)}{indent}        <Dependency>filler-pkg-0</Dependency>
{indent}    </RuntimeDependencies>
{indent}    <History>
{indent}        <Update release="{release}"{utype}>
{ureq}{indent}            <Date>{date}</Date>
{indent}            <Version>{version}</Version>
{indent}            <Comment><![CDATA[Packaging update]]></Comment>
{indent}            <Name><![CDATA[Troy Harvey]]></Name>
{indent}            <Email>{email}</Email>
{indent}        </Update>
{indent}        <Update release="{release - 1}">
{indent}            <Date>2026-11-01</Date>
{indent}            <Version>old</Version>
{indent}        </Update>
{indent}    </History>
{indent}    <BuildHost>solus</BuildHost>
{indent}    <Distribution>Solus</Distribution>
{indent}    <DistributionRelease>1</DistributionRelease>
{indent}    <Architecture>x86_64</Architecture>
{indent}    <InstalledSize>303503899</InstalledSize>
{extra}{indent}    <PackageFormat>1.2</PackageFormat>
{indent}    <Source>
{indent}        <Name>src-{name}</Name>
{indent}        <Homepage>https://example.org/{name}</Homepage>
{indent}        <Packager>
{indent}            <Name>{"Joshua Strobl" if "strobl" in email else "Troy Harvey"}</Name>
{indent}            <Email>{email}</Email>
{indent}        </Packager>
{indent}    </Source>
{indent}</Package>
"""

# Exactly the user's repos file.
w("var/lib/eopkg/info/repos", """<REPOS>




<Repo>
        <Name>Solus</Name>
        <Url>https://cdn.getsol.us/repo/polaris/eopkg-index.xml.xz</Url>
        <Status>active</Status>
        <Media>remote</Media>
    </Repo>
</REPOS>
""")

repo_pkgs = [
    ("firefox", "161.0", 437, "Firefox web browser", 96639202),
    ("firefox-dbginfo", "161.0", 437, "Debug symbols for firefox", 5),
    ("linux-current", "6.20.1", 300, "Linux kernel (current)", 120000000),
    ("brave", "1.100.59", 310, "Brave browser", 1),
    ("glava", "1.6.3", 5, "OpenGL audio visualizer", 1),
    ("gimp", "3.2.0", 90, "GNU Image Manipulation Program", 1),
    ("nvidia-glx-driver", "590.1", 50, "NVIDIA graphics driver", 1),
    ("python-eopkg", "3.11.0", 30, "Legacy eopkg, builds Third Party apps", 2000),
    ("game", "0.27", 20, "A game", 1000),
    ("game-data", "0.27", 20, "Data for the game", 5000),
]
# Flags from the index: firefox's update is a security fix, the driver asks for a restart.
REPO_FLAGS = {"firefox": {"security": True}, "nvidia-glx-driver": {"restart": True}}
with open(os.path.join(out, "idx.tmp"), "w") as f:
    f.write("""    <PISI>
        <Distribution>
            <SourceName>Solus</SourceName>
            <Description><![CDATA[Solus Repository]]></Description>
            <Obsoletes>
                <Package>pcre</Package>
                <Package>oldlib</Package>
            </Obsoletes>
        </Distribution>
""")
    REPO_EXTRA = {"firefox": [("filler-pkg-2", 2)], "newapp": ["newlib", ("filler-pkg-1", 1)]}
    for n, v, r, s, sz in repo_pkgs:
        f.write(pkg(n, v, r, s, sz, extra_deps=REPO_EXTRA.get(n, ()), **REPO_FLAGS.get(n, {})))
    f.write(pkg("newapp", "2.0", 4, "A new application", 5000, extra_deps=REPO_EXTRA["newapp"], with_filler_deps=False))
    f.write(pkg("newlib", "1.5", 2, "Library newapp needs", 700, with_filler_deps=False))
    # oldlib's new name, and a base package that isn't installed. glava's release 6 isn't meant.
    f.write(pkg("oldlib-ng", "2.0", 4, "Library Solus renamed", 300, with_filler_deps=False, extra_deps=["oldlib-part"])
            .replace("<PartOf>", '<Replaces><Package>oldlib</Package></Replaces><PartOf>'))
    f.write(pkg("oldlib-part", "1.0", 1, "Part of the library", 300, with_filler_deps=False))
    f.write(pkg("other-glava", "2.0", 1, "Replaces old releases of glava", 300, with_filler_deps=False)
            .replace("<PartOf>", '<Replaces><Package releaseTo="5">glava</Package></Replaces><PartOf>'))
    f.write(pkg("base-extra", "1.0", 1, "New in the base system", 200, with_filler_deps=False)
            .replace("network.web.browser", "system.base"))
    for i in range(filler):
        rel = 2 if i == 2 else 1
        f.write(pkg(f"filler-pkg-{i}", "1.0", rel, f"Filler package number {i}", with_filler_deps=False))
    f.write("    </PISI>\n")
os.makedirs(os.path.join(out, "var/lib/eopkg/index/Solus"), exist_ok=True)
os.replace(os.path.join(out, "idx.tmp"), os.path.join(out, "var/lib/eopkg/index/Solus/eopkg-index.xml"))

# Installed db.
installed = [
    ("firefox", "160.0.1", 436, "Firefox web browser"),          # update available
    ("linux-current", "6.20.0", 299, "Linux kernel (current)"),  # update + reboot
    ("brave", "1.100.59", 310, "Brave browser"),                 # up to date
    ("nvidia-glx-driver", "580.9", 49, "NVIDIA graphics driver"),  # update, index says restart
    ("glava", "1.6.3", 6, "OpenGL audio visualizer"),            # self-built, newer than repo
    ("gimp", "3.2.0-mine", 90, "GIMP (my build)"),               # same release, other version
    ("my-budgie-tool", "0.1", 1, "Self-made tool"),              # not in any repo
    ("google-chrome-stable", "156.0.8078.79", 425, "Chrome"),   # 3rd-party, recipe has 426
    ("spotify", "1.3.8.620", 103, "Spotify"),                    # 3rd-party, up to date
    ("flash-player-npapi", "32.0.0.403", 48, "Flash"),           # local, 2020, broken dep -> stale
    ("oldlib", "1.0", 3, "Library Solus retired"),               # on the <Obsoletes> list
    ("oldlib-part", "1.0", 1, "Only oldlib needs it now, and oldlib-ng later"),
    ("libchain", "1.0", 1, "Library something local needs"),     # remove -> takes appchain too
    ("appchain", "1.0", 1, "Depends on libchain"),
    ("game", "0.27", 20, "A game"),                               # remove -> game-data unneeded
    ("game-data", "0.27", 20, "Data for the game"),               # auto-installed, only game needs it
]
for i in range(30):                                               # deps of everything, installed
    installed.append((f"filler-pkg-{i}", "1.0", 1, f"Filler package number {i}"))
DATES = {"flash-player-npapi": "07-14-2020"}
EXTRA = {"flash-player-npapi": ["libgone"], "appchain": ["libchain"], "game": ["game-data"], "oldlib": ["oldlib-part"]}
EMAIL = {"flash-player-npapi": "joshua@stroblindustries.com", "oldlib": "someone@getsol.us"}
TP = {"google-chrome-stable": ("network/web/browser/google-chrome-stable", "158.0.8127.36", 426),
      "spotify": ("multimedia/music/spotify", "1.3.8.620", 103),
      "slack-desktop": ("network/im/slack-desktop", "4.47.69", 60)}           # not installed: Browse only
for n, (path, v, r) in TP.items():
    w(f"3rd-party/{path}/pspec.xml", f"""<?xml version="1.0" ?>
<!DOCTYPE PISI SYSTEM "https://getsol.us/standard/pisi-spec.dtd">
<PISI>
    <Source>
        <Name>{n}</Name>
        <Summary>{n} summary</Summary>
        <Description>{n} description.</Description>
        <Homepage>https://example.com/{n}</Homepage>
        <License>Distributable</License>
        <Archive sha1sum="x" type="binary">https://example.com/{n}.deb</Archive>
        <BuildDependencies><Dependency>{"newlib" if n == "slack-desktop" else "filler-pkg-0"}</Dependency></BuildDependencies>
    </Source>
    <Package>
        <Name>{n}</Name>
        <RuntimeDependencies><Dependency releaseFrom="1">filler-pkg-1</Dependency></RuntimeDependencies>
    </Package>
    <History>
        <Update release="{r}">
            <Date>11-20-2026</Date>
            <Version>{v}</Version>
            <Name>Someone</Name>
            <Email>someone@example.com</Email>
        </Update>
        <Update release="{r-1}">
            <Date>11-01-2026</Date>
            <Version>older</Version>
        </Update>
    </History>
</PISI>
""")
    w(f"3rd-party/{path}/actions.py", "")
for n, v, r, s in installed:
    w(f"var/lib/eopkg/package/{n}-{v}-{r}/metadata.xml",
      "<PISI>\n    <Source>\n        <Name>top-level-source</Name>\n    </Source>\n"
      + pkg(n, v, r, s, repo=False, indent="    ", email=EMAIL.get(n, "owner@local"),
            date=DATES.get(n, "2026-11-24"), extra_deps=EXTRA.get(n, ()),
            with_filler_deps=not n.startswith("filler-")) + "</PISI>\n")
    w(f"var/lib/eopkg/package/{n}-{v}-{r}/files.xml", "<Files/>\n")
# A self-made package with menu entries: a hidden one, then the app's.
w("var/lib/eopkg/package/my-budgie-tool-0.1-1/files.xml", """<Files>
    <File><Path>usr/share/applications/my.Tool.Autostart.desktop</Path><Type>data</Type></File>
    <File><Path>usr/share/applications/my.Tool.desktop</Path><Type>data</Type></File>
</Files>
""")
w("usr/share/applications/my.Tool.Autostart.desktop", "[Desktop Entry]\nName=Hidden\nIcon=wrong\nNoDisplay=true\n")
# In the repo but not in the catalog: found by name. Hidden, so an icon but no Open button.
w("usr/share/applications/game.desktop", "[Desktop Entry]\nName=Game\nIcon=game-icon\nNoDisplay=true\n")
w("usr/share/applications/my.Tool.desktop", "[Desktop Entry]\nName=My Tool\nIcon=my-tool\n")

w("var/lib/eopkg/info/autoinstalled", "brave\ngame-data\noldlib-part\n")

# Solus-style AppStream catalog (/usr/share/swcatalog): a desktop entry for
# firefox with a cached icon and two local screenshots (file:// URLs).
import gzip, struct, zlib
def png(path, w, h, rgb):
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    def chunk(t, d):
        c = t + d
        return struct.pack(">I", len(d)) + c + struct.pack(">I", zlib.crc32(c) & 0xffffffff)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
cat = os.path.join(out, "usr/share/swcatalog")
png(os.path.join(cat, "icons/solus-1/64x64/firefox_firefox.png"), 64, 64, (230, 110, 30))
png(os.path.join(out, "shots/ff1.png"), 900, 520, (60, 90, 160))
png(os.path.join(out, "shots/ff2.png"), 900, 520, (40, 140, 90))
shots = os.path.abspath(os.path.join(out, "shots"))
xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<components version="0.16" origin="solus-1">
  <component type="desktop-application">
    <id>org.mozilla.firefox</id>
    <pkgname>firefox</pkgname>
    <name>Firefox</name>
    <summary>Web Browser</summary>
    <developer><name>Mozilla</name></developer>
    <description><p>Firefox is a fast, private web browser.</p><ul><li>Tabs</li><li>Extensions</li></ul></description>
    <icon type="cached" width="64" height="64">firefox_firefox.png</icon>
    <url type="homepage">https://www.mozilla.org/firefox/</url>
    <screenshots>
      <screenshot type="default"><caption>Browsing</caption>
        <image type="source" width="1800" height="1040">file://{shots}/ff1.png</image>
        <image type="thumbnail" width="752" height="434">file://{shots}/ff1.png</image></screenshot>
      <screenshot><caption>Private window</caption><image type="source">file://{shots}/ff2.png</image></screenshot>
    </screenshots>
  </component>
</components>
"""
os.makedirs(os.path.join(cat, "xml"), exist_ok=True)
with gzip.open(os.path.join(cat, "xml/solus-1.xml.gz"), "wt") as f:
    f.write(xml)
# Package cache: sparse files, so a "big" cache costs no disk.
for n, size in (("firefox-160.0.1-436-1-x86_64.eopkg", 96_000_000), ("linux-current-6.20.0-299-1-x86_64.eopkg", 120_000_000),
                ("old-thing-1.0-1-1-x86_64.eopkg", 2_400_000_000)):
    path = os.path.join(out, "var/cache/eopkg/packages", n)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.truncate(size)
# History: one file per operation, like /var/lib/eopkg/history.
#   998 snapshot (first, can't go before it), 999 upgrade firefox+mesalib,
#   1000 install figlet (new), 1001 repo change (no packages), 1002 upgrade firefox again.
#   Numbers cross 999 like on a long-lived system, where `ls` sorts 1000 before 997.
def hist(n, kind, date, time, pkgs, extra=""):
    body = ""
    for name, op, b, a in pkgs:
        body += f'\n    <Package operation="{op}">\n      <Name>{name}</Name>'
        if b: body += f'\n      <Before version="{b[0]}" release="{b[1]}"/>'
        if a: body += f'\n      <After version="{a[0]}" release="{a[1]}" build=""/>'
        body += "\n    </Package>"
    path = os.path.join(out, "var/lib/eopkg/history", f"{n:03d}_{kind}.xml")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(f'<PISI>\n  <Operation type="{kind}" date="{date}" time="{time}">{body}{extra}\n  </Operation>\n</PISI>\n')
hist(998, "snapshot", "2026-10-01", "09:00", [("firefox", "snapshot", None, ("158.0", "430"))])
hist(999, "upgrade", "2026-11-14", "20:15", [("firefox", "upgrade", ("158.0", "430"), ("159.0", "433")),
                                           ("mesalib", "upgrade", ("25.2.0", "200"), ("25.3.0", "201"))])
hist(1000, "install", "2026-11-20", "18:02", [("figlet", "install", None, ("2.2.5", "8"))])
hist(1001, "repoupdate", "2026-11-21", "08:00", [], "\n    <Repo><Operation>add</Operation><Name>Local</Name></Repo>")
hist(1002, "upgrade", "2026-11-28", "02:10", [("firefox", "upgrade", ("159.0", "433"), ("160.0.1", "436"))])
# The cache has firefox 159.0-433 (needed to undo 005) but not 158.0-430.
open(os.path.join(out, "var/cache/eopkg/packages", "firefox-159.0-433-1-x86_64.eopkg"), "wb").close()
os.makedirs(os.path.join(out, "var/lock/subsys"), exist_ok=True)
open(os.path.join(out, "var/lock/subsys/pisi"), "w").close()
size = os.path.getsize(os.path.join(out, "var/lib/eopkg/index/Solus/eopkg-index.xml"))
print(f"fixture at {out}: index {size/1e6:.1f} MB, {len(repo_pkgs)+filler} repo packages")
