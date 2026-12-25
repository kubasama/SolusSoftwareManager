/*
 * Text for the UI: sizes, versions, phases, times and origins. No GTK, so
 * it can be tested.
 */
namespace SolSM.App.Format {

    /* 1000-based, like eopkg. */
    public string size (int64 b) {
        if (b == 0) return "0 B";
        var a = b < 0 ? -b : b;
        string s = a >= 1000000000 ? "%.1f GB".printf (a / 1e9)
                 : a >= 1000000 ? "%.1f MB".printf (a / 1e6)
                 : a >= 1000 ? "%.0f KB".printf (a / 1e3)
                 : "%d B".printf ((int) a);
        return (b < 0 ? "−" : "") + s;
    }

    /* "160.0.1 → 161.0", or "1.0-1 → 1.0-2" if only the release changed. */
    public string version_change (Package p) {
        var a = p.installed_version ?? "?";
        var b = p.available_version ?? "?";
        if (a == b && p.installed_release != p.available_release)
            return "%s-%d → %s-%d".printf (a, p.installed_release, b, p.available_release);
        return "%s → %s".printf (a, b);
    }

    /* The button that installs p. An opened file can be another build of an installed package. */
    public string install_label (Package p) {
        switch (p.file_build) {
        case FileBuild.NEWER: return _("Update");
        case FileBuild.SAME:  return _("Reinstall");
        case FileBuild.OLDER: return _("Downgrade");
        default:              return _("Install");
        }
    }

    public string phase_label (Phase p) {
        switch (p) {
        case Phase.QUEUED:           return _("Waiting");
        case Phase.WAITING_FOR_LOCK: return _("Waiting for another package manager");
        case Phase.AUTHORIZING:      return _("Waiting for authorization");
        case Phase.DOWNLOADING:      return _("Downloading");
        case Phase.INSTALLING:       return _("Installing");
        case Phase.REMOVING:         return _("Removing");
        case Phase.CONFIGURING:      return _("Configuring");
        case Phase.BUILDING:         return _("Building");
        case Phase.CHECKING:         return _("Checking installed files");
        case Phase.FINISHED:         return _("Finished");
        case Phase.FAILED:           return _("Failed");
        case Phase.CANCELLED:        return _("Canceled");
        default:                     return "";
        }
    }

    /* Short origin label for badges: its kind's label, else where it comes from without the installation. */
    public string origin_label (Package p) {
        var kind = SourceKinds.option (SourceKinds.of (p));
        if (kind != null && kind.badge_label != "") return kind.badge_label;
        string name, scope;
        Scope.parse_source (p.origin ?? "", out name, out scope);
        return name;
    }

    /* A day, "Dec 12, 2026", from a Unix time. */
    public string date (int64 time) {
        return new DateTime.from_unix_local (time).format (_("%b %-d, %Y"));
    }

    /* The button that runs a maintenance task, and its confirmation. */
    public string task_action (TaskImpact impact) {
        switch (impact) {
        case TaskImpact.REVIEW: return _("Review…");
        case TaskImpact.REPAIR: case TaskImpact.INFORMATIONAL: return _("Check");
        case TaskImpact.RUN: return _("Run");
        default: return _("Clean Up");
        }
    }

    /* Section title on the Maintenance page. */
    public string task_category (TaskCategory c) {
        switch (c) {
        case TaskCategory.FREE_SPACE: return _("Free up space");
        case TaskCategory.REPAIR: return _("Check and repair");
        default: return _("Information");
        }
    }

    /* Short name of the tool behind a maintenance task, for its badge. */
    public string provider_label (Backend b) {
        return b.tool_name ();
    }

    /* "org.kde.Platform 6.9" for a Flatpak runtime. */
    public string runtime_label (Package p) {
        var key = UpdateGroup.runtime_key (p);
        var parts = key.split ("/");
        if (parts.length >= 3) return parts[0] + " " + parts[parts.length - 1];
        return p.name;
    }

    /* "just now", "at 14:05", "yesterday at 21:40", "on Nov 21 at 09:12" */
    public string when (DateTime t) {
        var now = new DateTime.now_local ();
        var diff = now.difference (t);
        if (diff < 2 * TimeSpan.MINUTE) return _("just now");
        if (t.format ("%F") == now.format ("%F")) return t.format (_("at %H:%M"));
        if (t.format ("%F") == now.add_days (-1).format ("%F")) return t.format (_("yesterday at %H:%M"));
        return t.format (_("on %b %-d at %H:%M"));
    }

    /* Download size for running text: "12.3 MB", "up to 12.3 MB", "12.3 MB + more" or "size unknown". */
    public string download_size (uint64 bytes, bool unknown, bool maximum) {
        if (bytes == 0 && unknown) return _("size unknown");
        if (unknown) return _("%s + more").printf (size ((int64) bytes));
        if (maximum) return _("up to %s").printf (size ((int64) bytes));
        return size ((int64) bytes);
    }

    /* The same as a value on its own, e.g. next to "Download": "Unknown", "Up to 12.3 MB". */
    public string download_total (uint64 bytes, bool unknown, bool maximum) {
        if (bytes == 0 && unknown) return _("Unknown");
        if (unknown) return _("%s + unknown").printf (size ((int64) bytes));
        if (maximum) return _("Up to %s").printf (size ((int64) bytes));
        return size ((int64) bytes);
    }

    /* The label of a fact on the details page. */
    public string fact_label (Fact f) {
        switch (f.kind) {
        case FactKind.PACKAGE:            return _("Package");
        case FactKind.RELEASED:           return _("Released");
        case FactKind.COMPONENT:          return _("Component");
        case FactKind.DEPENDENCIES:       return _("Dependencies");
        case FactKind.PACKAGER:           return _("Packager");
        case FactKind.MISSING:            return _("Missing");
        case FactKind.RECIPE:             return _("Recipe");
        case FactKind.BUILT_LOCALLY:      return _("Installed by");
        case FactKind.OWN:                return f.label;
        case FactKind.INSTALLATION:       return _("Installation");
        case FactKind.REMOTE:             return _("Remote");
        case FactKind.CONFINEMENT:        return _("Confinement");
        case FactKind.CHANNEL:            return _("Channel");
        case FactKind.REVISION:           return _("Revision");
        case FactKind.UPDATED_BY:         return _("Updated by");
        case FactKind.APPLIED_ON_RESTART: return _("Applied");
        default:                          return "";
        }
    }

    /* Its value: the backend's, or words for the kinds that have none. */
    public string fact_value (Fact f) {
        switch (f.kind) {
        case FactKind.BUILT_LOCALLY:      return _("building it on this computer from the vendor's download");
        case FactKind.APPLIED_ON_RESTART: return _("on the next restart");
        case FactKind.INSTALLATION:       return f.value == Scope.USER ? _("Current user") : _("System-wide");
        default:                          return f.value;
        }
    }

    /* A note in the confirmation dialog. */
    public string warning (PlanWarning w) {
        switch (w.kind) {
        case WarningKind.ALREADY_INSTALLED:      return _("%s is already installed").printf (w.arg (0));
        case WarningKind.NO_UPDATE:              return _("%s has no update").printf (w.arg (0));
        case WarningKind.NOT_INSTALLED:          return _("%s is not installed").printf (w.arg (0));
        case WarningKind.BASE_SYSTEM:
            return _("%s is part of the base system and can't be removed").printf (w.arg (0));
        case WarningKind.DEPENDENCY_UNAVAILABLE: return _("%s needs %s, which isn't available").printf (w.arg (0), w.arg (1));
        case WarningKind.DEPENDENCY_TOO_OLD:
            return _("%s needs %s release %d or newer").printf (w.arg (0), w.arg (1), int.parse (w.arg (2)));
        case WarningKind.NO_RECIPE:              return _("%s: no build recipe found, skipped").printf (w.arg (0));
        case WarningKind.BUILD_TOOL_MISSING:
            return _("Building needs %s, which isn't in any repository").printf (w.arg (0));
        case WarningKind.EXTRA_DOWNLOADS:        return _("Runtimes the apps need may be downloaded too.");
        case WarningKind.FULL_SYSTEM_ACCESS:
            return _("%s uses classic confinement: it has full access to the system, like a normal package.").printf (w.arg (0));
        case WarningKind.KEEP_POWERED:           return _("%s: keep the computer plugged in during the update.").printf (w.arg (0));
        case WarningKind.UNUSABLE_DURING_UPDATE: return _("%s can't be used while it updates.").printf (w.arg (0));
        case WarningKind.FROM_FILE:
            return _("%s is installed from the file %s.").printf (w.arg (0), w.arg (1));
        case WarningKind.THIRD_PARTY_SOURCE:
            return _("%s comes from %s, which is not part of the distribution.").printf (w.arg (0), w.arg (1));
        case WarningKind.RESTRICTED_SOURCE:
            return _("%s is from %s, which may have licensing restrictions or limited support.").printf (w.arg (0), w.arg (1));
        case WarningKind.ALSO_NEEDED:
            return _("The package manager needs more than was shown before: %s. Nothing was changed yet.").printf (string.joinv (", ", w.args));
        case WarningKind.OWN_TEXT:               return w.arg (0);
        default:                                 return string.joinv (" ", w.args);
        }
    }

    /* Why a package can't be removed, "" if it can. */
    public string removal_blocked (Package p) {
        switch (p.removal_block) {
        case RemovalBlock.BASE_SYSTEM: return _("Part of the base system.");
        default:                       return "";
        }
    }

    /* A progress step. Steps for another update group name it: "Building Third Party apps". */
    public string step_label (Phase phase, string? group_title) {
        if (group_title == null) return phase_label (phase);
        switch (phase) {
        case Phase.BUILDING:   return _("Building %s apps").printf (group_title);
        case Phase.INSTALLING: return _("Installing %s apps").printf (group_title);
        default:               return "%s (%s)".printf (phase_label (phase), group_title);
        }
    }
}
