import os, json
import pisi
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
        if os.environ.get("FAKE_PISI_DIES"):
            os._exit(9)
        if os.environ.get("FAKE_PISI_PAUSE"):    # long enough for a test to interfere
            import subprocess, time
            _log("changing"); time.sleep(1.5)
            subprocess.run(["sh", "-c", "echo from a package script; echo again >&2"], check=True)
        for n in names:
            ph.add_item(n, 10); ph.update_item(n, 10); ph.finish_item(n)
    ui.info("\x1b[33mUpdating databases...\x1b[0m")
    print("stray print from eopkg internals")  # must not corrupt the JSON stream
    if os.environ.get("FAKE_PISI_PAUSE"):
        _log("finished")
    _usysconf()

def _repos():
    from pisi.db import repodb
    return repodb.read()
def _save(root):
    from pisi import context
    import xml.etree.ElementTree as ET
    ET.ElementTree(root).write(context.config.info_dir() + "/repos")
def list_repos(only_active=True):
    return [r.findtext("Name") for r in _repos().findall("Repo") if not only_active or r.findtext("Status") == "active"]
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


def _env(name):
    return [x for x in os.environ.get(name, "").split(",") if x]


def _ask():
    # FAKE_PISI_ASK: questions asked before anything changes, one per line.
    for q in os.environ.get("FAKE_PISI_ASK", "").split("\n"):
        if q and not ui.confirm(pisi.translate(q)):
            raise pisi.Error("Declined: " + q)


def install(packages, reinstall=False):
    _ask()
    _log("install", packages, reinstall); _simulate(packages, Operation.INSTALL)
    if os.environ.get("FAKE_PISI_DO_NOTHING"):
        return
    _INSTALLED.extend(p for p in packages if not p.endswith(".eopkg") and p not in _INSTALLED)
    if os.environ.get("FAKE_PISI_PARALLEL"):
        _parallel_worker()
    for p in packages:
        if p.endswith(".eopkg") and reinstall and not os.environ.get("FAKE_PISI_IGNORE_FILES"):
            parts = os.path.basename(p)[:-6].rsplit("-", 4)
            INSTALLED_FROM_FILES[parts[0]] = parts[2]
            _INSTALLED.append(parts[0])
def upgrade(packages=[]):
    # eopkg 6: obsolete packages are removed first (with usysconf), then the upgrade.
    _ask()
    _log("upgrade", packages)
    for n in _env("FAKE_PISI_LOSES"):   # gone without a word
        _INSTALLED.remove(n)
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
    _INSTALLED[:] = [n for n in _INSTALLED if n not in packages]
    _usysconf()
def remove_orphans(): _log("remove_orphans")
def rebuild_db(files=False): _log("rebuild_db")
def delete_cache(): _log("delete_cache"); ui.info("Removing cache file /var/cache/eopkg/packages/x.eopkg...")
def takeback(op): _ask(); _log("takeback", op)


# The planner. FAKE_PISI_NEEDS: extra packages for every install or upgrade,
# FAKE_PISI_CONFLICTS: removed for one, FAKE_PISI_RETIRED: the repo's <Obsoletes>.
def get_install_order(packages): return packages + _env("FAKE_PISI_NEEDS")
def get_upgrade_order(packages): return packages + _env("FAKE_PISI_NEEDS")
def get_base_upgrade_order(packages): return []
def get_remove_order(packages, autoremove=False): return packages + _env("FAKE_PISI_NEEDED_BY")
def get_conflicts(packages): return set(_env("FAKE_PISI_CONFLICTS")), set(), {}
def list_obsoleted(repo=None): return _env("FAKE_PISI_RETIRED")
def list_replaces(repo=None): return {"oldname": _env("FAKE_PISI_RENAMED")} if _env("FAKE_PISI_RENAMED") else {}
def get_takeback_plan(op): return [n + "-1.0-1-1-x86_64" for n in _env("FAKE_PISI_TAKEBACK_BACK")], _env("FAKE_PISI_TAKEBACK_REMOVES")
# Like the real one, add_repo takes a position and ignores it: a new repository is always the last.
def add_repo(name, url, at=None):
    import xml.etree.ElementTree as ET
    _log("add_repo", name, url)
    root = _repos()
    r = ET.SubElement(root, "Repo")
    for tag, text in (("Name", name), ("Url", url), ("Status", "active"), ("Media", "remote")):
        ET.SubElement(r, tag).text = text
    _save(root)
def remove_repo(name):
    _log("remove_repo", name)
    root = _repos()
    for r in root.findall("Repo"):
        if r.findtext("Name") == name: root.remove(r)
    _save(root)
def set_repo_activity(name, active):
    _log("set_repo_activity", name, active)
    root = _repos()
    for r in root.findall("Repo"):
        if r.findtext("Name") == name: r.find("Status").text = "active" if active else "inactive"
    _save(root)
def update_repo(name, force=False):
    from pisi import context
    _log("update_repo", name)
    folder = os.path.join(context.config.index_dir(), name)
    os.makedirs(folder, exist_ok=True)
    if os.environ.get("FAKE_PISI_OFFLINE"):
        raise pisi.Error("Error downloading 'eopkg-index.xml.xz'")
    with open(folder + "/eopkg-index.xml", "w") as f:
        f.write("new")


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
