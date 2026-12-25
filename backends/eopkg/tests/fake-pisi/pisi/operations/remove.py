import os


def plan_autoremove_all():
    return None, [x for x in os.environ.get("FAKE_PISI_ORPHANS", "").split(",") if x]
