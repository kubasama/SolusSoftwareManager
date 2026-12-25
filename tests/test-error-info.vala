/* Titles and actions for common errors. */
using SolSM;
using SolSM.App;
using SolSM.Test;

ErrorInfo ex (Error e, string[] log = {}) { return ErrorInfo.explain (e, log); }

int main () {
    var generic = new BackendError.FAILED ("eopkg failed (exit 1)");

    var i = ex (generic, { "Downloading firefox", "[error] [Errno 28] No space left on device: '/var/cache/eopkg/packages/x.eopkg'" });
    check (i.title == "Not enough disk space" && i.action == ErrorAction.MAINTENANCE, "ENOSPC from the log: " + i.title);
    check (i.cause != null && "No space" in i.cause, "the log line is shown as the cause");

    // Said by the eopkg helper before it starts, and by snapd.
    string[] full = { "Not enough free space for /usr: 900 MB needed, 200 MB free. Nothing was changed",
                      "insufficient space in \"/var/lib/snapd\" to perform \"install\" change for the following snaps: vlc" };
    foreach (var said in full) {
        i = ex (new BackendError.FAILED ("%s", said));
        check (i.title == "Not enough disk space" && i.message == said && i.action == ErrorAction.MAINTENANCE, "space: " + said);
    }

    i = ex (new BackendError.NOT_AUTHORIZED ("dismissed"));
    check (i.cancelled && i.action == ErrorAction.NONE && i.title == "Canceled", "cancelled auth");

    i = ex (new BackendError.LOCKED ("eopkg is locked"));
    check (i.title == "Another package manager is busy" && i.action == ErrorAction.RETRY, "lock");

    i = ex (generic, { "<urlopen error [Errno -3] Temporary failure in name resolution>" });
    check (i.title == "Couldn't reach the server" && i.action == ErrorAction.RETRY, "network: " + i.title);

    i = ex (generic, { "Hash mismatch for package firefox" });
    check (i.title == "A download is damaged" && i.action == ErrorAction.MAINTENANCE, "checksum");

    i = ex (new BackendError.NOT_FOUND ("no such package: foo"));
    check (i.action == ErrorAction.UPDATES, "missing package -> check for updates");

    i = ex (new BackendError.FAILED ("snap \"spotify\" has \"refresh-snap\" change in progress"));
    check (i.title == "Another package manager is busy", "snap change conflict: " + i.title);

    // Package names in the log are not causes.
    i = ex (generic, { "Downloading openssl", "Installing libcrc32c", "[error] eopkg exited with 1" });
    check (i.title == "Something went wrong", "package names don't match rules: " + i.title);
    i = ex (generic, { "[error] SSL error: certificate verify failed" });
    check (i.title == "Couldn't reach the server", "a real SSL error still matches: " + i.title);

    i = ex (new BackendError.FAILED ("weird thing"));
    check (i.title == "Something went wrong" && i.message == "weird thing" && i.action == ErrorAction.RETRY, "unknown keeps the message");
    return finish ("error-info");
}
