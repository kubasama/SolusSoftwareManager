#!/usr/bin/python3
"""
Builds a small Ubuntu-like system for the tests, as a plain user: an archive with the four
components and the updates and security pockets, a PPA, a dpkg status file and an apt
configuration that points at them. Nothing here touches the real system's apt.

  gen-fixture.py DIR      writes DIR/apt.conf and runs `apt-get update` against it

Package files are never downloaded in the tests, so the archive has indexes only.
"""
import hashlib
import os
import shutil
import subprocess
import sys

CODENAME = "noble"


def stanza(name, version, section="utils", desc="A test package", depends=None, essential=False, extra=""):
    s = "Package: %s\nVersion: %s\nArchitecture: amd64\nSection: %s\nMaintainer: Fixture <fixture@example.org>\n" % (name, version, section)
    s += "Installed-Size: 100\n"
    if depends:
        s += "Depends: %s\n" % depends
    if essential:
        s += "Essential: yes\n"
    s += extra
    s += "Filename: pool/%s_%s_amd64.deb\nSize: 2048\nSHA256: %s\nDescription: %s\n\n" % (
        name, version, hashlib.sha256((name + version).encode()).hexdigest(), desc)
    return s


# (pocket, component) -> packages
ARCHIVE = {
    ("", "main"): [stanza("base-files-fx", "1.0", "admin", "Base files"),
                   stanza("old-lib", "1.0", "libs", "A library", extra="")],
    ("", "universe"): [stanza("universe-tool", "2.0", "universe/utils", "A community tool", depends="base-files-fx"),
                       stanza("fakebrowser", "1:1snap1", "universe/web", "Transitional package - fakebrowser -> fakebrowser snap",
                              extra=""),
                       stanza("fakebrowser-locale-de", "1:1snap1", "universe/web", "Transitional package - fakebrowser-locale-de -> fakebrowser snap")],
    ("", "restricted"): [stanza("restricted-driver", "5.0", "restricted/libs", "A proprietary driver")],
    ("", "multiverse"): [stanza("multiverse-codec", "3.0", "multiverse/video", "A codec with patent issues")],
    ("-security", "main"): [stanza("old-lib", "1.1", "libs", "A library")],
}
PPA = [stanza("ppa-app", "1.1", "utils", "An app from a PPA"),
       stanza("universe-tool", "2.1~ppa1", "utils", "The community tool, newer, from a PPA", depends="base-files-fx")]

# dpkg status: what is installed
STATUS = [
    ("base-files-fx", "1.0", ""),
    ("old-lib", "1.0", ""),
    ("ppa-app", "1.0", ""),
    ("local-tool", "1.0", ""),
    ("essential-fx", "1.0", "Essential: yes\n"),
]


def write_repo(root, suite, comp_pkgs, origin, label):
    comps = sorted({c for c in comp_pkgs})
    lines = ""
    for comp, pkgs in comp_pkgs.items():
        d = os.path.join(root, "dists", suite, comp, "binary-amd64")
        os.makedirs(d, exist_ok=True)
        data = "".join(pkgs).encode()
        with open(os.path.join(d, "Packages"), "wb") as f:
            f.write(data)
        lines += " %s %d %s/binary-amd64/Packages\n" % (hashlib.sha256(data).hexdigest(), len(data), comp)
    with open(os.path.join(root, "dists", suite, "Release"), "w") as f:
        f.write("Origin: %s\nLabel: %s\nSuite: %s\nCodename: %s\nDate: Mon, 01 Jan 2024 00:00:00 UTC\n"
                "Architectures: amd64\nComponents: %s\nSHA256:\n%s" % (origin, label, suite, CODENAME, " ".join(comps), lines))


def main(out):
    out = os.path.abspath(out)
    shutil.rmtree(out, ignore_errors=True)
    for d in ("lists/partial", "cache/archives/partial", "state", "sources.d", "prefs.d"):
        os.makedirs(os.path.join(out, d))

    archive = os.path.join(out, "repo-ubuntu")
    for suite, pocket in ((CODENAME, ""), (CODENAME + "-security", "-security")):
        comps = {c: [] for c in ("main", "universe", "restricted", "multiverse")}
        for (p, comp), pkgs in ARCHIVE.items():
            if p == pocket:
                comps[comp] += pkgs
        comps = {c: v for c, v in comps.items() if v or pocket == ""}
        write_repo(archive, suite, comps, "Ubuntu", "Ubuntu")
    ppa = os.path.join(out, "repo-ppa")
    write_repo(ppa, CODENAME, {"main": PPA}, "LP-PPA-fixtureowner-fixtureppa", "Fixture PPA")

    with open(os.path.join(out, "sources.d", "ubuntu.sources"), "w") as f:
        f.write("Types: deb\nURIs: file://%s\nSuites: %s %s-security\nComponents: main universe restricted multiverse\nTrusted: yes\n"
                % (archive, CODENAME, CODENAME))
    with open(os.path.join(out, "sources.d", "fixture-ppa.sources"), "w") as f:
        f.write("Types: deb\nURIs: file://%s\nSuites: %s\nComponents: main\nTrusted: yes\n" % (ppa, CODENAME))

    with open(os.path.join(out, "status"), "w") as f:
        for name, ver, extra in STATUS:
            f.write("Package: %s\nStatus: install ok installed\nInstalled-Size: 100\nMaintainer: Fixture <f@example.org>\n"
                    "Architecture: amd64\nVersion: %s\n%sDescription: Installed %s\n\n" % (name, ver, extra, name))
    with open(os.path.join(out, "os-release"), "w") as f:
        f.write('ID=ubuntu\nNAME="Ubuntu"\nVERSION_ID="24.04"\nVERSION_CODENAME=%s\n' % CODENAME)
    open(os.path.join(out, "reboot-required.pkgs"), "w").close()

    conf = {
        "Dir::Etc::sourcelist": "/dev/null",
        "Dir::Etc::sourceparts": out + "/sources.d",
        "Dir::Etc::preferences": "/dev/null",
        "Dir::Etc::preferencesparts": out + "/prefs.d",
        "Dir::State": out + "/state",
        "Dir::State::lists": out + "/lists",
        "Dir::State::status": out + "/status",
        "Dir::Cache": out + "/cache",
        "APT::Architecture": "amd64",
        "APT::Architectures": "amd64",
        "Acquire::Languages": "none",
        "APT::Get::List-Cleanup": "0",
    }
    with open(os.path.join(out, "apt.conf"), "w") as f:
        for k, v in conf.items():
            f.write('%s "%s";\n' % (k, v))

    env = dict(os.environ, APT_CONFIG=os.path.join(out, "apt.conf"))
    r = subprocess.run(["apt-get", "update"], env=env, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        sys.exit(1)
    print(out)


if __name__ == "__main__":
    if os.geteuid() == 0:
        sys.stderr.write("the fixture is for a normal user: the helpers ignore test hooks as root\n")
        sys.exit(77)
    main(sys.argv[1])
