/* Lenient reads from JSON replies (snapd, fwupdmgr, the eopkg helper). */
namespace SolusSM.JsonUtil {

    /* A string member, or a number as text. `fallback` if missing, null or another type. */
    public string str (Json.Object? o, string member, string fallback = "") {
        if (o == null || !o.has_member (member) || o.get_null_member (member)) return fallback;
        var n = o.get_member (member);
        if (n.get_node_type () != Json.NodeType.VALUE) return fallback;
        var t = n.get_value_type ();
        if (t == typeof (string)) return n.get_string ();
        if (t == typeof (int64)) return n.get_int ().to_string ();
        return fallback;
    }

    /* A number member, 0 if missing or not a number. */
    public uint64 num (Json.Object? o, string member) {
        if (o == null || !o.has_member (member) || o.get_null_member (member)) return 0;
        var n = o.get_member (member);
        if (n.get_node_type () != Json.NodeType.VALUE || n.get_value_type () != typeof (int64)) return 0;
        return (uint64) n.get_int ();
    }

    /* A boolean, also when sent as "true"/"false" (older fwupd). */
    public bool boolean (Json.Object? o, string member, bool fallback = false) {
        if (o == null || !o.has_member (member) || o.get_null_member (member)) return fallback;
        var n = o.get_member (member);
        if (n.get_node_type () != Json.NodeType.VALUE) return fallback;
        if (n.get_value_type () == typeof (bool)) return n.get_boolean ();
        if (n.get_value_type () == typeof (string)) return n.get_string () == "true";
        return fallback;
    }

    /* The strings of an array member, empty if missing. Other elements are skipped. */
    public string[] strings (Json.Object? o, string member) {
        string[] r = {};
        if (o == null || !o.has_member (member)) return r;
        var n = o.get_member (member);
        if (n.get_node_type () != Json.NodeType.ARRAY) return r;
        foreach (var e in n.get_array ().get_elements ())
            if (e.get_node_type () == Json.NodeType.VALUE && e.get_value_type () == typeof (string)) r += e.get_string ();
        return r;
    }

    /* Whether an array member holds `value`, like fwupd's "Flags". */
    public bool has (Json.Object? o, string member, string value) {
        foreach (var s in strings (o, member)) if (s == value) return true;
        return false;
    }

    /* The objects of an array member, empty if missing. */
    public GenericArray<Json.Object> objects (Json.Object? o, string member) {
        var r = new GenericArray<Json.Object> ();
        if (o == null || !o.has_member (member)) return r;
        var n = o.get_member (member);
        if (n.get_node_type () != Json.NodeType.ARRAY) return r;
        foreach (var e in n.get_array ().get_elements ())
            if (e.get_node_type () == Json.NodeType.OBJECT) r.add (e.get_object ());
        return r;
    }

    /* Parses text that must be a JSON object. */
    public Json.Object parse_object (string text) throws Error {
        var p = new Json.Parser ();
        p.load_from_data (text, -1);
        var root = p.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            throw new BackendError.FAILED ("expected a JSON object");
        return root.get_object ();
    }
}
