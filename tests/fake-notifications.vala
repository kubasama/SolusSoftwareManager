/* A notification server for the notifier test. Logs to $FAKE_NOTIFY_LOG and clicks each notification. */
[DBus (name = "org.freedesktop.Notifications")]
public class FakeNotifications : Object {
    public signal void action_invoked (uint32 id, string action_key);
    public signal void notification_closed (uint32 id, uint32 reason);
    private uint32 next = 1;

    [DBus (name = "Notify")]
    public uint32 send (string app_name, uint32 replaces_id, string app_icon, string summary, string body,
                          string[] actions, HashTable<string, Variant> hints, int32 expire_timeout) throws Error {
        var id = replaces_id != 0 ? replaces_id : next++;
        var entry = hints.lookup ("desktop-entry");
        var line = "%s|%s|%s|%s|%s\n".printf (app_name, app_icon, summary, body, entry != null ? entry.get_string () : "");
        var f = FileStream.open (Environment.get_variable ("FAKE_NOTIFY_LOG"), "a");
        f.puts (line);
        f = null;
        Timeout.add (100, () => { action_invoked (id, "default"); return Source.REMOVE; });
        return id;
    }

    public void close_notification (uint32 id) throws Error {
        notification_closed (id, 3);
    }

    public void get_server_information (out string name, out string vendor, out string version, out string spec) throws Error {
        name = "fake"; vendor = "test"; version = "1"; spec = "1.2";
    }
}

int main () {
    // Bus.own_name callbacks cause GCC 15 -Waddress warnings.
    try {
        var conn = Bus.get_sync (BusType.SESSION);
        conn.register_object ("/org/freedesktop/Notifications", new FakeNotifications ());
        conn.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                        new Variant ("(su)", "org.freedesktop.Notifications", 0), null, DBusCallFlags.NONE, -1);
    } catch (Error e) {
        error ("%s", e.message);
    }
    new MainLoop ().run ();
    return 0;
}
