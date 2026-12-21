/* Registers the eopkg backend (see app/registrars.vala.in). SOLUS_SM_ROOT points it at a test system. */
namespace SolusSM.Eopkg {

    public void register (BackendRegistry reg, string? root) {
        reg.register (new EopkgBackend (root ?? "/"));
    }
}
