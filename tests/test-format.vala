/* Text for the UI: sizes and download totals. */
using SolusSM;
using SolusSM.App;
using SolusSM.Test;

int main () {
    Intl.setlocale (LocaleCategory.ALL, "C");

    check (Format.size (0) == "0 B", "zero");
    check (Format.size (999) == "999 B", "bytes: " + Format.size (999));
    check (Format.size (180300000) == "180.3 MB", "MB: " + Format.size (180300000));
    check (Format.size (-2500000000) == "−2.5 GB", "negative GB: " + Format.size (-2500000000));

    // The Updates footer, and the same totals as the plan dialog shows them.
    check (Format.download_size (0, true, false) == "size unknown", "footer unknown");
    check (Format.download_size (180300000, false, true) == "up to 180.3 MB",
           "footer maximum: " + Format.download_size (180300000, false, true));
    check (Format.download_size (1000000, true, false) == "1.0 MB + more", "footer partly unknown");
    check (Format.download_total (180300000, false, true) == "Up to 180.3 MB", "dialog maximum");
    check (Format.download_total (0, true, false) == "Unknown", "dialog unknown");

    var p = new Package (new PackageRef ("eopkg", "zlib"), SourceKind.SYSTEM, "zlib");
    p.installed_version = "1.3";
    p.available_version = "1.3";
    p.installed_release = 30;
    p.available_release = 31;
    check (Format.version_change (p) == "1.3-30 → 1.3-31", "release-only change: " + Format.version_change (p));

    p.origin = ORIGIN_THIRD_PARTY;
    check (Format.origin_label (p) == "third party", "third party label");
    // Backends give kinds, the UI the words.
    check (Format.warning (new PlanWarning (WarningKind.DEPENDENCY_TOO_OLD, { "gimp", "babl", "42" }))
           == "gimp needs babl release 42 or newer", "warning with a number");
    check (Format.warning (new PlanWarning (WarningKind.FULL_SYSTEM_ACCESS, { "code" })).has_prefix ("code uses classic"),
           "classic confinement warning");
    check (Format.fact_value (new Fact (FactKind.INSTALLATION, Scope.USER)) == "Current user", "user installation");
    check (Format.fact_label (FactKind.APPLIED_ON_RESTART) == "Applied"
           && Format.fact_value (new Fact (FactKind.APPLIED_ON_RESTART)) == "on the next restart", "valueless fact");
    var base_pkg = new Package (new PackageRef ("eopkg", "glibc"), SourceKind.SYSTEM, "glibc");
    check (Format.removal_blocked (base_pkg) == "", "removable by default");
    base_pkg.removal_block = RemovalBlock.BASE_SYSTEM;
    check (Format.removal_blocked (base_pkg) == "Part of the base system.", "base system reason");
    check (Format.step_label (Phase.BUILDING, "Third Party") == "Building Third Party apps", "group step label");
    check (Format.step_label (Phase.INSTALLING, null) == "Installing", "own step label");
    return finish ("format");
}
