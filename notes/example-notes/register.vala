/* Registers the release notes of Example OS. */
namespace SolSM.ExampleNotes {

    public void register (BackendRegistry reg) {
        reg.register_notes (new Provider (Environment.get_variable ("SOL_SM_EXAMPLE_NOTES") ?? NOTES_FILE));
    }
}
