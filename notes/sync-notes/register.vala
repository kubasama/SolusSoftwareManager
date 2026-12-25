/* Registers the weekly Solus sync post. */
namespace SolSM {

    public void register_sync_notes (BackendRegistry reg) {
        reg.register_notes (new SyncNotesProvider ());
    }
}
