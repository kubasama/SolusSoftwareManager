#!/usr/bin/env python3
"""Tests sol-sm-notifier --check with the mock backends."""
import json, os
import subprocess
import sys
import tempfile

exe = sys.argv[1]
failures = 0


def check(name, cond, detail=""):
    global failures
    print(("  ok   " if cond else "  FAIL ") + name + ("" if cond else f"   {detail}"))
    failures += 0 if cond else 1


with tempfile.TemporaryDirectory() as cfg:
    env = dict(os.environ, XDG_CONFIG_HOME=cfg, XDG_CACHE_HOME=cfg)
    out = subprocess.run([exe, "--check"], env=env, capture_output=True, text=True, timeout=60)
    lines = out.stdout.strip().split("\n")
    check("exit 0", out.returncode == 0, out.stderr[-500:])
    check("set key, title, text, then a key per update", len(lines) >= 3 + 17, lines)
    if len(lines) >= 3:
        check("keys are sha256, all different", all(len(k) == 64 for k in [lines[0]] + lines[3:])
              and len(set(lines[3:])) == len(lines[3:]), lines)
        check("title counts like the Updates page", lines[1] == "17 updates available", lines[1])
        check("text per group", lines[2] == "Solus 12 · Third Party 1 · Flatpak 2 · Snap 1 · Firmware 1", lines[2])
    snap = os.path.join(cfg, "sol-sm", "updates.json")
    saved = json.load(open(snap)) if os.path.exists(snap) else []
    check("the list is saved for the app", len(saved) >= 17 and all("backend" in p and "name" in p for p in saved), len(saved))
    check("an open app is told", os.path.exists(os.path.join(cfg, "sol-sm", "background-check")))
    again = subprocess.run([exe, "--check"], env=env, capture_output=True, text=True, timeout=60)
    check("same updates, same key", again.stdout.split("\n")[0] == lines[0])

    os.makedirs(os.path.join(cfg, "sol-sm"), exist_ok=True)
    with open(os.path.join(cfg, "sol-sm", "settings.ini"), "w") as f:
        f.write("[updates]\nnotify=false\n")
    quiet = subprocess.run([exe, "--check"], env=env, capture_output=True, text=True, timeout=60)
    check("notifications off: still checks", quiet.returncode == 0 and quiet.stdout.strip().split("\n") == lines, quiet.stdout)
    with open(os.path.join(cfg, "sol-sm", "settings.ini"), "w") as f:
        f.write("[updates]\nbackground=false\n")
    off = subprocess.run([exe, "--check"], env=env, capture_output=True, text=True, timeout=60)
    check("background checks off: checks nothing", off.returncode == 0 and off.stdout == "", off.stdout)

# The whole loop: notification shown once per set of updates, click opens Software.
server = sys.argv[2] if len(sys.argv) > 2 else None
if server and os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
    import time
    with tempfile.TemporaryDirectory() as tmp:
        log = os.path.join(tmp, "notify.log")
        opened = os.path.join(tmp, "opened")
        bindir = os.path.join(tmp, "bin")
        os.mkdir(bindir)
        with open(os.path.join(bindir, "sol-sm"), "w") as f:
            f.write(f"#!/bin/sh\necho \"$@\" >> {opened}\n")
        os.chmod(os.path.join(bindir, "sol-sm"), 0o755)
        env = dict(os.environ, XDG_CONFIG_HOME=tmp, XDG_CACHE_HOME=tmp, FAKE_NOTIFY_LOG=log,
                   SOL_SM_NOTIFIER_DELAY="0", PATH=bindir + ":" + os.environ["PATH"])
        srv = subprocess.Popen([server], env=env)
        time.sleep(0.5)
        try:
            for _ in range(2):
                r = subprocess.run([exe, "--once"], env=env, capture_output=True, text=True, timeout=60)
                time.sleep(0.4)   # the click arrives after Notify returns
            shown = open(log).read().splitlines() if os.path.exists(log) else []
            check("one notification for the same updates (run twice)", len(shown) == 1, shown)
            check("notification text", shown and shown[0] ==
                  "Software Manager|system-software-install|17 updates available|"
                  "Solus 12 · Third Party 1 · Flatpak 2 · Snap 1 · Firmware 1|io.github.kubasama.SolSoftwareManager", shown)
            check("click opens Software on the Updates page",
                  os.path.exists(opened) and open(opened).read().strip() == "--updates")

            def run_with(keys):
                """Runs a check as if only these updates had been notified about. Returns the notifications so far."""
                with open(seen, "w") as f:
                    f.write("\n".join(keys) + "\n")
                subprocess.run([exe, "--once"], env=env, capture_output=True, text=True, timeout=60)
                return len(open(log).read().splitlines())

            seen = os.path.join(tmp, "sol-sm", "notified-updates")
            keys = open(seen).read().split()
            check("some updates installed, nothing new: no notification", run_with(keys + ["0" * 64]) == 1)
            check("one new update among known ones: notified", run_with(keys[1:]) == 2)
            check("and only once", run_with(open(seen).read().split()) == 2)
        finally:
            srv.kill()
else:
    print("  skip notification round trip (no session bus)")

# The loop: only checks when due, one per session, goes on as the new version after an update.
if server and os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
    import shutil
    import time

    def wait(cond, seconds=15):
        end = time.time() + seconds
        while time.time() < end:
            if cond():
                return True
            time.sleep(0.1)
        return False

    with tempfile.TemporaryDirectory() as tmp:
        prog = os.path.join(tmp, "sol-sm-notifier")
        shutil.copy(exe, prog)
        cache = os.path.join(tmp, "sol-sm")
        last, stamp = os.path.join(cache, "last-background-check"), os.path.join(cache, "background-check")
        env = dict(os.environ, XDG_CONFIG_HOME=tmp, XDG_CACHE_HOME=tmp, SOL_SM_NOTIFIER_DELAY="0",
                   SOL_SM_NOTIFIER_INTERVAL="1", GIO_USE_NETWORK_MONITOR="base", FAKE_NOTIFY_LOG=os.devnull)

        def set_last(seconds_ago):
            with open(last, "w") as f:
                f.write(str(int(time.time()) - seconds_ago))

        first = subprocess.Popen([prog], env=env)
        try:
            check("checks by itself", wait(lambda: os.path.exists(last)))
            os.remove(stamp)
            set_last(5 * 3600)
            time.sleep(2.5)
            check("not before 6 hours have passed", not os.path.exists(stamp))
            set_last(6 * 3600 + 1)
            check("again after 6 hours", wait(lambda: os.path.exists(stamp)))
            second = subprocess.run([prog], env=env, timeout=20)
            check("a second one ends, the first stays", second.returncode == 0 and first.poll() is None)

            shutil.copy(exe, prog + ".new")
            os.rename(prog + ".new", prog)
            time.sleep(3)
            check("goes on as the new version", first.poll() is None
                  and os.readlink(f"/proc/{first.pid}/exe") == prog, os.readlink(f"/proc/{first.pid}/exe"))
            os.remove(stamp)
            set_last(7 * 3600)
            check("and still checks", wait(lambda: os.path.exists(stamp)))

            login = subprocess.Popen([prog, "--replace"], env=env)
            check("the one from a new login takes over", wait(lambda: first.poll() is not None) and login.poll() is None)
            login.kill()
            login.wait()
        finally:
            first.kill()
            first.wait()

# Restart reminder: the app's marker with the current boot id -> reminded; another boot -> gone.
if server and os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
    import time
    with tempfile.TemporaryDirectory() as tmp:
        log = os.path.join(tmp, "notify.log")
        boot = os.path.join(tmp, "boot_id")
        open(boot, "w").write("boot-1\n")
        # The fake server clicks every notification: a stand-in for Software, never the real app.
        bindir = os.path.join(tmp, "bin")
        os.mkdir(bindir)
        with open(os.path.join(bindir, "sol-sm"), "w") as f:
            f.write("#!/bin/sh\nexit 0\n")
        os.chmod(os.path.join(bindir, "sol-sm"), 0o755)
        os.makedirs(os.path.join(tmp, "sol-sm"))
        open(os.path.join(tmp, "sol-sm", "restart-needed"), "w").write("boot-1\n")
        env = dict(os.environ, XDG_CONFIG_HOME=tmp, XDG_CACHE_HOME=tmp, FAKE_NOTIFY_LOG=log,
                   SOL_SM_NOTIFIER_DELAY="0", SOL_SM_BOOT_ID_FILE=boot,
                   PATH=bindir + ":" + os.environ["PATH"])
        srv = subprocess.Popen([server], env=env)
        time.sleep(0.5)
        try:
            subprocess.run([exe, "--once"], env=env, capture_output=True, text=True, timeout=60)
            shown = open(log).read().splitlines() if os.path.exists(log) else []
            check("restart reminder while not restarted", any("Restart to finish updating" in l for l in shown), shown)
            open(boot, "w").write("boot-2\n")
            os.remove(log)
            subprocess.run([exe, "--once"], env=env, capture_output=True, text=True, timeout=60)
            shown = open(log).read().splitlines() if os.path.exists(log) else []
            check("no reminder after a restart", not any("Restart" in l for l in shown), shown)
            check("marker removed", not os.path.exists(os.path.join(tmp, "sol-sm", "restart-needed")))
        finally:
            srv.kill()

print("notifier: " + ("OK" if failures == 0 else f"{failures} failure(s)"))
sys.exit(1 if failures else 0)
