import os


class _Dep:
    def __init__(self, name): self.package = name
    def __str__(self): return self.package
    def satisfied_by_installed(self):
        import pisi.api
        return self.package in pisi.api._INSTALLED
    def satisfied_by_dict_repo(self, d): return self.package in d
    def satisfied_by_repo(self): return self.package != "nowhere"


class Package:
    """Named by its file. FAKE_PISI_FILE_NEEDS: what every file depends on."""
    def __init__(self, path):
        class Info:
            name = os.path.basename(path)[:-len(".eopkg")].rsplit("-", 4)[0]
            installedSize = 1000
            replaces = []
            def runtimeDependencies(self):
                return [_Dep(x) for x in os.environ.get("FAKE_PISI_FILE_NEEDS", "").split(",") if x]
        self.metadata = type("Metadata", (), {"package": Info()})
    def read(self): pass
