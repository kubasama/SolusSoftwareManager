/*
 * compat.vapi — bindings with the exact C types newer GLib uses.
 * GLib 2.90 declares g_subprocess_newv (const gchar * const *argv, ...);
 * valac's gio vapi still passes gchar**, which GCC 15 warns about.
 */
[CCode (cheader_filename = "gio/gio.h")]
namespace SolusSM.Compat {
    [CCode (cname = "g_subprocess_newv")]
    public GLib.Subprocess subprocess_newv (
        [CCode (array_length = false, array_null_terminated = true, type = "const gchar * const *")] string[] argv,
        GLib.SubprocessFlags flags) throws GLib.Error;

    [CCode (cname = "g_subprocess_launcher_spawnv")]
    public GLib.Subprocess launcher_spawnv (GLib.SubprocessLauncher launcher,
        [CCode (array_length = false, array_null_terminated = true, type = "const gchar * const *")] string[] argv)
        throws GLib.Error;
}
