#!/usr/bin/env python3
"""
sol-sm-helper on eopkg's real code. The other tests use a fake eopkg, which only does what
its author thought eopkg does; this one notices when that is wrong.

Makes small packages and repositories in a temporary folder and gives that folder to eopkg as the
system, so nothing outside it is read or changed. Skipped if there is no eopkg 6 to import.
SOL_SM_REAL_EOPKG: another Python that has it.
"""
import hashlib
import io
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import xml.etree.ElementTree as ET
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.join(HERE, "..", "helper", "sol-sm-helper")
PYTHON = os.environ.get("SOL_SM_REAL_EOPKG") or sys.executable
INDEX = "import sys, pisi, pisi.api, pisi.ui; pisi.api.index(['.'], output='eopkg-index.xml', skip_signing=True)"
failures = 0


def eopkg_version():
    p = subprocess.run([PYTHON, "-c", "import pisi, pisi.api; print(pisi.__version__)"], capture_output=True, text=True)
    return p.stdout.strip() if p.returncode == 0 else ""


version = eopkg_version()
if not version.startswith("6."):
    print(f"no eopkg 6 to import (found: {version or 'none'}), skipped")
    sys.exit(77)
print("eopkg", version)


def check(name, cond, detail=""):
    global failures
    print(("  ok   " if cond else "  FAIL ") + name + ("" if cond else f"   {detail}"))
    failures += not cond


def make_package(folder, name, release=1, needs=(), base=False, conflicts=(), replaces=()):
    """<name>-<release>.0, with one file. Its path."""
    os.makedirs(folder, exist_ok=True)
    path, content = f"usr/share/{name}/data", f"{name} {release}\n".encode()
    tar = io.BytesIO()
    with tarfile.open(fileobj=tar, mode="w:xz", format=tarfile.GNU_FORMAT) as t:
        info = tarfile.TarInfo(path)
        info.size, info.mode, info.uid, info.gid = len(content), 0o644, os.getuid(), os.getgid()
        t.addfile(info, io.BytesIO(content))

    def tags(outer, inner, names):
        return f"<{outer}>" + "".join(f"<{inner}>{n}</{inner}>" for n in names) + f"</{outer}>" if names else ""
    history = "".join(f'<Update release="{r}"><Date>2026-01-01</Date><Version>{r}.0</Version><Comment>x</Comment>'
                      "<Name>T</Name><Email>t@localhost</Email></Update>" for r in range(release, 0, -1))
    source = f"<Source><Name>{name}</Name><Packager><Name>T</Name><Email>t@localhost</Email></Packager></Source>"
    metadata = f"""<PISI>{source}<Package><Name>{name}</Name><Summary xml:lang="en">{name}</Summary>
        <Description xml:lang="en">{name}</Description><PartOf>{'system.base' if base else 'desktop'}</PartOf><License>MIT</License>
        {tags("RuntimeDependencies", "Dependency", needs)}{tags("Conflicts", "Package", conflicts)}{tags("Replaces", "Package", replaces)}
        <History>{history}</History><BuildHost>x</BuildHost><Distribution>Solus</Distribution>
        <DistributionRelease>1</DistributionRelease><Architecture>x86_64</Architecture><InstalledSize>{len(content)}</InstalledSize>
        <PackageFormat>1.2</PackageFormat>{source}</Package></PISI>"""
    files = f"""<Files><File><Path>{path}</Path><Type>data</Type><Size>{len(content)}</Size><Uid>{os.getuid()}</Uid>
        <Gid>{os.getgid()}</Gid><Mode>0644</Mode><Hash>{hashlib.sha1(content).hexdigest()}</Hash></File></Files>"""
    out = f"{folder}/{name}-{release}.0-{release}-1-x86_64.eopkg"
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("metadata.xml", metadata)
        z.writestr("files.xml", files)
        z.writestr("install.tar.xz", tar.getvalue())
    return out


def make_index(folder, retired=()):
    os.makedirs(folder, exist_ok=True)
    with open(folder + "/distribution.xml", "w") as f:
        f.write("<PISI><SourceName>Solus</SourceName><Description xml:lang='en'>x</Description><Version>1</Version>"
                "<Type>main</Type>" + ("<Obsoletes>" + "".join(f"<Package>{n}</Package>" for n in retired) + "</Obsoletes>"
                                       if retired else "") + "</PISI>")
    with open(folder + "/components.xml", "w") as f:
        f.write("<PISI><Components>" + "".join(
            f"<Component><Name>{c}</Name><LocalName xml:lang='en'>{c}</LocalName><Summary xml:lang='en'>x</Summary>"
            "<Description xml:lang='en'>x</Description><Group>g</Group><Maintainer><Name>T</Name><Email>t@localhost</Email>"
            "</Maintainer></Component>" for c in ("system.base", "desktop")) + "</Components></PISI>")
    subprocess.run([PYTHON, "-c", INDEX], cwd=folder, check=True, capture_output=True)


class System:
    """A folder as a system with base (libc, init), app and lib from its repository Solus."""
    def __init__(self):
        self.top = tempfile.mkdtemp(prefix="sol-sm-real-eopkg-")
        self.root, self.repo = self.top + "/root", self.top + "/repo"
        os.mkdir(self.root)
        self.publish(("libc", 1, True), ("init", 1, True), ("app", 1, False), ("lib", 1, False), update=False)
        os.makedirs(self.root + "/var/lib/eopkg/info")
        with open(self.root + "/var/lib/eopkg/info/repos", "w") as f:
            f.write(f"<REPOS><Repo><Name>Solus</Name><Url>{self.repo}/eopkg-index.xml</Url><Status>active</Status>"
                    "<Media>remote</Media></Repo></REPOS>\n")
        everything = ["app", "init", "lib", "libc"]
        ok = self.run({"install": everything, "expect": {"install": everything}})
        assert ok[-1]["ev"] == "done", ok[-3:]

    def __enter__(self):
        return self

    def __exit__(self, *_):
        shutil.rmtree(self.top)

    def publish(self, *packages, update=True, **more):
        for name, release, base in packages:
            path = make_package(self.repo, name, release, base=base, **more)
            # eopkg looks for older packages of a local repository in its cache only.
            cache = self.root + "/var/cache/eopkg/packages"
            os.makedirs(cache, exist_ok=True)
            shutil.copy(path, cache)
        make_index(self.repo)
        if update:
            self.run({"maintenance": ["update-repo"]})

    def run(self, request):
        p = subprocess.run([PYTHON, os.path.join(HERE, "real-eopkg-run.py"), HELPER], input=json.dumps(request),
                           capture_output=True, text=True, env=dict(os.environ, SANDBOX=self.root))
        events = [json.loads(line) for line in p.stdout.splitlines() if line.startswith("{")]
        return events or [{"ev": "nothing", "stderr": p.stderr[-800:]}]

    def installed(self):
        """{"app": 1, ...}"""
        names = (d.rsplit("-", 2) for d in os.listdir(self.root + "/var/lib/eopkg/package"))
        return {n[0]: int(n[2]) for n in names}

    def repos(self):
        root = ET.parse(self.root + "/var/lib/eopkg/info/repos").getroot()
        return [r.findtext("Name").strip() for r in root.findall("Repo")]

    def url(self, name):
        root = ET.parse(self.root + "/var/lib/eopkg/info/repos").getroot()
        return next(r.findtext("Url").strip() for r in root.findall("Repo") if r.findtext("Name").strip() == name)


def ends(events, ev, kind=None):
    return events[-1].get("ev") == ev and (kind is None or events[-1].get("kind") == kind)


ALL = {"app": 1, "init": 1, "lib": 1, "libc": 1}

print("checking installed packages")
with System() as s:
    s.publish(("libc", 2, True), ("init", 2, True), ("lib", 2, False))
    damaged = s.root + "/usr/share/app/data"
    with open(damaged, "w") as f:
        f.write("damaged")
    ev = s.run({"maintenance": ["verify"]})
    report = [e for e in ev if e["ev"] == "verify"]
    check("the damaged package is repaired", ends(ev, "done") and report and report[0]["repaired"] == ["app"]
          and open(damaged).read() == "app 1\n", ev[-3:])
    check("no update comes with it, not even to the base system", s.installed() == ALL, s.installed())

    print("updating")
    ev = s.run({"upgrade": ["lib"], "expect": {"upgrade": ["lib"]}})
    check("base updates that weren't shown stop it", ends(ev, "error", "unplanned")
          and sorted(ev[-1]["upgrade"]) == ["init", "libc"] and s.installed() == ALL, ev[-1])
    ev = s.run({"upgrade": ["init", "lib", "libc"], "expect": {"upgrade": ["init", "lib", "libc"]}})
    said = [e["msg"] for e in ev if e["ev"] == "log"]
    check("eopkg's columns become a plain list", "init lib libc" in said and not any("  " in m for m in said), said)
    check("all together they run", ends(ev, "done") and s.installed() == dict(ALL, init=2, lib=2, libc=2), (ev[-1], s.installed()))
    ev = s.run({"remove": ["libc"], "expect": {"remove": ["libc"]}})
    check("the base system isn't removed", ends(ev, "error", "unsure") and "libc" in s.installed(), ev[-1])

# Solus's opencv 5 (week 52, 2026): some parts retired, the others split differently, and apps that need them.
print("a library whose parts change")
with System() as s:
    old = {"flann": [], "features2d": ["flann"], "calib3d": ["features2d"], "cv": ["calib3d", "flann"], "krita": ["cv"]}
    for name, needs in old.items():
        s.publish((name, 1, False), needs=needs)
    assert ends(s.run({"install": list(old), "expect": {"install": list(old)}}), "done")
    for name in ("features2d", "calib3d"):
        os.remove(f"{s.repo}/{name}-1.0-1-1-x86_64.eopkg")
    for name, needs in {"flann": [], "features": ["flann"], "calib": ["features"], "cv": ["calib"]}.items():
        s.publish((name, 2, False), needs=needs, update=False)
    make_index(s.repo, retired=["features2d", "calib3d"])
    s.run({"maintenance": ["update-repo"]})
    was = s.installed()
    ev = s.run({"upgrade": ["cv", "flann"], "remove": ["flann"], "expect": {"install": ["calib", "features"],
                "upgrade": ["cv", "flann"], "remove": ["flann", "features2d", "calib3d", "cv", "krita"]}})
    check("removing what is also updated is refused, even if agreed to", ends(ev, "error", "invalid") and s.installed() == was, ev[-1])
    ev = s.run({"upgrade": ["cv", "flann"], "expect": {"install": ["calib", "features"], "upgrade": ["cv", "flann"],
                "remove": ["features2d", "calib3d"]}})
    check("only the retired parts go, the app stays", ends(ev, "done") and s.installed() == dict(
        ALL, flann=2, features=2, calib=2, cv=2, krita=1), (ev[-1], s.installed()))

print("a package on eopkg's blacklist")
with System() as s:
    s.publish(("lib", 2, False))
    os.makedirs(s.root + "/etc/eopkg")
    with open(s.root + "/etc/eopkg/blacklist", "w") as f:
        f.write("lib\n")
    ev = s.run({"upgrade": ["lib"], "expect": {"upgrade": ["lib"]}})
    check("skipping it isn't reported as success", ends(ev, "error", "eopkg") and "without updating lib" in ev[-1]["msg"], ev[-1])

print("package files")
with System() as s:
    s.publish(("needed", 1, False), ("libc", 2, True))
    mine = make_package(s.top + "/files", "mine", needs=["needed"])
    with open(mine, "rb") as f:
        item = [{"path": mine, "sha256": hashlib.sha256(f.read()).hexdigest()}]
    ev = s.run({"install_files": item, "expect": {"install": ["mine"]}})
    check("what it needs has to be shown, base updates too", ends(ev, "error", "unplanned") and ev[-1]["install"] == ["needed"]
          and ev[-1]["upgrade"] == ["libc"] and s.installed() == ALL, ev[-1])
    ev = s.run({"install_files": item, "expect": {"install": ["mine", "needed"], "upgrade": ["libc"]}})
    check("then it's installed", ends(ev, "done") and s.installed() == dict(ALL, mine=1, needed=1, libc=2), (ev[-1], s.installed()))
    for what, more in (("conflicts with", {"conflicts": ["lib"]}), ("replaces", {"replaces": ["lib"]})):
        other = make_package(s.top + "/files", "other", **more)
        with open(other, "rb") as f:
            item = [{"path": other, "sha256": hashlib.sha256(f.read()).hexdigest()}]
        ev = s.run({"install_files": item, "expect": {"install": ["other"]}})
        check(f"a package it {what} has to be shown", ends(ev, "error", "unplanned") and ev[-1]["remove"] == ["lib"]
              and "lib" in s.installed(), ev[-1])
    ev = s.run({"install_files": item, "expect": {"install": ["other"], "remove": ["lib"]}})
    check("then it's removed", ends(ev, "done") and "lib" not in s.installed() and "other" in s.installed(), ev[-1])

print("rolling back")
with System() as s:
    s.publish(("extra", 1, False), update=False)
    s.publish(("lib", 2, False), needs=["extra"])
    before = max(int(f.split("_")[0]) for f in os.listdir(s.root + "/var/lib/eopkg/history"))
    ev = s.run({"upgrade": ["lib"], "expect": {"install": ["extra"], "upgrade": ["lib"]}})
    check("updated", ends(ev, "done") and s.installed() == dict(ALL, lib=2, extra=1), ev[-1])
    ev = s.run({"takeback": before, "expect": {"remove": ["extra"]}})
    check("a downgrade that wasn't shown stops it", ends(ev, "error", "unplanned") and ev[-1]["upgrade"] == ["lib"]
          and s.installed()["lib"] == 2, ev[-1])
    # A configuration file eopkg saved with the update. It goes back to its full path, here one in the sandbox.
    conf = s.top + "/lib.conf"
    saved = f"{s.root}/var/lib/eopkg/history/{before + 1:03d}/lib{conf}"
    os.makedirs(os.path.dirname(saved))
    with open(saved, "w") as f:
        f.write("mine")
    ev = s.run({"takeback": before, "expect": {"install": ["lib"], "remove": ["extra"]}})
    check("a saved configuration file is put back", os.path.exists(conf) and open(conf).read() == "mine", ev[-1])
    check("then it runs", ends(ev, "done") and s.installed() == ALL, (ev[-1], s.installed()))

print("repositories")
with System() as s:
    for name in ("One", "Two"):
        make_package(f"{s.top}/{name}", name.lower() + "-app")
        make_index(f"{s.top}/{name}")
        ev = s.run({"repo": {"op": "add", "name": name, "url": f"{s.top}/{name}/eopkg-index.xml"}})
        check(f"{name} added", ends(ev, "done"), ev[-1])
    for name, at, order in (("Two", 0, ["Two", "Solus", "One"]), ("Two", 1, ["Solus", "Two", "One"]),
                            ("Solus", 2, ["Two", "One", "Solus"]), ("Solus", 0, ["Solus", "Two", "One"])):
        ev = s.run({"repo": {"op": "move", "name": name, "at": at}})
        check(f"{name} to {at}: {' '.join(order)}", ends(ev, "done") and s.repos() == order, (ev[-1], s.repos()))
    shutil.copytree(s.repo, s.top + "/mirror")
    ev = s.run({"repo": {"op": "edit", "name": "Solus", "url": s.top + "/mirror/eopkg-index.xml"}})
    check("a new address keeps the place", ends(ev, "done") and s.repos() == ["Solus", "Two", "One"]
          and s.url("Solus") == s.top + "/mirror/eopkg-index.xml", (ev[-1], s.repos()))
    ev = s.run({"repo": {"op": "edit", "name": "Solus", "url": s.top + "/nowhere/eopkg-index.xml"}})
    check("one that can't be read changes nothing", ends(ev, "error") and s.repos() == ["Solus", "Two", "One"]
          and s.url("Solus") == s.top + "/mirror/eopkg-index.xml", (ev[-1], s.url("Solus")))
    ev = s.run({"reinstall": ["app"], "expect": {"install": ["app"]}})
    check("and its packages are still found", ends(ev, "done"), ev[-1])
    ev = s.run({"repo": {"op": "add", "name": "Solus", "url": f"{s.top}/One/eopkg-index.xml"}})
    check("Solus can't be replaced by adding another", ends(ev, "error") and s.url("Solus").endswith("/mirror/eopkg-index.xml"), ev[-1])
    ev = s.run({"repo": {"op": "add", "name": "Bad", "url": s.top + "/nowhere/eopkg-index.xml"}})
    check("a repository that can't be read isn't kept", ends(ev, "error") and "Bad" not in s.repos(), (ev[-1], s.repos()))

print("\nOK" if failures == 0 else f"\nFAILURES: {failures}")
sys.exit(1 if failures else 0)
