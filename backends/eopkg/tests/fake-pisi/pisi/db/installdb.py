class _Pkg:
    def __init__(self, release):
        self.release = release


class InstallDB:
    """Everything is installed at release 10, unless pisi.api.install put a file in."""
    def has_package(self, name):
        return True

    def get_package(self, name):
        import pisi.api
        return _Pkg(pisi.api.INSTALLED_FROM_FILES.get(name, 10))
