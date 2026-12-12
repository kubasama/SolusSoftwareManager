/*
 * gtk-compat.vapi — the few GTK3 calls where valac's gtk+-3.0.vapi and newer
 * GTK headers (3.24.5x) disagree on C types, which GCC 15 flags. Same
 * functions, declared with the headers' exact types.
 */
namespace SolusSM.App.GtkCompat {
    [CCode (cname = "gtk_dialog_get_content_area", cheader_filename = "gtk/gtk.h")]
    public unowned Gtk.Widget dialog_content (Gtk.Dialog dialog);

    [CCode (cname = "gtk_info_bar_get_content_area", cheader_filename = "gtk/gtk.h")]
    public unowned Gtk.Widget infobar_content (Gtk.InfoBar bar);

    [CCode (cname = "gtk_application_set_accels_for_action", cheader_filename = "gtk/gtk.h")]
    public void set_accels (Gtk.Application app, string action,
        [CCode (array_length = false, array_null_terminated = true, type = "const gchar * const *")] string[] accels);

    [CCode (cname = "gtk_about_dialog_set_authors", cheader_filename = "gtk/gtk.h")]
    public void set_authors (Gtk.AboutDialog about,
        [CCode (array_length = false, array_null_terminated = true, type = "const gchar **")] string[] authors);

    /* Returns GtkWidget* in C (valac's vapi says HeaderBar). */
    [CCode (cname = "gtk_dialog_get_header_bar", cheader_filename = "gtk/gtk.h")]
    public unowned Gtk.Widget dialog_header_bar (Gtk.Dialog d);

    [CCode (cname = "gtk_menu_button_set_popover", cheader_filename = "gtk/gtk.h")]
    public void set_popover (Gtk.MenuButton button, Gtk.Widget? popover);
}
