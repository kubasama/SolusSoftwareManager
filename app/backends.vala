/* Registers the backends that were built. SOLUS_SM_ROOT points them at a test system. */
namespace SolusSM.App.Backends {

    public BackendRegistry create_registry () {
        var reg = new BackendRegistry ();
        var root = Environment.get_variable ("SOLUS_SM_ROOT");
#if MOCK_BACKENDS
        // solus-sm-mock uses fake data, for UI work and the smoke test.
        reg.register (Mock.solus_demo ());
        reg.register (Mock.flatpak_demo ());
        reg.register (Mock.snap_demo ());
        reg.register (Mock.firmware_demo ());
        register_extensions (reg, root);
#else
        register_all (reg, root);
#endif
        SourceKinds.load (reg);
        return reg;
    }
}
