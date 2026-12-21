/* Shows the weekly Solus sync post above the updates of the system package manager. */
namespace SolusSM {

    public void register_sync_notes (BackendRegistry reg, string? root) {
        reg.when_registered ((b) => {
            var host = b as UpdateNotesHost;
            if (host != null && b.source == SourceKind.SYSTEM && host.notes_provider == null)
                host.notes_provider = new SyncNotesProvider ();
        });
    }
}
