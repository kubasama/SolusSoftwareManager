/*
 * The last Updates list, saved to ~/.cache/solus-sm/updates.json so it can
 * be shown while the package databases load. Both the app and the background
 * check save it. After a background check, the notifier also touches
 * background-check, which a running app watches to reload.
 */
namespace SolusSM.App.Snapshot {

    private string path () {
        return Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", "updates.json");
    }

    /* Changed after every background check. */
    public string check_stamp_path () {
        return Path.build_filename (Environment.get_user_cache_dir (), "solus-sm", "background-check");
    }

    /* Tells a running app that the package lists may have changed. */
    public void mark_background_check () {
        try {
            DirUtils.create_with_parents (Path.get_dirname (check_stamp_path ()), 0755);
            FileUtils.set_contents (check_stamp_path (), (get_real_time () / 1000000).to_string () + "\n");
        } catch (Error e) {
            debug ("background check not marked: %s", e.message);
        }
    }

    /* Only simple properties are saved automatically. Arrays are handled separately. */
    private bool simple (ParamSpec ps) {
        var t = ps.value_type;
        return t == typeof (string) || t == typeof (bool) || t == typeof (int) || t == typeof (int64)
            || t == typeof (uint64) || t.is_enum ();
    }

    public void save (GenericArray<Package> updates) {
        var b = new Json.Builder ();
        b.begin_array ();
        foreach (var p in updates) {
            b.begin_object ();
            b.set_member_name ("backend").add_string_value (p.pkg_ref.backend_id);
            b.set_member_name ("id").add_string_value (p.pkg_ref.id);
            foreach (var ps in ((ObjectClass) typeof (Package).class_ref ()).list_properties ()) {
                if (!simple (ps) || (ps.flags & ParamFlags.READABLE) == 0) continue;
                var v = Value (ps.value_type);
                p.get_property (ps.name, ref v);
                b.set_member_name (ps.name);
                var t = ps.value_type;
                if (t == typeof (string)) {
                    var s = v.get_string ();
                    if (s == null) b.add_null_value (); else b.add_string_value (s);
                }
                else if (t == typeof (bool)) b.add_boolean_value (v.get_boolean ());
                else if (t == typeof (int)) b.add_int_value (v.get_int ());
                else if (t == typeof (int64)) b.add_int_value (v.get_int64 ());
                else if (t == typeof (uint64)) b.add_int_value ((int64) v.get_uint64 ());
                else b.add_int_value (v.get_enum ());
            }
            b.end_object ();
        }
        b.end_array ();
        var g = new Json.Generator ();
        g.set_root (b.get_root ());
        try {
            DirUtils.create_with_parents (Path.get_dirname (path ()), 0755);
            FileUtils.set_contents (path (), g.to_data (null));
        } catch (Error e) {
            debug ("snapshot not saved: %s", e.message);
        }
    }

    /* null if there is none or it can't be read. */
    public GenericArray<Package>? load () {
        var parser = new Json.Parser ();
        try {
            parser.load_from_file (path ());
        } catch (Error e) {
            return null;
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.ARRAY) return null;
        var r = new GenericArray<Package> ();
        var klass = (ObjectClass) typeof (Package).class_ref ();
        foreach (var n in root.get_array ().get_elements ()) {
            var o = n.get_object ();
            if (o == null || !o.has_member ("backend") || !o.has_member ("id") || !o.has_member ("name")) continue;
            var src = o.has_member ("source") ? (SourceKind) o.get_int_member ("source") : SourceKind.SYSTEM;
            var p = new Package (new PackageRef (o.get_string_member ("backend"), o.get_string_member ("id")),
                                 src, o.get_string_member ("name"));
            foreach (var ps in klass.list_properties ()) {
                if (!simple (ps) || (ps.flags & ParamFlags.WRITABLE) == 0 || (ps.flags & ParamFlags.CONSTRUCT_ONLY) != 0) continue;
                if (!o.has_member (ps.name)) continue;
                var m = o.get_member (ps.name);
                var t = ps.value_type;
                var v = Value (t);
                if (t == typeof (string)) { if (m.is_null ()) continue; v.set_string (m.get_string ()); }
                else if (t == typeof (bool)) v.set_boolean (m.get_boolean ());
                else if (t == typeof (int)) v.set_int ((int) m.get_int ());
                else if (t == typeof (int64)) v.set_int64 (m.get_int ());
                else if (t == typeof (uint64)) v.set_uint64 ((uint64) m.get_int ());
                else v.set_enum ((int) m.get_int ());
                p.set_property (ps.name, v);
            }
            r.add (p);
        }
        return r;
    }
}
