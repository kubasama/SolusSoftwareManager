/* The battery, for a warning before long changes. */
namespace SolSM.App.Power {

    public const string SUPPLIES = "/sys/class/power_supply";
    private const int LOW = 30;

    /* Percent left if it runs on a battery with less than 30 %, otherwise -1. */
    public int low_battery (string dir_path = SUPPLIES) {
        int least = -1;
        try {
            var dir = Dir.open (dir_path);
            string? name;
            while ((name = dir.read_name ()) != null) {
                // "Device": the battery of a mouse or headset.
                if (read (dir_path, name, "type") != "Battery" || read (dir_path, name, "scope") == "Device") continue;
                if (read (dir_path, name, "status") != "Discharging") return -1;
                var left = read (dir_path, name, "capacity");
                if (left != "") least = int.max (least, int.parse (left));
            }
        } catch (Error e) { }
        return least < LOW ? least : -1;
    }

    private string read (string dir, string supply, string what) {
        string s;
        try {
            FileUtils.get_contents (Path.build_filename (dir, supply, what), out s);
        } catch (Error e) {
            return "";
        }
        return s.strip ();
    }
}
