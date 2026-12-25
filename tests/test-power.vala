/* The low battery warning, from a made-up /sys/class/power_supply. */
using SolSM.App;
using SolSM.Test;

void supply (string dir, string name, string type, string status = "", string capacity = "", string scope = "") {
    var d = Path.build_filename (dir, name);
    DirUtils.create_with_parents (d, 0755);
    try {
        FileUtils.set_contents (Path.build_filename (d, "type"), type + "\n");
        FileUtils.set_contents (Path.build_filename (d, "status"), status + "\n");
        FileUtils.set_contents (Path.build_filename (d, "capacity"), capacity + "\n");
        if (scope != "") FileUtils.set_contents (Path.build_filename (d, "scope"), scope + "\n");
    } catch (Error e) { check (false, e.message); }
}

int main () {
    string dir = "";
    try { dir = DirUtils.make_tmp ("sol-sm-power-XXXXXX"); } catch (Error e) { return 1; }
    check (Power.low_battery (dir + "/none") == -1, "no power information");
    supply (dir, "AC", "Mains");
    check (Power.low_battery (dir) == -1, "a desktop");
    supply (dir, "mouse", "Battery", "Discharging", "5", "Device");
    check (Power.low_battery (dir) == -1, "a mouse's battery doesn't count");
    supply (dir, "BAT0", "Battery", "Discharging", "12");
    check (Power.low_battery (dir) == 12, "12 % left");
    supply (dir, "BAT0", "Battery", "Discharging", "80");
    check (Power.low_battery (dir) == -1, "80 % left");
    supply (dir, "BAT0", "Battery", "Charging", "12");
    check (Power.low_battery (dir) == -1, "charging");
    return finish ("power");
}
