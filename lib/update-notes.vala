/* Notes about a backend's pending updates, such as a weekly release post. */
namespace SolusSM {

    /* A link under the notes, e.g. to the post and to its discussion. */
    public class NotesLink : Object {
        public string label;
        public string url;
        public NotesLink (string label, string url) { this.label = label; this.url = url; }
    }

    public class UpdateNotes : Object {
        public string title = "";
        public GenericArray<NotesLink> links = new GenericArray<NotesLink> ();
        public string excerpt = "";
        /* The whole text, "" if only the excerpt is known. */
        public string full_text = "";
        /* The same as GtkLabel markup. "" if there is none. */
        public string markup = "";
        public string excerpt_markup = "";
    }

    public interface UpdateNotesProvider : Object {
        /* For the switch in Preferences. */
        public abstract string title { get; }
        public abstract string description { get; }
        /* The notes for the current updates, or null if there are none. */
        public abstract async UpdateNotes? fetch_notes (Cancellable? cancellable = null);
    }

    /* A backend that shows notes from a provider another module brings (Backend.update_notes ()). */
    public interface UpdateNotesHost : Backend {
        public abstract UpdateNotesProvider? notes_provider { get; set; }
    }
}
