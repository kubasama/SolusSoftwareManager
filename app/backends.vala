/* Registers the backends that were built. SOL_SM_ROOT points them at a test system. */
namespace SolSM.App.Backends {

    public BackendRegistry create_registry () {
        var reg = new BackendRegistry ();
#if MOCK_BACKENDS
        // sol-sm-mock uses fake data, for UI work and the smoke test.
        reg.register (Mock.solus_demo ());
        reg.register (Mock.flatpak_demo ());
        reg.register (Mock.snap_demo ());
        reg.register (Mock.firmware_demo ());
#else
        register_backends (reg, Environment.get_variable ("SOL_SM_ROOT"));
#endif
        register_notes (reg);
        SourceKinds.load (reg);
        return reg;
    }
}
