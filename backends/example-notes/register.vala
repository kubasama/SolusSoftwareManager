/*
 * Attaches the release notes to the Example OS package manager. when_registered
 * runs for backends registered before and after, so the order of folders
 * doesn't matter; `extends` only says this module needs backends/example.
 */
namespace SolusSM.ExampleNotes {

    public void register (BackendRegistry reg, string? root) {
        reg.when_registered ((b) => {
            var host = b as Example.ExampleBackend;
            if (host != null && host.notes_provider == null)
                host.notes_provider = new Provider (Environment.get_variable ("SOLUS_SM_EXAMPLE_NOTES") ?? NOTES_FILE);
        });
    }
}
