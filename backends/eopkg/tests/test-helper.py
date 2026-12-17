#!/usr/bin/env python3
"""Tests for helper/solus-sm-helper against tests/fake-pisi."""
import json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.join(HERE, "..", "helper", "solus-sm-helper")
TRUST = os.path.join(HERE, "..", "helper", "solus-sm-trust")
FAKE = os.path.join(HERE, "fake-pisi")   # eopkg 6: work_phase + typed events
failures = 0


FAKE_EOPKG_PY = os.path.join(HERE, "fake-eopkg-py")

# The helper ignores its test switches as root, so as root (containers, CI)
# the helper runs as nobody.
AS_ROOT = os.geteuid() == 0
NOBODY = 65534


def drop_root():
    os.setgroups([])
    os.setgid(NOBODY)
    os.setuid(NOBODY)


def shared_tmpdir():
    d = tempfile.mkdtemp()
    if AS_ROOT:
        os.chmod(d, 0o777)
    return d


def run(req, *flags, locked=False, env_extra=None, program=None):
    log = tempfile.NamedTemporaryFile(delete=False, suffix=".log").name
    if AS_ROOT:
        os.chmod(log, 0o666)
    env = dict(os.environ, PYTHONPATH=FAKE, SOLUS_SM_HELPER_TEST="1", FAKE_PISI_LOG=log,
               SOLUS_SM_EOPKG_PY=FAKE_EOPKG_PY)
    env.update(env_extra or {})
    if locked:
        env["FAKE_PISI_LOCKED"] = "1"
    if program is None:
        # Repository and Third Party requests go through solus-sm-trust, like the app sends them.
        program = TRUST if isinstance(req, dict) and any(k in req for k in ("repo", "third_party", "install_files")) else HELPER
    p = subprocess.run([sys.executable, program, *flags],
                       input=req if isinstance(req, str) else json.dumps(req),
                       capture_output=True, text=True, env=env,
                       preexec_fn=drop_root if AS_ROOT else None)
    events = []
    for line in p.stdout.splitlines():
        try:
            events.append(json.loads(line))
        except ValueError:
            events.append({"ev": "CORRUPT", "line": line})
    calls = [json.loads(l) for l in open(log)] if os.path.exists(log) else []
    os.unlink(log)
    return p.returncode, events, calls, p.stderr


def check(name, cond, detail=""):
    global failures
    print(("  ok   " if cond else "  FAIL ") + name + ("" if cond else f"   {detail}"))
    if not cond:
        failures += 1


print("validation")
for bad, why in [
    ("not json", "not JSON"),
    ({}, "empty"),
    ({"install": ["ok", "bad name; rm -rf /"]}, "shell chars"),
    ({"install": ["../etc"]}, "path"),
    ({"upgrade": "firefox"}, "not a list"),
    ({"third_party": ["network/web/browser/google-chrome-stable"]}, "third_party not objects"),
    ({"third_party": [{"name": "x", "pspec": "https://evil.example/getsolus/3rd-party/a/pspec.xml"}]}, "recipe from elsewhere"),
    ({"third_party": [{"name": "x", "pspec": "https://raw.githubusercontent.com/getsolus/3rd-party/master/../../x/pspec.xml"}]}, "recipe dot-dot"),
    ({"third_party": [{"name": "x", "pspec": "https://raw.githubusercontent.com/getsolus/3rd-party/master/a/actions.py"}]}, "not a pspec"),
    ({"third_party": [{"name": "x; sh", "pspec": "https://raw.githubusercontent.com/getsolus/3rd-party/master/a/x/pspec.xml"}]}, "bad 3rd-party name"),
    ({"maintenance": ["rm -rf"]}, "unknown maintenance"),
    ({"takeback": "12"}, "takeback type"),
    ({"takeback": True}, "takeback bool"),
    ({"exec": ["sh"]}, "unknown key"),
]:
    rc, ev, calls, _ = run(bad)
    check(f"rejects {why}", rc != 0 and ev and ev[-1]["ev"] == "error" and ev[-1]["kind"] == "invalid"
          and not calls, ev)

print("pretend")
req = {"maintenance": ["update-repo", "delete-cache"], "remove": ["flash-player-npapi"],
       "upgrade": ["firefox", "linux-current"]}
rc, ev, calls, _ = run(req, "--pretend")
steps = [e["step"] for e in ev if e["ev"] == "pretend"]
check("pretend touches nothing", rc == 0 and not calls, calls)
check("step order", steps == ["update-repo", "remove", "upgrade", "delete-cache"], steps)
for e in ev:
    if e["ev"] == "pretend":
        print("       ", e["call"])

print("real path")
rc, ev, calls, stderr = run({"upgrade": ["firefox", "gimp"], "remove": ["oldlib"]})
check("exit 0 + done", rc == 0 and ev and ev[-1] == {"ev": "done", "ok": True}, (ev[-3:], stderr[-500:]))
check("no corrupt lines on stdout", not any(e["ev"] == "CORRUPT" for e in ev),
      [e for e in ev if e["ev"] == "CORRUPT"][:2])
check("stray print went to stderr", "stray print" in stderr)
check("api calls", calls == [["remove", [["oldlib"]]], ["upgrade", [["firefox", "gimp"]]]], calls)
phases = [e["op"] for e in ev if e["ev"] == "phase"]
check("phases remove -> download -> upgrade", phases[:3] == ["remove", "download", "upgrade"], phases)
up_items = []
cur = None
for e in ev:
    if e["ev"] == "phase": cur = e["op"]
    if e["ev"] == "item" and cur == "download": up_items.append((e["name"], bool(e.get("total"))))
# once, plus at most once more when the fetcher reports the size
names = sorted({n for n, _ in up_items})
check("each download item announced once", names == ["firefox", "gimp"] and
      all(sum(1 for m, sized in up_items if m == n and not sized) <= 1 for n in names) and
      all(sum(1 for m, sized in up_items if m == n and sized) <= 1 for n in names), up_items)
done = [e["name"] for e in ev if e["ev"] == "item_done"]
check("item_done for every package", {"oldlib", "firefox", "gimp"} <= set(done), done)
has_progress = any(e["ev"] in ("progress", "fraction") for e in ev)
check("progress reported", has_progress)
fr = [e["value"] for e in ev if e["ev"] == "fraction"]
check("fractions within 0..1", all(0.0 <= v <= 1.0 for v in fr), fr)
logs = [e["msg"] for e in ev if e["ev"] == "log"]
check("ansi stripped", "Updating databases..." in logs, logs)

print("lock")
rc, ev, calls, _ = run({"install": ["gimp"]}, locked=True)
check("locked -> kind=locked", rc != 0 and ev[-1]["ev"] == "error" and ev[-1]["kind"] == "locked", ev[-1:])

print("refresh-only")
rc, ev, calls, _ = run("ignored, stdin is not read", "--refresh-only")
check("only update_repos, stdin ignored", rc == 0 and [c[0] for c in calls] == ["update_repos"], calls)
REFRESH = os.path.join(HERE, "..", "helper", "solus-sm-refresh")
p = subprocess.run([sys.executable, REFRESH, "--anything"], capture_output=True, text=True)
check("solus-sm-refresh rejects arguments", p.returncode == 2)

print("maintenance + takeback")
rc, ev, calls, _ = run({"maintenance": ["remove-orphans", "delete-cache"], "takeback": 2840})
check("calls", [c[0] for c in calls] == ["takeback", "remove_orphans", "delete_cache"], calls)

print("repair commands")
rc, ev, calls, _ = run({"maintenance": ["rebuild-db"]})
check("rebuild-db calls the API", rc == 0 and [c[0] for c in calls] == ["rebuild_db"], calls)
tools = shared_tmpdir()
for name, rc_ in (("usysconf", 0), ("clr-boot-manager", 3)):
    path = os.path.join(tools, name)
    with open(path, "w") as f:
        f.write(f"#!/bin/sh\necho \"{name} $*\"\nexit {rc_}\n")
    os.chmod(path, 0o755)
rc, ev, calls, _ = run({"maintenance": ["system-triggers"]}, env_extra={"SOLUS_SM_TOOL_DIR": tools})
logs = [e["msg"] for e in ev if e.get("ev") == "log"]
check("usysconf run -f, output in the log", rc == 0 and "usysconf run -f" in logs and ev[-1]["ev"] == "done", ev)
rc, ev, calls, _ = run({"maintenance": ["boot-update"]}, env_extra={"SOLUS_SM_TOOL_DIR": tools})
check("a failing tool is an error", rc != 0 and ev[-1]["ev"] == "error" and "exit code 3" in ev[-1]["msg"], ev[-1:])
rc, ev, calls, _ = run({"maintenance": ["boot-update"]}, env_extra={"SOLUS_SM_TOOL_DIR": "/nonexistent"})
check("a missing tool is an error", rc != 0 and "not installed" in ev[-1]["msg"], ev[-1:])
rc, ev, calls, _ = run({"maintenance": ["system-triggers", "boot-update"]}, "--pretend")
check("pretend shows the commands", [e["call"] for e in ev if e["ev"] == "pretend"]
      == ["/usr/bin/usysconf run -f", "/usr/bin/clr-boot-manager update"], ev)

print("third party (eopkg.py bi)")
CHROME = "https://raw.githubusercontent.com/getsolus/3rd-party/master/network/web/browser/google-chrome-stable/pspec.xml"
SPOTIFY = "https://raw.githubusercontent.com/getsolus/3rd-party/master/multimedia/music/spotify/pspec.xml"
build_root = shared_tmpdir()
os.mkdir(os.path.join(build_root, "spotify-1.0-1"))
os.mkdir(os.path.join(build_root, "other-2.0-3"))
rc, ev, calls, err = run({"third_party": [{"name": "google-chrome-stable", "pspec": CHROME},
                                          {"name": "spotify", "pspec": SPOTIFY}], "upgrade": ["firefox"]},
                         env_extra={"SOLUS_SM_BUILD_ROOT": build_root})
check("eopkg.py's build directory removed, nothing else", sorted(os.listdir(build_root)) == ["other-2.0-3"],
      os.listdir(build_root))
check("builds then installs", rc == 0 and [c[0] for c in calls] == ["upgrade", "install"], (calls, ev[-2:], err[-300:]))
check("installed as reinstall (eopkg skips files of installed packages otherwise)",
      len(calls) > 1 and calls[1][1][1] is True, calls)
logs_all = [e["msg"] for e in ev if e["ev"] == "log"]
check("build chatter filtered", not any(l.startswith(("DEBUG:", "./")) for l in logs_all), logs_all)
built = calls[1][1][0] if len(calls) > 1 else []
check("installs exactly what was built (no dbginfo)",
      [os.path.basename(f) for f in built] == ["google-chrome-stable-1.0-1-1-x86_64.eopkg", "spotify-1.0-1-1-x86_64.eopkg"], built)
check("temporary build dir removed", built and not os.path.exists(os.path.dirname(os.path.dirname(built[0]))), built)
logs = [e["msg"] for e in ev if e["ev"] == "log"]
check("eopkg.py output in the log", any("fake eopkg.py bi --ignore-safety -y " + CHROME in l for l in logs), logs)
fetches = [(e["file"], e["percent"]) for e in ev if e["ev"] == "fetch"]
check("download progress as fetch events, once per percent",
      [f for f in fetches if f[0] == "google-chrome-stable.deb"][:4] == [("google-chrome-stable.deb", p) for p in (0, 12, 50, 100)], fetches)
check("past 100% is sent as unknown", ("pspec.xml", 99) in fetches and ("pspec.xml", -1) in fetches, fetches)
check("download percentages kept out of the log", not any("%" in l and ".deb" in l for l in logs), logs)
check("the finished download is logged once", logs.count("Downloaded google-chrome-stable.deb") == 1, logs)
check("a CRLF line is an ordinary line", "a CRLF line" in logs, logs)
labels = [e["msg"] for e in ev if e["ev"] == "label"]
check("after the download the item is the app again", "google-chrome-stable" in labels, labels)
check("build phase with one row per app", [e["op"] for e in ev if e["ev"] == "phase"][-2:-1] == ["build"] or
      "build" in [e["op"] for e in ev if e["ev"] == "phase"], ev)
rc, ev, calls, err = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, env_extra={"FAKE_PISI_PARALLEL": "1"})
check("eopkg 6 worker processes don't start a second helper (solus-sm-trust)",
      rc == 0 and ev and ev[-1] == {"ev": "done", "ok": True} and not any(e.get("kind") == "invalid" for e in ev)
      and "request is not JSON" not in err, (ev[-3:], err[-300:]))
rc, ev, calls, err = run({"install": ["firefox"]}, env_extra={"FAKE_PISI_PARALLEL": "1"})
check("eopkg 6 worker processes don't start a second helper (solus-sm-helper)",
      rc == 0 and ev and ev[-1] == {"ev": "done", "ok": True} and "request is not JSON" not in err, (ev[-3:], err[-300:]))
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, env_extra={"FAKE_PISI_IGNORE_FILES": "1"})
check("built but not installed -> error, not success", rc != 0 and ev[-1]["ev"] == "error"
      and "did not install" in ev[-1].get("msg", ""), ev[-1:])
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, env_extra={"FAKE_EOPKG_PY_FAIL": "1"})
check("failed build -> error, nothing installed", rc != 0 and ev[-1]["ev"] == "error" and not calls, (ev[-1:], calls))
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]},
                       env_extra={"SOLUS_SM_EOPKG_PY": "/nonexistent/eopkg.py"})
check("no python-eopkg -> clear error", rc != 0 and "python-eopkg" in ev[-1].get("msg", ""), ev[-1:])
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, "--pretend")
check("pretend shows the build command", any(e.get("call", "").endswith("bi --ignore-safety " + SPOTIFY) for e in ev), ev)

print("package files")
files_dir = shared_tmpdir()
pkg_file = os.path.join(files_dir, "hello-1.0-1-1-x86_64.eopkg")
open(pkg_file, "w").close()
os.symlink("/etc/passwd", os.path.join(files_dir, "link.eopkg"))
for bad, why in [
    ({"install_files": "x.eopkg"}, "not a list"),
    ({"install_files": ["hello-1.0-1-1-x86_64.eopkg"]}, "relative path"),
    ({"install_files": [os.path.join(files_dir, "missing.eopkg")]}, "missing file"),
    ({"install_files": [files_dir]}, "directory"),
    ({"install_files": ["/etc/passwd"]}, "not an .eopkg"),
    ({"install_files": [os.path.join(files_dir, "link.eopkg")]}, "symlink to something else"),
]:
    rc, ev, calls, _ = run(bad)
    check("rejects " + why, rc != 0 and ev and ev[-1]["ev"] == "error" and not calls, ev[-1:])
rc, ev, _, _ = run({"install_files": [pkg_file]}, program=HELPER)
check("package files need solus-sm-trust", rc != 0 and "solus-sm-trust" in ev[-1].get("msg", ""), ev[-1:])
rc, ev, calls, err = run({"install_files": [pkg_file], "install": ["firefox"]})
check("installs the file as reinstall, after repo packages",
      rc == 0 and calls == [["install", [["firefox"], False]], ["install", [[pkg_file], True]]], (calls, err[-300:]))
check("step shows the file name", any(e["ev"] == "step" and e.get("packages") == [os.path.basename(pkg_file)] for e in ev), ev)

print("verify")
rc, ev, calls, _ = run({"maintenance": ["verify"]}, env_extra={"FAKE_PISI_BROKEN": "glibc,google-chrome-stable,mesalib"})
rep = [e for e in ev if e["ev"] == "verify"]
check("report", rc == 0 and rep and rep[0]["checked"] == 5 and rep[0]["broken"] == ["glibc", "google-chrome-stable", "mesalib"], rep)
check("only same-release repo packages reinstalled", rep and rep[0]["repaired"] == ["glibc"]
      and rep[0]["skipped"] == ["google-chrome-stable", "mesalib"], rep)
check("reinstall call", [c for c in calls if c[0] == "install"] == [["install", [["glibc"], True]]], calls)
check("progress reaches 1", [e["value"] for e in ev if e["ev"] == "fraction"][-1:] == [1.0], ev)
rc, ev, calls, _ = run({"maintenance": ["verify"]})
rep = [e for e in ev if e["ev"] == "verify"]
check("healthy system: nothing reinstalled", rc == 0 and rep and rep[0]["broken"] == [] and
      not [c for c in calls if c[0] == "install"], (rep, calls))

print("configure step and clean text")
rc, ev, calls, _ = run({"remove": ["oldpkg"], "upgrade": ["firefox"]})
ops = [e["op"] for e in ev if e["ev"] == "phase"]
check("system triggers shown once, at the end", ops.count("configure") == 1 and ops[-1] == "configure", ops)
labels = [e["msg"] for e in ev if e["ev"] == "label"]
check("each trigger becomes the current label", "Updating icon theme cache: hicolor" in labels
      and "Updating desktop database" in labels, labels)
check("trigger count", [e["done"] for e in ev if e["ev"] == "count"][-1:] == [2], ev)
rc, ev, calls, _ = run({"upgrade": ["firefox"]}, env_extra={"FAKE_PISI_OBSOLETE": "1"})
ops = [e["op"] for e in ev if e["ev"] == "phase"]
check("eopkg 6 upgrade (remove obsoletes, then install): one configuring step, last",
      ops == ["remove", "download", "upgrade", "configure"], ops)
check("usysconf ran once", [e["done"] for e in ev if e["ev"] == "count"] == [1, 2], ev)
rc, ev, calls, _ = run({"maintenance": ["update-repo"]})
check("eopkg 6's repoupdate is sent as update-repo", "update-repo" in [e["op"] for e in ev if e["ev"] == "phase"],
      [e for e in ev if e["ev"] == "phase"])
rc, ev, calls, _ = run({"upgrade": ["firefox"]}, env_extra={"FAKE_PISI_OBSOLETE": "1", "FAKE_PISI_FAIL_UPGRADE": "1"})
check("usysconf still runs when a step fails", rc != 0 and "configure" in [e["op"] for e in ev if e["ev"] == "phase"]
      and ev[-1]["ev"] == "error", [e for e in ev if e["ev"] in ("phase", "error")])
msgs = [e.get("msg", "") for e in ev if e["ev"] == "log"]
check("no terminal junk in the log", not any("\x1b" in m or "(B" in m or "\r" in m for m in msgs),
      [m for m in msgs if "(B" in m or "\x1b" in m])

print("repositories")
rc, ev, calls, _ = run({"repo": {"op": "add", "name": "Local", "url": "file:///home/me/repo/eopkg-index.xml.xz", "at": 0}})
check("add + fetch index", rc == 0 and [c[0] for c in calls] == ["add_repo", "update_repo"] and calls[0][1] == ["Local", "file:///home/me/repo/eopkg-index.xml.xz", 0], calls)
rc, ev, calls, _ = run({"repo": {"op": "disable", "name": "Local"}})
check("disable", rc == 0 and calls == [["set_repo_activity", ["Local", False]]], calls)
rc, ev, calls, _ = run({"repo": {"op": "move", "name": "Solus", "at": 1}})
check("move = remove + add at + update", [c[0] for c in calls] == ["remove_repo", "add_repo", "update_repo"] and calls[1][1][2] == 1, calls)
rc, ev, calls, _ = run({"repo": {"op": "move", "name": "Solus", "at": 1}}, env_extra={"FAKE_PISI_ADD_REPO_FAIL": "1"})
check("failed move puts the repo back",
      rc != 0 and [c[0] for c in calls] == ["remove_repo", "add_repo", "add_repo"] and calls[2][1][2] == 0, calls)

rc, ev, calls, _ = run({"repo": {"op": "edit", "name": "Solus", "url": "https://mirror.example/repo/eopkg-index.xml.xz"}})
check("edit = remove + add at the same place with the new address + update",
      rc == 0 and [c[0] for c in calls] == ["remove_repo", "add_repo", "update_repo"]
      and calls[1][1] == ["Solus", "https://mirror.example/repo/eopkg-index.xml.xz", 0], calls)
rc, ev, calls, _ = run({"repo": {"op": "edit", "name": "Solus", "url": "https://mirror.example/repo/eopkg-index.xml.xz"}},
                       env_extra={"FAKE_PISI_ADD_REPO_FAIL": "1"})
check("failed edit puts the old address back",
      rc != 0 and [c[0] for c in calls] == ["remove_repo", "add_repo", "add_repo"]
      and calls[2][1] == ["Solus", "https://cdn.getsol.us/repo/Solus/eopkg-index.xml.xz", 0], calls)
for bad in ("http://mirror.example/eopkg-index.xml.xz", "https://mirror.example/x.html", None):
    rc, ev, calls, _ = run({"repo": {"op": "edit", "name": "Solus", "url": bad}})
    check(f"edit rejects {bad}", rc != 0 and ev[-1]["kind"] == "invalid" and calls == [], ev[-1:])
rc, ev, calls, _ = run({"repo": {"op": "edit", "name": "Solus", "url": "https://mirror.example/repo/eopkg-index.xml.xz"}},
                       program=HELPER)
check("edit needs solus-sm-trust", rc != 0 and calls == [], ev[-1:])

print("trust")
for req, why in [({"repo": {"op": "disable", "name": "Local"}}, "repo"),
                 ({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, "third_party")]:
    rc, ev, calls, _ = run(req, program=HELPER)
    check("plain helper refuses " + why, rc != 0 and ev[-1]["kind"] == "invalid" and calls == [], ev[-1:])
rc, ev, calls, _ = run({"install": ["zlib"]}, program=TRUST)
check("trust helper also runs ordinary requests", rc == 0 and calls[0][0] == "install", calls)
rc, ev, calls, _ = run({"repo": {"op": "disable", "name": "Local"}},
                       env_extra={"SOLUS_SM_HELPER_TEST": ""}, program=TRUST)
check("no test mode without SOLUS_SM_HELPER_TEST: needs root", rc != 0 and ev[-1]["kind"] == "not_root", ev[-1:])

for bad, why in [({"op": "add", "name": "x", "url": "https://a.org/i.xml; rm -rf /"}, "shell chars in url"),
                 ({"op": "add", "name": "x", "url": "http://a.org/repo/eopkg-index.xml.xz"}, "plain http"),
                 ({"op": "add", "name": "x", "url": "https://a.org/repo/index.xml"}, "not an eopkg index"),
                 ({"op": "add", "name": "x", "url": "https://user@a.org/eopkg-index.xml"}, "userinfo"),
                 ({"op": "add", "name": "x", "url": "ftp://a.org/i.xml"}, "ftp url"),
                 ({"op": "add", "name": "x", "url": "https://a.org/../etc/passwd"}, "dot-dot"),
                 ({"op": "remove", "name": "../x"}, "bad name"),
                 ({"op": "nuke", "name": "x"}, "unknown op"),
                 ({"op": "move", "name": "x", "at": 500}, "position range")]:
    rc, ev, calls, _ = run({"repo": bad})
    check("rejects " + why, rc != 0 and ev[-1]["kind"] == "invalid" and calls == [], ev[-1:])

print("\nOK" if failures == 0 else f"\nFAILURES: {failures}")
sys.exit(1 if failures else 0)
