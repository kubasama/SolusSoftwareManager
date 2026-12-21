/* Registers the Flatpak backend. With a test root (SOLUS_SM_ROOT) only if SOLUS_SM_WITH_FLATPAK is set. */
namespace SolusSM.Fp {

    public void register (BackendRegistry reg, string? root) {
        if (root == null || Environment.get_variable ("SOLUS_SM_WITH_FLATPAK") != null)
            reg.register (new FlatpakBackend ());
    }
}
