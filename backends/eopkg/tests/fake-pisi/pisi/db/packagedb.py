class _Pkg:
    def __init__(self, release):
        self.release = release
        self.packageSize = 1_000_000
        self.installedSize = 5_000_000


class PackageDB:
    """google-chrome-stable is not in any repo; mesalib's repo release is newer."""
    def has_package(self, name):
        return name != "google-chrome-stable"

    def get_package(self, name):
        return _Pkg(11 if name == "mesalib" else 10)
