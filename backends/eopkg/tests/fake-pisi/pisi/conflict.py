import os


def calculate_conflicts(order, packagedb):
    return {x for x in os.environ.get("FAKE_PISI_FILE_CONFLICTS", "").split(",") if x}, set(), {}
