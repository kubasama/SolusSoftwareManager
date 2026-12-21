/* Registers the Snap backend; it is available only while snapd runs. */
namespace SolusSM.Snap {

    public void register (BackendRegistry reg, string? root) {
        if (root == null || Environment.get_variable ("SOLUS_SM_SNAPD_SOCKET") != null)
            reg.register (new SnapBackend ());
    }
}
