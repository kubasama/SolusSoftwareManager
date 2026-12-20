/* Registers the backends that were built. SOLUS_SM_ROOT points them at a test system. */
namespace SolusSM.App.Backends {

    public BackendRegistry create_registry () {
        var reg = new BackendRegistry ();
#if MOCK_BACKENDS
        // solus-sm-mock uses fake data, for UI work and the smoke test.
        var solus = Mock.solus_demo ();
#if HAVE_SYNC_NOTES
        solus.notes_provider = new SyncNotesProvider ();
#endif
        reg.register (solus);
        reg.register (Mock.flatpak_demo ());
        reg.register (Mock.snap_demo ());
        reg.register (Mock.firmware_demo ());
        return reg;
#else
        var root = Environment.get_variable ("SOLUS_SM_ROOT");

#if HAVE_EOPKG
        var eopkg = new Eopkg.EopkgBackend (root ?? "/");
#if HAVE_THIRD_PARTY
        eopkg.add_origin_provider (root == null
            ? new ThirdParty.Recipes ()
            : new ThirdParty.Recipes (Path.build_filename (root, "3rd-party")));
#endif
#if HAVE_SYNC_NOTES
        eopkg.notes_provider = new SyncNotesProvider ();
#endif
        reg.register (eopkg);
#endif
        // Backends that register themselves (see registrars.vala.in).
        register_plugins (reg, root);
#if HAVE_FLATPAK
        // With a test root, real Flatpak installations are left out unless SOLUS_SM_WITH_FLATPAK=1.
        if (root == null || Environment.get_variable ("SOLUS_SM_WITH_FLATPAK") != null)
            reg.register (new Fp.FlatpakBackend ());
#endif
#if HAVE_SNAP
        // Only when snapd is running.
        if (root == null || Environment.get_variable ("SOLUS_SM_SNAPD_SOCKET") != null)
            reg.register (new Snap.SnapBackend ());
#endif
#if HAVE_FIRMWARE
        // Only when fwupdmgr is installed.
        if (root == null || Environment.get_variable ("SOLUS_SM_FWUPDMGR") != null) {
            var fw = new Firmware.FwupdBackend ();
            if (fw.is_available ()) reg.register (fw);
        }
#endif
        return reg;
#endif
    }
}
