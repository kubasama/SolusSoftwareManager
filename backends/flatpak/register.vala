/* Registers the Flatpak backend. With a test root (SOL_SM_ROOT) only if SOL_SM_WITH_FLATPAK is set. */
namespace SolSM.Fp {

    public void register (BackendRegistry reg, string? root) {
        if (root == null || Environment.get_variable ("SOL_SM_WITH_FLATPAK") != null)
            reg.register (new FlatpakBackend ());
    }
}
