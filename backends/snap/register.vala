/* Registers the Snap backend; it is available only while snapd runs. */
namespace SolSM.Snap {

    public void register (BackendRegistry reg, string? root) {
        if (root == null || Environment.get_variable ("SOL_SM_SNAPD_SOCKET") != null)
            reg.register (new SnapBackend ());
    }
}
