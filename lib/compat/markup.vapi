/*
 * markup.vapi — GMarkup binding with the correct C types.
 *
 * glib-2.0.vapi declares the start_element callback's attribute arrays as
 * gchar** while GLib's struct says const gchar**. Newer GCC (15+) warns on
 * every parser and ignores the usual ways to silence it. Declaring our own
 * delegates with type = "const gchar**" makes valac emit matching wrappers,
 * so there is nothing to warn about.
 */
namespace SolusSM.Markup {

    [CCode (has_typedef = false)]
    public delegate void StartFunc (GLib.MarkupParseContext context, string element_name,
        [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] attribute_names,
        [CCode (array_length = false, array_null_terminated = true, type = "const gchar**")] string[] attribute_values)
        throws GLib.MarkupError;

    [CCode (has_typedef = false)]
    public delegate void EndFunc (GLib.MarkupParseContext context, string element_name) throws GLib.MarkupError;

    [CCode (has_typedef = false)]
    public delegate void TextFunc (GLib.MarkupParseContext context, string text, size_t text_len) throws GLib.MarkupError;

    [CCode (cname = "GMarkupParser", has_type_id = false)]
    public struct Parser {
        [CCode (delegate_target = false)]
        public unowned StartFunc start_element;
        [CCode (delegate_target = false)]
        public unowned EndFunc end_element;
        [CCode (delegate_target = false)]
        public unowned TextFunc text;
        public void* passthrough;
        public void* error;
    }

    [CCode (cname = "g_markup_parse_context_new")]
    public GLib.MarkupParseContext new_context (Parser parser, GLib.MarkupParseFlags flags,
                                                  void* user_data, GLib.DestroyNotify? user_data_dnotify);
}
