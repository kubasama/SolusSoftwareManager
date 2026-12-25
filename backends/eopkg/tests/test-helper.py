#!/usr/bin/env python3
"""Tests for helper/sol-sm-helper against tests/fake-pisi."""
import hashlib, json, os, signal, subprocess, sys, tempfile, time
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.join(HERE, "..", "helper", "sol-sm-helper")
TRUST = os.path.join(HERE, "..", "helper", "sol-sm-trust")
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


PACKAGE_KEYS = ("install", "install_files", "reinstall", "upgrade", "remove", "third_party", "takeback")


def files(*paths):
    """install_files items, with what the files contain right now."""
    def digest(p):
        return hashlib.sha256(open(p, "rb").read()).hexdigest() if os.path.isfile(p) and os.access(p, os.R_OK) else "0" * 64
    return [{"path": p, "sha256": digest(p)} for p in paths]


def file_name(p):
    return os.path.basename(p).rsplit("-", 4)[0]


def with_expect(req):
    """The request with what the app would expect of it: just what it names."""
    if not isinstance(req, dict) or "expect" in req or not (
            any(k in req for k in PACKAGE_KEYS) or "remove-orphans" in req.get("maintenance", [])):
        return req
    def named(*keys):
        return [n for k in keys if isinstance(req.get(k), list) for n in req[k] if isinstance(n, str)]
    def of(key, name):
        return [name(x) for x in req.get(key) or [] if isinstance(x, dict)] if isinstance(req.get(key), list) else []
    inside = [n for n in of("install_files", lambda x: file_name(str(x.get("path")))) + of("third_party", lambda x: x.get("name"))
              if isinstance(n, str)]
    return dict(req, expect={"install": named("install", "reinstall") + inside, "upgrade": named("upgrade"),
                             "remove": named("remove")})


UNFINISHED = os.path.join(shared_tmpdir(), "state", "unfinished")


def helper_env(log):
    return dict(os.environ, PYTHONPATH=FAKE, SOL_SM_HELPER_TEST="1", FAKE_PISI_LOG=log,
                SOL_SM_EOPKG_PY=FAKE_EOPKG_PY, SOL_SM_UNFINISHED=UNFINISHED)


def run(req, *flags, locked=False, env_extra=None, program=None, expect=True):
    if expect:
        req = with_expect(req)
    log = tempfile.NamedTemporaryFile(delete=False, suffix=".log").name
    if AS_ROOT:
        os.chmod(log, 0o666)
    env = helper_env(log)
    env.update(env_extra or {})
    if locked:
        env["FAKE_PISI_LOCKED"] = "1"
    if program is None:
        # Repository and Third Party requests go through sol-sm-trust, like the app sends them.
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
REFRESH = os.path.join(HERE, "..", "helper", "sol-sm-refresh")
p = subprocess.run([sys.executable, REFRESH, "--anything"], capture_output=True, text=True)
check("sol-sm-refresh rejects arguments", p.returncode == 2)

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
rc, ev, calls, _ = run({"maintenance": ["system-triggers"]}, env_extra={"SOL_SM_TOOL_DIR": tools})
logs = [e["msg"] for e in ev if e.get("ev") == "log"]
check("usysconf run -f, output in the log", rc == 0 and "usysconf run -f" in logs and ev[-1]["ev"] == "done", ev)
rc, ev, calls, _ = run({"maintenance": ["boot-update"]}, env_extra={"SOL_SM_TOOL_DIR": tools})
check("a failing tool is an error", rc != 0 and ev[-1]["ev"] == "error" and "exit code 3" in ev[-1]["msg"], ev[-1:])
rc, ev, calls, _ = run({"maintenance": ["boot-update"]}, env_extra={"SOL_SM_TOOL_DIR": "/nonexistent"})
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
                         env_extra={"SOL_SM_BUILD_ROOT": build_root})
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
check("eopkg 6 worker processes don't start a second helper (sol-sm-trust)",
      rc == 0 and ev and ev[-1] == {"ev": "done", "ok": True} and not any(e.get("kind") == "invalid" for e in ev)
      and "request is not JSON" not in err, (ev[-3:], err[-300:]))
rc, ev, calls, err = run({"install": ["firefox"]}, env_extra={"FAKE_PISI_PARALLEL": "1"})
check("eopkg 6 worker processes don't start a second helper (sol-sm-helper)",
      rc == 0 and ev and ev[-1] == {"ev": "done", "ok": True} and "request is not JSON" not in err, (ev[-3:], err[-300:]))
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, env_extra={"FAKE_PISI_IGNORE_FILES": "1"})
check("built but not installed -> error, not success", rc != 0 and ev[-1]["ev"] == "error"
      and "did not install" in ev[-1].get("msg", ""), ev[-1:])
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, env_extra={"FAKE_EOPKG_PY_FAIL": "1"})
check("failed build -> error, nothing installed", rc != 0 and ev[-1]["ev"] == "error" and not calls, (ev[-1:], calls))
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]},
                       env_extra={"SOL_SM_EOPKG_PY": "/nonexistent/eopkg.py"})
check("no python-eopkg -> clear error", rc != 0 and "python-eopkg" in ev[-1].get("msg", ""), ev[-1:])
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, "--pretend")
check("pretend shows the build command", any(e.get("call", "").endswith("bi --ignore-safety " + SPOTIFY) for e in ev), ev)

compare = shared_tmpdir()
SHA = "0123456789abcdef0123456789abcdef01234567"
at_commit = [{"name": "spotify", "pspec": SPOTIFY.replace("/master/", f"/{SHA}/")}]
for status, good in (("behind", True), ("identical", True), ("ahead", False), ("diverged", False)):
    with open(os.path.join(compare, SHA), "w") as f:
        json.dump({"status": status}, f)
    rc, ev, calls, _ = run({"third_party": at_commit}, env_extra={"SOL_SM_COMPARE_URL": f"file://{compare}/"})
    check(f"recipe commit {status}: {'built' if good else 'refused'}", (rc == 0) == good and bool(calls) == good
          and (good or ev[-1]["kind"] == "unsure"), ev[-1:])
rc, ev, calls, _ = run({"third_party": at_commit}, env_extra={"SOL_SM_COMPARE_URL": "file:///nonexistent/"})
check("a commit that can't be checked isn't built", rc != 0 and calls == [] and "Couldn't check" in ev[-1]["msg"], ev[-1:])
rc, ev, calls, _ = run({"third_party": [{"name": "spotify", "pspec": SPOTIFY.replace("/master/", "/some-branch/")}]})
check("other branches are refused", rc != 0 and ev[-1]["kind"] == "invalid", ev[-1:])

print("package files")
files_dir = shared_tmpdir()
pkg_file = os.path.join(files_dir, "hello-1.0-1-1-x86_64.eopkg")
open(pkg_file, "w").close()
os.symlink("/etc/passwd", os.path.join(files_dir, "link.eopkg"))
for bad, why in [
    ({"install_files": "x.eopkg"}, "not a list"),
    ({"install_files": files("hello-1.0-1-1-x86_64.eopkg")}, "relative path"),
    ({"install_files": files(os.path.join(files_dir, "missing.eopkg"))}, "missing file"),
    ({"install_files": files(files_dir)}, "directory"),
    ({"install_files": files("/etc/passwd")}, "not an .eopkg"),
    ({"install_files": files(os.path.join(files_dir, "link.eopkg"))}, "symlink to something else"),
]:
    rc, ev, calls, _ = run(bad)
    check("rejects " + why, rc != 0 and ev and ev[-1]["ev"] == "error" and not calls, ev[-1:])
rc, ev, _, _ = run({"install_files": files(pkg_file)}, program=HELPER)
check("package files need sol-sm-trust", rc != 0 and "sol-sm-trust" in ev[-1].get("msg", ""), ev[-1:])
rc, ev, calls, err = run({"install_files": files(pkg_file), "install": ["firefox"]})
check("installs the file as reinstall, after repo packages",
      rc == 0 and [c[0] for c in calls] == ["install", "install"] and calls[0][1] == [["firefox"], False]
      and calls[1][1][1] is True, (calls, err[-300:]))
check("step shows the file name", any(e["ev"] == "step" and e.get("packages") == [os.path.basename(pkg_file)] for e in ev), ev)
copy = calls[1][1][0][0] if len(calls) > 1 else ""
check("a copy of its own is installed, and removed afterwards", os.path.basename(copy) == os.path.basename(pkg_file)
      and copy != pkg_file and not os.path.exists(copy), copy)
swapped = files(pkg_file)
with open(pkg_file, "w") as f:
    f.write("something else")
rc, ev, calls, err = run({"install_files": swapped})
check("a file changed since it was opened isn't installed", rc != 0 and calls == [] and ev[-1]["kind"] == "unsure"
      and "changed since" in ev[-1]["msg"], (calls, ev[-1:]))
rc, ev, calls, err = run({"install_files": [pkg_file]})
check("a bare path is refused", rc != 0 and ev[-1]["kind"] == "invalid", ev[-1:])

print("verify")
last_env = {"FAKE_PISI_BROKEN": "glibc,zlib", "FAKE_PISI_NEEDS": "mesalib"}
rc, ev, calls, _ = run({"maintenance": ["verify"]}, env_extra=last_env)
rep = [e for e in ev if e["ev"] == "verify"]
check("a repair that would change others isn't done", rc == 0 and rep and rep[0]["repaired"] == []
      and rep[0]["skipped"] == ["glibc", "zlib"] and not [c for c in calls if c[0] == "install"], (rep, calls))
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

print("caution")
def stops(what, req, kind, says, env, called=(), **kw):
    rc, ev, calls, _ = run(req, env_extra=env, **kw)
    last = ev[-1] if ev else {}
    check(what, rc != 0 and last.get("ev") == "error" and last.get("kind") == kind and says in last.get("msg", "")
          and [c[0] for c in calls] == list(called), (last, calls))
    return last

stops("no expect -> refused", {"upgrade": ["firefox"]}, "invalid", "needs expect", {}, expect=False)
stops("orphans need expect too", {"maintenance": ["remove-orphans"]}, "invalid", "needs expect", {}, expect=False)
last = stops("orphans the app didn't list stop it", {"maintenance": ["remove-orphans"], "expect": {"remove": ["zlib"]}},
             "unplanned", "mesalib", {"FAKE_PISI_ORPHANS": "mesalib,zlib"})
rc, ev, calls, _ = run({"maintenance": ["remove-orphans"], "expect": {"remove": ["mesalib", "zlib"]}},
                       env_extra={"FAKE_PISI_ORPHANS": "mesalib,zlib"})
check("the listed ones are removed", rc == 0 and [c[0] for c in calls] == ["remove_orphans"], ev[-1:])
stops("bad expect -> refused", {"upgrade": ["firefox"], "expect": {"downgrade": ["x"]}}, "invalid", "expect", {})
last = stops("an unannounced removal stops it", {"upgrade": ["firefox"]}, "unplanned", "mesalib",
             {"FAKE_PISI_CONFLICTS": "mesalib"})
check("and is reported by name", last.get("remove") == ["mesalib"] and last.get("install") == [], last)
last = stops("unannounced packages stop it", {"upgrade": ["firefox"]}, "unplanned", "Nothing was changed",
             {"FAKE_PISI_NEEDS": "zlib,newlib"})
check("installs and updates apart", last.get("install") == ["newlib"] and last.get("upgrade") == ["zlib"], last)
last = stops("a renamed package counts", {"upgrade": ["firefox"]}, "unplanned", "newname", {"FAKE_PISI_RENAMED": "newname"})
stops("retired packages have to be announced", {"upgrade": ["firefox"]}, "unplanned", "zlib", {"FAKE_PISI_RETIRED": "zlib"})
rc, ev, calls, _ = run({"upgrade": ["firefox"], "expect": {"upgrade": ["firefox", "newlib"], "remove": ["mesalib"]}},
                       env_extra={"FAKE_PISI_CONFLICTS": "mesalib", "FAKE_PISI_NEEDS": "newlib",
                                  "FAKE_PISI_ASK": "Do you want to continue?\nRemove the following conflicting packages?"})
check("once agreed to, it runs", rc == 0 and [c[0] for c in calls] == ["upgrade"], ev[-1:])
stops("a base package is never removed, agreed to or not",
      {"upgrade": ["firefox"], "expect": {"upgrade": ["firefox"], "remove": ["glibc"]}}, "unsure", "base system: glibc",
      {"FAKE_PISI_CONFLICTS": "glibc", "FAKE_PISI_BASE": "glibc"})
stops("nor through something it needs", {"remove": ["zlib"], "expect": {"remove": ["zlib", "glibc"]}}, "unsure",
      "base system: glibc", {"FAKE_PISI_NEEDED_BY": "glibc", "FAKE_PISI_BASE": "glibc"})
rc, ev, calls, _ = run({"upgrade": ["firefox"], "expect": {"upgrade": ["firefox"], "remove": ["zlib"]}},
                       env_extra={"FAKE_PISI_RETIRED": "zlib", "FAKE_PISI_BASE": "zlib"})
check("except one the repository retired", rc == 0, ev[-1:])
for version in ("7.0.0", "unknown"):
    stops(f"eopkg {version}: no package changes", {"upgrade": ["firefox"]}, "unsure", version, {"FAKE_PISI_VERSION": version})
stops("nor repository changes", {"repo": {"op": "disable", "name": "Local"}}, "unsure", "7.1", {"FAKE_PISI_VERSION": "7.1"})
rc, ev, calls, _ = run({"maintenance": ["update-repo"]}, env_extra={"FAKE_PISI_VERSION": "7.0.0"})
check("refreshing still works", rc == 0, ev[-1:])
rc, ev, calls, _ = run({"upgrade": ["firefox"]}, env_extra={"FAKE_PISI_VERSION": "6.3.0"})
check("a newer eopkg 6 is fine", rc == 0, ev[-1:])
stops("an unknown question stops it", {"upgrade": ["firefox"]}, "unsure", "Delete everything?",
      {"FAKE_PISI_ASK": "Delete everything?"})
stops("a downgrade nobody asked for is declined", {"upgrade": ["firefox"]}, "eopkg", "Declined",
      {"FAKE_PISI_ASK": "Downgrade to old distribution release?"})
stops("a file's conflicts are declined", {"install_files": files(pkg_file)}, "eopkg", "Declined",
      {"FAKE_PISI_ASK": "Remove the following conflicting packages?"})
stops("a file's conflicts have to be announced", {"install_files": files(pkg_file)}, "unplanned", "zlib",
      {"FAKE_PISI_FILE_CONFLICTS": "zlib"})
rc, ev, calls, _ = run({"install_files": files(pkg_file), "expect": {"install": ["hello"], "remove": ["zlib"]}},
                       env_extra={"FAKE_PISI_FILE_CONFLICTS": "zlib", "FAKE_PISI_ASK": "Remove the following conflicting packages?"})
check("once agreed to, it's installed", rc == 0, ev[-1:])
last = stops("so does what it needs", {"install_files": files(pkg_file)}, "unplanned", "newlib", {"FAKE_PISI_FILE_NEEDS": "zlib,newlib"})
check("and only what is missing", last.get("install") == ["newlib"] and last.get("upgrade") == [], last)
stops("a file that needs what no repository has", {"install_files": files(pkg_file)}, "eopkg", "in no repository",
      {"FAKE_PISI_FILE_NEEDS": "nowhere"})
stops("a build that needs more isn't installed", {"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, "unplanned", "newlib",
      {"FAKE_PISI_FILE_NEEDS": "newlib"})
stops("a rollback brings back only what was shown", {"takeback": 12}, "unplanned", "firefox", {"FAKE_PISI_TAKEBACK_BACK": "firefox"})
stops("a rollback removes only what was shown", {"takeback": 12}, "unplanned", "zlib", {"FAKE_PISI_TAKEBACK_REMOVES": "zlib"})
rc, ev, calls, _ = run({"takeback": 12}, env_extra={"FAKE_PISI_ASK": "Do you want to continue?"})
check("a complete rollback runs", rc == 0 and calls == [["takeback", [12]]], ev[-1:])
stops("an incomplete one stops", {"takeback": 12}, "unsure", "no longer available",
      {"FAKE_PISI_ASK": "Do you want to continue?\nDo you want to continue?"})
stops("a package lost on the way is an error", {"upgrade": ["firefox"]}, "eopkg", "not in the plan: zlib",
      {"FAKE_PISI_LOSES": "zlib"}, called=["upgrade"])
stops("nothing installed is an error, not success", {"install": ["gimp"]}, "eopkg", "without installing gimp",
      {"FAKE_PISI_DO_NOTHING": "1"}, called=["install"])

print("interruptions")
def interrupted(interfere):
    """Runs an upgrade and calls interfere (process) in the middle of it. (calls, exit code)"""
    log = os.path.join(shared_tmpdir(), "calls")
    p = subprocess.Popen([sys.executable, HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         env=dict(helper_env(log), FAKE_PISI_PAUSE="1"), preexec_fn=drop_root if AS_ROOT else None)
    p.stdin.write(json.dumps(with_expect({"upgrade": ["firefox", "gimp"]})).encode())
    p.stdin.close()
    while not (os.path.exists(log) and "changing" in open(log).read()):
        time.sleep(0.02)
    interfere(p)
    rc = p.wait(20)
    return [json.loads(l)[0] for l in open(log)], rc

def app_dies(p):
    p.stdout.close()
    p.stderr.close()

if os.path.exists(UNFINISHED):
    os.unlink(UNFINISHED)
calls, rc = interrupted(app_dies)
check("the app going away doesn't stop a change", calls == ["upgrade", "changing", "finished"] and rc == 0, (calls, rc))
check("nor leaves it marked as unfinished", not os.path.exists(UNFINISHED))
for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
    calls, rc = interrupted(lambda p: p.send_signal(sig))
    check(f"nor does {sig.name}", calls == ["upgrade", "changing", "finished"] and rc == 0, (calls, rc))

def state():
    return run("", "--eopkg-version")[1][-1]["unfinished"]
check("nothing unfinished", state() is False)
rc, ev, _, _ = run({"upgrade": ["firefox"]}, env_extra={"FAKE_PISI_DIES": "1"})
check("dying in the middle leaves the mark", rc == 9 and state() is True, (rc, ev[-1:]))
rc, _, _, _ = run({"upgrade": ["firefox"]})
check("another update doesn't settle it", rc == 0 and state() is True)
rc, _, _, _ = run({"maintenance": ["verify"]})
check("checking the packages does", rc == 0 and state() is False)
rc, _, _, _ = run({"upgrade": ["firefox"]}, env_extra={"FAKE_PISI_FAIL_UPGRADE": "1"})
check("failing before the first change leaves no mark", rc != 0 and state() is False)
stops("too little space: nothing starts", {"upgrade": ["firefox", "gimp"]}, "eopkg", "Not enough free space", {"SOL_SM_FREE_BYTES": "3000000"})
rc, ev, _, _ = run({"upgrade": ["firefox", "gimp"]}, env_extra={"SOL_SM_FREE_BYTES": "13500000"})
check("enough for downloads, growth and the largest package", rc == 0, ev[-1:])

print("eopkg version")
for version, state in (("6.0.1", "tested"), ("6.0.9", "tested"), ("6.1.0", "untested"), ("7.0.0", "unknown"), ("odd", "unknown")):
    rc, ev, calls, _ = run("", "--eopkg-version", env_extra={"FAKE_PISI_VERSION": version, "SOL_SM_HELPER_TEST": ""})
    check(f"{version}: {state}", rc == 0 and ev == [{"ev": "eopkg", "version": version, "state": state, "unfinished": False}] and calls == [], ev)
# A pisi that can't be imported, in front of the real one a Solus system has.
broken = shared_tmpdir()
with open(os.path.join(broken, "pisi.py"), "w") as f:
    f.write("raise ImportError('broken on purpose')\n")
rc, ev, calls, _ = run("", "--eopkg-version", env_extra={"PYTHONPATH": broken})
check("no eopkg to import: unknown", rc == 0 and ev[-1]["state"] == "unknown" and ev[-1]["version"] == "", ev)
rc, ev, calls, _ = run("", "--eopkg-version", "--dry-run")
check("not together with anything else", rc != 0, ev)

print("repositories")
def repos(state):
    root = ET.parse(os.path.join(state, "info", "repos")).getroot()
    return [(r.findtext("Name"), r.findtext("Url")) for r in root.findall("Repo")]

def new_state():
    """A state folder with the repositories Solus, Extra and Third, each with an index."""
    d = shared_tmpdir()
    os.mkdir(d + "/info")
    with open(d + "/info/repos", "w") as f:
        f.write("<REPOS>" + "".join(f"<Repo><Name>{n}</Name><Url>{u}</Url><Status>active</Status><Media>remote</Media></Repo>"
                                    for n, u in START) + "</REPOS>")
    for n, _ in START:
        os.makedirs(f"{d}/index/{n}")
        with open(f"{d}/index/{n}/eopkg-index.xml", "w") as f:
            f.write("old")
    if AS_ROOT:
        subprocess.run(["chown", "-R", str(NOBODY), d], check=True)
    return d

def index_of(state, name):
    with open(f"{state}/index/{name}/eopkg-index.xml") as f:
        return f.read()

START = [("Solus", "https://cdn.getsol.us/repo/polaris/eopkg-index.xml.xz"), ("Extra", "https://a.org/eopkg-index.xml.xz"),
         ("Third", "file:///srv/r/eopkg-index.xml.xz")]
MIRROR = "https://mirror.example/repo/eopkg-index.xml.xz"
def repo(req, **env):
    state = new_state()
    rc, ev, calls, _ = run({"repo": req}, env_extra=dict(env, FAKE_PISI_STATE=state))
    return rc, ev[-1], [c[0] for c in calls], state

rc, last, calls, st = repo({"op": "add", "name": "Local", "url": "file:///home/me/repo/eopkg-index.xml.xz", "at": 0})
check("add at a place + fetch index", rc == 0 and calls == ["add_repo", "update_repo"]
      and repos(st) == [("Local", "/home/me/repo/eopkg-index.xml.xz")] + START, (last, repos(st)))
rc, last, calls, st = repo({"op": "add", "name": "Local", "url": "/home/me/repo/eopkg-index.xml.xz"})
check("without one it's the last", rc == 0 and repos(st) == START + [("Local", "/home/me/repo/eopkg-index.xml.xz")], repos(st))
rc, last, calls, st = repo({"op": "add", "name": "Solus", "url": MIRROR})
check("a name that is taken is refused", rc != 0 and "already a repository" in last["msg"] and calls == [] and repos(st) == START, last)
rc, last, calls, st = repo({"op": "add", "name": "Local", "url": START[0][1]})
check("so is an address that is taken", rc != 0 and "Solus already has" in last["msg"] and calls == [] and repos(st) == START, last)
rc, last, calls, st = repo({"op": "add", "name": "Local", "url": MIRROR}, FAKE_PISI_OFFLINE="1")
check("one that can't be read isn't kept", rc != 0 and repos(st) == START, (last, repos(st)))
for name, at, order in (("Third", 0, "Third Solus Extra"), ("Third", 1, "Solus Third Extra"), ("Solus", 1, "Extra Solus Third"),
                        ("Solus", 2, "Extra Third Solus"), ("Extra", 9, "Solus Third Extra"), ("Extra", 1, "Solus Extra Third")):
    rc, last, calls, st = repo({"op": "move", "name": name, "at": at}, FAKE_PISI_OFFLINE="1")
    check(f"{name} to {at}, offline: {order}", rc == 0 and " ".join(n for n, _ in repos(st)) == order and calls == []
          and index_of(st, name) == "old", (last, repos(st)))
check("moving a repository added as file:// repairs it",
      dict(repos(repo({"op": "move", "name": "Third", "at": 0})[3]))["Third"] == "/srv/r/eopkg-index.xml.xz")
for bad in ("file:///home/%2e%2e/eopkg-index.xml.xz", "home/me/eopkg-index.xml.xz", "file://host/eopkg-index.xml.xz"):
    rc, ev, calls, _ = run({"repo": {"op": "add", "name": "Local", "url": bad}})
    check(f"rejects {bad}", rc != 0 and ev[-1]["kind"] == "invalid" and calls == [], ev[-1:])
rc, ev, calls, _ = run({"repo": {"op": "disable", "name": "Local"}})
check("disable", rc == 0 and calls == [["set_repo_activity", ["Local", False]]], calls)
rc, last, calls, st = repo({"op": "move", "name": "Nothing", "at": 1})
check("moving an unknown one is an error", rc != 0 and "no repository named" in last["msg"] and repos(st) == START, last)
rc, last, calls, st = repo({"op": "edit", "name": "Solus", "url": MIRROR})
check("edit keeps the place", rc == 0 and repos(st) == [("Solus", MIRROR)] + START[1:] and index_of(st, "Solus") == "new"
      and os.listdir(st + "/index").count("Solus.sol-sm-old") == 0, (last, repos(st)))
rc, last, calls, st = repo({"op": "edit", "name": "Solus", "url": MIRROR}, FAKE_PISI_OFFLINE="1")
check("a failed edit changes nothing", rc != 0 and repos(st) == START and index_of(st, "Solus") == "old"
      and sorted(os.listdir(st + "/index")) == ["Extra", "Solus", "Third"], (last, repos(st)))
rc, last, calls, st = repo({"op": "edit", "name": "Extra", "url": START[0][1]})
check("edit refuses an address another one has", rc != 0 and "Solus already has" in last["msg"] and repos(st) == START, last)
for bad in ("http://mirror.example/eopkg-index.xml.xz", "https://mirror.example/x.html", None):
    rc, ev, calls, _ = run({"repo": {"op": "edit", "name": "Solus", "url": bad}})
    check(f"edit rejects {bad}", rc != 0 and ev[-1]["kind"] == "invalid" and calls == [], ev[-1:])
rc, ev, calls, _ = run({"repo": {"op": "edit", "name": "Solus", "url": "https://mirror.example/repo/eopkg-index.xml.xz"}},
                       program=HELPER)
check("edit needs sol-sm-trust", rc != 0 and calls == [], ev[-1:])

print("trust")
for req, why in [({"repo": {"op": "disable", "name": "Local"}}, "repo"),
                 ({"third_party": [{"name": "spotify", "pspec": SPOTIFY}]}, "third_party")]:
    rc, ev, calls, _ = run(req, program=HELPER)
    check("plain helper refuses " + why, rc != 0 and ev[-1]["kind"] == "invalid" and calls == [], ev[-1:])
rc, ev, calls, _ = run({"install": ["zlib"]}, program=TRUST)
check("trust helper also runs ordinary requests", rc == 0 and calls[0][0] == "install", calls)
rc, ev, calls, _ = run({"repo": {"op": "disable", "name": "Local"}},
                       env_extra={"SOL_SM_HELPER_TEST": ""}, program=TRUST)
check("no test mode without SOL_SM_HELPER_TEST: needs root", rc != 0 and ev[-1]["kind"] == "not_root", ev[-1:])

for bad, why in [({"op": "add", "name": "x\n", "url": "https://a.org/repo/eopkg-index.xml"}, "a line end in the name"),
                 ({"op": "add", "name": "x", "url": "https://a.org/repo/eopkg-index.xml\n"}, "a line end in the address"),
                 ({"op": "add", "name": "x", "url": "https://a.org/i.xml; rm -rf /"}, "shell chars in url"),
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
