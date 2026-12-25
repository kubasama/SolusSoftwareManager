import os


class _Pkg:
    def __init__(self, name, release):
        self.release = release
        self.installedSize = 4_000_000
        self.partOf = "system.base" if name in os.environ.get("FAKE_PISI_BASE", "").split(",") else "system.utils"


class InstallDB:
    """Everything installed is at release 10, unless pisi.api.install put a file in."""
    def has_package(self, name):
        import pisi.api
        return name in pisi.api._INSTALLED

    def get_package(self, name):
        import pisi.api
        return _Pkg(name, pisi.api.INSTALLED_FROM_FILES.get(name, 10))
