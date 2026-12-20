#!/usr/bin/python3
"""
The root helper, attacked as an unprivileged user in --pretend mode (nothing is changed).

  test-helper.py FIXTURE_DIR gen-fixture.py ubuntu-sm-helper ubuntu-sm-query
"""
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys

if os.geteuid() == 0:
    print("skipped: the helpers ignore test hooks as root, so this needs a normal user")
    sys.exit(77)

fixture, gen, helper, query = sys.argv[1:5]
subprocess.run([sys.executable, gen, fixture], check=True, capture_output=True)
BASE_ENV = {"PATH": os.environ["PATH"], "SM_APT_CONFIG": fixture + "/apt.conf"}
failures = 0


def check(ok, what):
    global failures
    if not ok:
        failures += 1
        print("  FAIL:", what)


def run(request, extra_env=None, args=("--pretend",), raw=None):
    env = dict(BASE_ENV, **(extra_env or {}))
    p = subprocess.run([helper, *args], input=raw if raw is not None else json.dumps(request),
                       env=env, capture_output=True, text=True)
    events = [json.loads(l) for l in p.stdout.splitlines() if l.startswith("{")]
    return p.returncode, events


def last(events, ev):
    return next((e for e in reversed(events) if e["ev"] == ev), None)


APPROVED = {"install": ["multiverse-codec"], "upgrade": [], "remove": []}
GOOD = {"install": ["multiverse-codec"], "expect": APPROVED}

# ---- the environment is replaced, not filtered --------------------------------------------------
hostile = {"WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0", "XDG_RUNTIME_DIR": "/run/user/1000", "XAUTHORITY": "/x",
           "PYTHONPATH": "/tmp/evil", "APT_CONFIG": "/tmp/evil.conf", "LD_PRELOAD": "/tmp/e.so", "LANG": "$(id)",
           "DEBIAN_FRONTEND": "gnome", "SSH_AUTH_SOCK": "/tmp/agent", "DBUS_SESSION_BUS_ADDRESS": "unix:path=/x"}
code, ev = run(GOOD, hostile)
names = last(ev, "env")["names"] if last(ev, "env") else []
check(code == 0, "a good request works with a hostile environment")
for bad in ("WAYLAND_DISPLAY", "DISPLAY", "XDG_RUNTIME_DIR", "XAUTHORITY", "PYTHONPATH", "APT_CONFIG", "LD_PRELOAD",
            "SSH_AUTH_SOCK", "DBUS_SESSION_BUS_ADDRESS"):
    check(bad not in names, "%s is not passed on" % bad)
check({"DEBIAN_FRONTEND", "PATH", "HOME"} <= set(names), "the fixed variables are set")

# ---- the plan the user approved ---------------------------------------------------------------------
code, ev = run(GOOD)
check(code == 0 and last(ev, "done") is not None, "approved plan: done")
check(last(ev, "plan") == {"ev": "plan", "install": ["multiverse-codec"], "upgrade": [], "remove": []}, "approved plan: reported as is")

for what, expect in (("an extra package", {"install": ["multiverse-codec", "restricted-driver"], "upgrade": [], "remove": []}),
                     ("a missing package", {"install": [], "upgrade": [], "remove": []}),
                     ("a removal", {"install": ["multiverse-codec"], "upgrade": [], "remove": ["local-tool"]})):
    code, ev = run({"install": ["multiverse-codec"], "expect": expect})
    e = last(ev, "error")
    check(code == 1 and e is not None and e["kind"] == "plan_changed", "stale plan (%s) is refused" % what)
    check(last(ev, "plan") is None and last(ev, "done") is None, "stale plan (%s): nothing was reported as done" % what)

# a new install must not be reported as an upgrade as well
code, ev = run({"install": ["universe-tool"], "expect": {"install": ["universe-tool"], "upgrade": [], "remove": []}})
check(code == 0, "a new install is not also an upgrade")

# ---- names and keys -------------------------------------------------------------------------------------
for name in ("foo; rm -rf /", "--allow-unauthenticated", "Foo", "a", "$(id)", "../../etc/passwd", "foo bar", "foo\nbar", "", "-x",
             "pkg:amd64:i386", "x" * 300 + "!"):
    code, ev = run({"install": [name], "expect": {"install": [], "upgrade": [], "remove": []}})
    e = last(ev, "error")
    check(code == 2 and e and e["kind"] == "bad_request", "name %r is refused" % name)
code, ev = run({"install": ["libfoo:amd64"], "expect": {"install": [], "upgrade": [], "remove": []}})
check(last(ev, "error")["kind"] != "bad_request", "a name with an architecture is a name")

for what, req in (("an unknown key", {**GOOD, "cmd": "x"}),
                  ("an install with no approved plan", {"install": ["multiverse-codec"]}),
                  ("nothing to do", {"install": [], "expect": {"install": [], "upgrade": [], "remove": []}}),
                  ("maintenance with installs", {"maintenance": ["update"], "install": ["vim"]}),
                  ("another maintenance", {"maintenance": ["upgrade"]}),
                  ("a list that is too long", {"install": ["pkg-%d" % i for i in range(2500)], "expect": {"install": [], "upgrade": [], "remove": []}}),
                  ("not an object", [1, 2])):
    code, ev = run(req)
    e = last(ev, "error")
    check(code == 2 and e and e["kind"] == "bad_request", "%s is refused" % what)
for what, raw in (("garbage", "not json"), ("empty", ""), ("a huge request", " " * (2 << 20))):
    code, ev = run(None, raw=raw)
    check(code == 2 and last(ev, "error")["kind"] == "bad_request", "%s is refused" % what)
code, ev = run(None, args=("--pretend", "--install", "vim"), raw="{}")
check(code == 2, "nothing is read from the command line")

# ---- root ----------------------------------------------------------------------------------------------------
code, ev = run({"maintenance": ["update"]}, args=())
e = last(ev, "error")
check(code == 3 and e and e["kind"] == "not_root", "a change without root is refused")

# ---- the classification helpers ----------------------------------------------------------------------------
loader = importlib.machinery.SourceFileLoader("ubuntu_sm_query", query)
spec = importlib.util.spec_from_loader("ubuntu_sm_query", loader)
q = importlib.util.module_from_spec(spec)
loader.exec_module(q)
for filename, ppa in (
        ("ppa.launchpadcontent.net_ubuntubudgie_backports_ubuntu_dists_noble_main_binary-amd64_Packages.lz4", "ubuntubudgie/backports"),
        ("ppa.launchpad.net_a-b_c-d_ubuntu_dists_noble_main_binary-amd64_Packages", "a-b/c-d"),
        ("proxy.lan_3142_ppa.launchpadcontent.net_my-owner_my-ppa_ubuntu_dists_noble_Release", "my-owner/my-ppa"),
        ("archive.ubuntu.com_ubuntu_dists_noble_main_binary-amd64_Packages.lz4", None),
        ("ppa.launchpadcontent.net_onlyowner", None)):
    check(q.ppa_from_index_file(filename) == ppa, "PPA from %s: %r" % (filename[:40], q.ppa_from_index_file(filename)))
for uri, ppa in (("https://ppa.launchpadcontent.net/ubuntubudgie/backports/ubuntu/", "ubuntubudgie/backports"),
                 ("http://ppa.launchpad.net/a-b/c.d/ubuntu", "a-b/c.d"),
                 ("http://proxy.lan:3142/ppa.launchpadcontent.net/o/n/ubuntu", "o/n"),
                 ("http://archive.ubuntu.com/ubuntu/", None), ("file:///srv/repo", None),
                 ("https://ppa.launchpadcontent.net/onlyowner", None)):
    check(q.ppa_from_uri(uri) == ppa, "PPA from %s: %r" % (uri, q.ppa_from_uri(uri)))
check(q.pocket_of("noble", "noble") == "release" and q.pocket_of("noble-updates", "noble") == "updates"
      and q.pocket_of("noble-security", "noble") == "security", "pockets")

print("ubuntu helper: %s" % ("OK" if failures == 0 else "%d failure(s)" % failures))
sys.exit(0 if failures == 0 else 1)
