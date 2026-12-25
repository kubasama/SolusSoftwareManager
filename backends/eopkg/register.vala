/* Registers the eopkg backend (see app/registrars.vala.in). SOL_SM_ROOT points it at a test system. */
namespace SolSM.Eopkg {

    public void register (BackendRegistry reg, string? root) {
        reg.register (new EopkgBackend (root ?? "/"));
    }
}
