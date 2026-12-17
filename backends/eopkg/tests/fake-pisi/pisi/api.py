import os, json
import pisi.errors
from pisi.events import Operation

ui = None
options = None

def _log(call, *args):
    with open(os.environ["FAKE_PISI_LOG"], "a") as f:
        f.write(json.dumps([call, list(args)]) + "\n")
    if os.environ.get("FAKE_PISI_LOCKED"):
        raise pisi.errors.AnotherInstanceError("Another instance of eopkg is running. Only one instance is allowed.")

def set_options(o):
    global options; options = o
def set_userinterface(u):
    global ui; ui = u

def _slow_parallel(names):
    # FAKE_PISI_SLOW: like current eopkg, several files at once, interleaved ticks.
    import time
    sizes = {n: 40_000_000 + 7_000_000 * i for i, n in enumerate(names)}
    with ui.work_phase(len(names), Operation.DOWNLOAD, total_units=sum(sizes.values())) as ph:
        pending = list(names)
        active = {}
        while pending or active:
            while pending and len(active) < 3:
                n = pending.pop(0); active[n] = 0; ph.add_item(n, sizes[n])
            for n in list(active):
                active[n] = min(sizes[n], active[n] + sizes[n] // (6 + len(n) % 5))
                ph.update_item(n, active[n])
                if active[n] >= sizes[n]:
                    ph.finish_item(n); del active[n]
            time.sleep(0.4)

def _simulate(names, op):
    # Same call pattern as eopkg 5: add_item on every tick, ItemDone at the end.
    if os.environ.get("FAKE_PISI_SLOW"):
        _slow_parallel(names)
    sizes = {n: 1000 for n in names}
    with ui.work_phase(0 if os.environ.get("FAKE_PISI_SLOW") else len(names), Operation.DOWNLOAD,
                       total_units=sum(sizes.values())) as ph:
        for n in ([] if os.environ.get("FAKE_PISI_SLOW") else names):
            for done in (0, 500, 1000):
                ph.add_item(n, sizes[n]); ph.update_item(n, done)
            ph.finish_item(n)
    with ui.work_phase(len(names), op, total_units=len(names) * 10) as ph:
        for n in names:
            ph.add_item(n, 10); ph.update_item(n, 10); ph.finish_item(n)
    ui.info("\x1b[33mUpdating databases...\x1b[0m")
    print("stray print from eopkg internals")  # must not corrupt the JSON stream
    _usysconf()

def list_repos(only_active=True): return ["Solus"]
def update_repos(repos, force=False):
    _log("update_repos", repos)
    with ui.work_phase(len(repos), Operation.REPOUPDATE) as ph:
        for r in repos: ph.add_item(r, 1); ph.finish_item(r)
    if os.environ.get("FAKE_PISI_SLOW"):
        import time; time.sleep(4)
    ui.info("Solus repository updated")
# Releases installed from .eopkg files: like real eopkg, files of installed packages
# are skipped unless reinstall=True (FAKE_PISI_IGNORE_FILES: never installs files).
INSTALLED_FROM_FILES = {}
def _worker():
    pass


def _parallel_worker():
    """eopkg 6 installs in worker processes. A spawned worker imports the
    running script again, so this catches a helper entry point that isn't
    guarded by __name__ == "__main__"."""
    import multiprocessing
    p = multiprocessing.get_context("spawn").Process(target=_worker)
    p.start()
    p.join()


def install(packages, reinstall=False):
    _log("install", packages, reinstall); _simulate(packages, Operation.INSTALL)
    if os.environ.get("FAKE_PISI_PARALLEL"):
        _parallel_worker()
    for p in packages:
        if p.endswith(".eopkg") and reinstall and not os.environ.get("FAKE_PISI_IGNORE_FILES"):
            parts = os.path.basename(p)[:-6].rsplit("-", 4)
            INSTALLED_FROM_FILES[parts[0]] = parts[2]
def upgrade(packages=[]):
    # eopkg 6: obsolete packages are removed first (with usysconf), then the upgrade.
    _log("upgrade", packages)
    if os.environ.get("FAKE_PISI_OBSOLETE"):
        with ui.work_phase(1, Operation.REMOVE) as ph:
            ph.add_item("oldlib", 1); ph.finish_item("oldlib")
        _usysconf()
    if os.environ.get("FAKE_PISI_FAIL_UPGRADE"):
        import pisi
        raise pisi.Error("Download Error: Package firefox does not match the repository package.")
    _simulate(packages, Operation.UPGRADE)
def _usysconf():
    # usysconf after every operation, colored like the real one (incl. "\x1b(B").
    if hasattr(ui, "run_usysconf"):
        ui.run_usysconf("printf", "\x1b[32m [\u2713]\x1b(B\x1b[m Updating icon theme cache: hicolor        \x1b[1msuccess\x1b[0m\n"
                                  " [\u2713] Updating desktop database        success\n")
def remove(packages):
    _log("remove", packages)
    with ui.work_phase(len(packages), Operation.REMOVE) as ph:
        for n in packages: ph.add_item(n, 1); ph.finish_item(n)
    _usysconf()
def remove_orphans(): _log("remove_orphans")
def rebuild_db(files=False): _log("rebuild_db")
def delete_cache(): _log("delete_cache"); ui.info("Removing cache file /var/cache/eopkg/packages/x.eopkg...")
def takeback(op): _log("takeback", op)
def add_repo(name, url, at=None):
    _log("add_repo", name, url, at)
    # FAKE_PISI_ADD_REPO_FAIL: only the first add fails, so putting it back works.
    if os.environ.get("FAKE_PISI_ADD_REPO_FAIL") and not os.environ.get("_FAKE_ADD_FAILED"):
        os.environ["_FAKE_ADD_FAILED"] = "1"
        raise RuntimeError("add_repo failed")
def remove_repo(name): _log("remove_repo", name)
def set_repo_activity(name, active): _log("set_repo_activity", name, active)
def update_repo(name, force=False): _log("update_repo", name)


# verify: FAKE_PISI_BROKEN="a,b" makes those packages fail the check.
_INSTALLED = ["firefox", "glibc", "google-chrome-stable", "mesalib", "zlib"]
def list_installed():
    return list(_INSTALLED)
def check(package, config=False):
    broken = os.environ.get("FAKE_PISI_BROKEN", "").split(",")
    r = {"missing": [], "corrupted": [], "denied": [], "config": []}
    if package in broken:
        r["corrupted"] = ["usr/lib/lib%s.so" % package]
    return r
