"""eopkg's folders under $FAKE_PISI_STATE, or a temporary one: the repository list and the indexes."""
import atexit, os, shutil, tempfile

locked = False


class const:
    repos = "repos"


class config:
    options = {}
    _root = None

    @classmethod
    def _dir(cls, name):
        if cls._root is None:
            cls._root = os.environ.get("FAKE_PISI_STATE")
            if cls._root is None:
                cls._root = tempfile.mkdtemp()
                pid = os.getpid()
                atexit.register(lambda: os.getpid() == pid and shutil.rmtree(cls._root))
        path = os.path.join(cls._root, name)
        os.makedirs(path, exist_ok=True)
        return path

    @classmethod
    def lock_dir(cls): return cls._dir("lock")
    @classmethod
    def index_dir(cls): return cls._dir("index")
    @classmethod
    def info_dir(cls):
        path = cls._dir("info")
        if not os.path.exists(path + "/repos"):
            with open(path + "/repos", "w") as f:
                f.write("<REPOS>" + "".join(
                    f"<Repo><Name>{n}</Name><Url>https://cdn.getsol.us/repo/{n}/eopkg-index.xml.xz</Url>"
                    "<Status>active</Status><Media>remote</Media></Repo>" for n in ("Solus", "Extra")) + "</REPOS>\n")
        return path

    @classmethod
    def set_option(cls, name, value): cls.options[name] = value
