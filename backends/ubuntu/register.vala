/*
 * The one thing the app knows about this backend: this function. meson lists it in
 * backend_registrars and generates the call (app/registrars.vala.in), so nothing
 * about Ubuntu appears in the app's own code.
 */
namespace SolusSM.Ubuntu {

    public void register (BackendRegistry reg, string? root) {
        reg.register (new UbuntuBackend (root));
    }
}
