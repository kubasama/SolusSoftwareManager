/*
 * Adds the example package manager to the app. Every backend folder has a
 * function like this; meson.build names it in backend_registrars and the
 * app calls it at start. root is SOLUS_SM_ROOT, for test systems.
 */
namespace SolusSM.Example {

    public void register (BackendRegistry reg, string? root) {
        // One system package manager: a real distribution's backend wins.
        if (reg.system_backend () != null) {
            debug ("example: %s is the system package manager", reg.system_backend ().id);
            return;
        }
        var repo = Environment.get_variable ("SOLUS_SM_EXAMPLE_REPO") ?? REPO_DIR;
        var state = Path.build_filename (Environment.get_user_data_dir (), "solus-sm", "example");
        reg.register (new ExampleBackend (repo, state));
    }
}
