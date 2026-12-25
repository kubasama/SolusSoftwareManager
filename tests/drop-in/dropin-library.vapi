/* Stands for a library whose vapi only this backend has. */
[CCode (cheader_filename = "glib.h")]
namespace DropInLibrary {
    [CCode (cname = "g_get_monotonic_time")]
    public int64 now ();
}
