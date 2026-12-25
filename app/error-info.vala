/* Turns an error and the operation's log into a message, a hint and an action. */
namespace SolSM.App {

    public enum ErrorAction { NONE, RETRY, MAINTENANCE, UPDATES }

    public class ErrorInfo : Object {
        public string title = _("Something went wrong");
        public string message = "";
        public string hint = "";
        public bool cancelled = false;
        public ErrorAction action = ErrorAction.RETRY;
        /* The log line with the cause, if found. */
        public string? cause = null;

        /* One kind of failure: what it's called, what to do, and words that give it away. */
        private class Rule {
            public string title;
            public string hint;
            public ErrorAction action;
            public Regex? words;

            public Rule (string title, string hint, ErrorAction action, string[] needles) {
                this.title = title;
                this.hint = hint;
                this.action = action;
                // Whole words only, so a package such as "openssl" isn't an SSL error.
                string[] alts = {};
                foreach (var n in needles) alts += Regex.escape_string (n);
                try {
                    words = new Regex ("(?<![a-z0-9])(?:%s)(?![a-z0-9])".printf (string.joinv ("|", alts)),
                                       RegexCompileFlags.OPTIMIZE);
                } catch (RegexError e) {
                    words = null;
                }
            }

            public bool matches (string text) {
                return words != null && words.match (text);
            }
        }

        private static Rule[]? rules = null;

        /* In order: the first rule that matches wins. */
        private static unowned Rule[] all_rules () {
            if (rules == null) rules = {
                new Rule (_("Not enough disk space"), _("Free up space and try again."), ErrorAction.MAINTENANCE,
                          { "no space left", "enospc", "not enough space", "not enough free space", "disk full", "insufficient space",
                            "disk quota exceeded" }),
                new Rule (_("Another package manager is busy"), _("Wait for it to finish and try again."), ErrorAction.RETRY,
                          { "locked", "another instance", "database is locked", "snap-change-conflict",
                            "change in progress" }),
                new Rule (_("Couldn't reach the server"), _("No internet connection, or the server is down."), ErrorAction.RETRY,
                          { "could not resolve", "temporary failure in name resolution", "name or service not known",
                            "network is unreachable", "connection refused", "connection timed out", "timed out",
                            "urlopen error", "failed to fetch", "couldn't connect", "could not connect",
                            "no route to host", "connection reset", "ssl error", "certificate verify failed",
                            "certificate has expired" }),
                new Rule (_("A download is damaged"), _("Clear the package cache and try again."), ErrorAction.MAINTENANCE,
                          { "hash mismatch", "checksum mismatch", "checksum error", "sha1sum", "sha256 mismatch",
                            "corrupt", "corrupted", "bad zip", "invalid archive", "crc error" }),
                new Rule (_("Packages conflict"), _("Remove one of them and try again."), ErrorAction.NONE,
                          { "conflict", "conflicts", "conflicting" }),
                new Rule (_("A package couldn't be found"), _("Check for updates and try again."), ErrorAction.UPDATES,
                          { "not found in", "no such package", "not available in", "is not available" }),
                new Rule (_("Missing dependencies"), _("The pending updates are needed first."), ErrorAction.UPDATES,
                          { "dependency", "dependencies", "depends on", "unsatisfied" }),
                new Rule (_("Couldn't write to the disk"), _("The disk is read-only or failing."), ErrorAction.NONE,
                          { "read-only file system", "permission denied", "input/output error" })
            };
            return rules;
        }

        /* Log lines that report a failure. Other lines are progress and package names. */
        private static bool reports_failure (string lower) {
            if (lower.has_prefix ("[error]") || lower.has_prefix ("[warning]") || "error" in lower
                || "failed" in lower || "errno" in lower)
                return true;
            foreach (unowned Rule r in all_rules ()) if (r.matches (lower)) return true;
            return false;
        }

        public static ErrorInfo explain (Error e, string[] log = {}) {
            var info = new ErrorInfo ();
            info.message = e.message;

            // The helper's message is often generic, the cause is in the last lines of the log.
            var text = new StringBuilder (e.message.down ());
            for (int i = log.length - 1; i >= 0 && i >= log.length - 40; i--) {
                var l = log[i];
                var ll = l.down ();
                if (!reports_failure (ll)) continue;
                if (info.cause == null) info.cause = l.has_prefix ("[error] ") ? l.substring (8) : l;
                text.append_c ('\n').append (ll);
            }
            var all = text.str;

            // The kind of error decides first. The words only for generic ones.
            if (e is BackendError.NOT_AUTHORIZED) {
                info.title = _("Canceled");
                info.message = _("Authorization was canceled. Nothing was changed.");
                info.cancelled = true;
                info.action = ErrorAction.NONE;
                return info;
            }
            if (e is IOError.CANCELLED) {
                info.title = _("Canceled");
                info.message = "";
                info.cancelled = true;
                info.action = ErrorAction.NONE;
                return info;
            }
            if (e is BackendError.UNSURE) {
                info.title = _("Stopped to be safe");
                info.action = ErrorAction.NONE;
                return info;
            }
            if (e is BackendError.PLAN_CHANGED) {
                info.title = _("Canceled");
                info.message = _("The longer list of changes was not confirmed, so none of it was done.");
                info.cancelled = true;
                info.action = ErrorAction.NONE;
                return info;
            }
            unowned Rule? hit = null;
            foreach (unowned Rule r in all_rules ()) {
                if (r.matches (all)) { hit = r; break; }
            }
            // Typed errors win over a later rule, as they did before.
            if (e is BackendError.LOCKED && (hit == null || hit.action != ErrorAction.MAINTENANCE)) hit = all_rules ()[1];
            else if (e is BackendError.NOT_FOUND && hit == null) hit = all_rules ()[5];
            if (hit != null) {
                info.title = hit.title;
                info.hint = hit.hint;
                info.action = hit.action;
            }
            return info;
        }
    }
}
