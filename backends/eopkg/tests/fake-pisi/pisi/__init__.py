"""Stand-in for eopkg's pisi package, just enough for solus-sm-helper tests.
Every API call is appended to $FAKE_PISI_LOG; $FAKE_PISI_LOCKED simulates a
running eopkg."""
class Error(Exception):
    pass
