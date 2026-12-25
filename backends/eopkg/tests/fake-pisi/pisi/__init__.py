"""Stand-in for eopkg's pisi package, just enough for sol-sm-helper tests.
Every API call is appended to $FAKE_PISI_LOG; $FAKE_PISI_LOCKED simulates a
running eopkg."""
import os

__version__ = os.environ.get("FAKE_PISI_VERSION", "6.0.1")


def translate(s):
    # Like a translated eopkg: questions must be recognized in any language.
    return "[pl] " + s


class Error(Exception):
    pass
