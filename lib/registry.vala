/* Holds the backends and runs reads across all of them. The UI goes through this. */
namespace SolusSM {

    public class BackendRegistry : Object {
        private GenericArray<Backend> all_backends = new GenericArray<Backend> ();
        /* The enabled backends. Everything below uses only these. */
        private GenericArray<Backend> backends = new GenericArray<Backend> ();
        private GenericSet<string> loaded = new GenericSet<string> (str_hash, str_equal);
        public TransactionQueue queue { get; default = new TransactionQueue (); }

        /* A backend finished its first load, so pages can show its packages before the others are done. */
        public signal void backend_loaded (Backend b);

        /* Called with every registered backend: see when_registered (). */
        public delegate void BackendHook (Backend b);
        private GenericArray<BackendHookBox> hooks = new GenericArray<BackendHookBox> ();

        /*
         * Adds b if its package manager is on this system. Backends are kept in
         * SourceKind order (system, Flatpak, Snap, firmware), which the Updates
         * page and notifications follow, whatever order they register in.
         */
        public void register (Backend b) {
            if (!b.is_available ()) return;
            insert_ordered (all_backends, b);
            insert_ordered (backends, b);
            foreach (var h in hooks) h.hook (b);
        }

        private static void insert_ordered (GenericArray<Backend> list, Backend b) {
            uint i = 0;
            while (i < list.length && list[i].source <= b.source) i++;
            list.insert ((int) i, b);
        }

        /*
         * Runs hook for every backend registered so far and every one registered
         * later, so an extension (the weekly sync notes, Third Party recipes) can
         * attach to the backend it extends whatever order they register in.
         */
        public void when_registered (owned BackendHook hook) {
            var box = new BackendHookBox ((owned) hook);
            hooks.add (box);
            foreach (var b in all_backends) box.hook (b);
        }

        /* The distribution's own package manager, null if none is registered. */
        public Backend? system_backend () {
            foreach (var b in all_backends) if (b.source == SourceKind.SYSTEM) return b;
            return null;
        }

        /* The package in a file the user opened (.flatpak, .flatpakref, .eopkg). */
        public async Package open_file (File file, Cancellable? c = null) throws Error {
            string type = "";
            try {
                var info = yield file.query_info_async (FileAttribute.STANDARD_CONTENT_TYPE, FileQueryInfoFlags.NONE,
                                                        Priority.DEFAULT, c);
                type = info.get_content_type () ?? "";
            } catch (IOError.NOT_FOUND e) {
                throw e;
            } catch (Error e) {
                debug ("content type of %s: %s", file.get_uri (), e.message);
            }
            foreach (var b in backends)
                if (b is FileProvider && ((FileProvider) b).can_open (file, type))
                    return yield ((FileProvider) b).open_file (file, c);
            throw new BackendError.UNSUPPORTED (_("Software can't install %s files"), type != "" ? ContentType.get_description (type) : file.get_basename ());
        }

        /* Backends that open package files (.eopkg, .flatpak, ...). */
        public GenericArray<FileProvider> file_providers () {
            var out = new GenericArray<FileProvider> ();
            foreach (var b in all_backends) if (b is FileProvider) out.add ((FileProvider) b);
            return out;
        }

        public Backend? get_backend (string id) {
            foreach (var b in all_backends) {
                if (b.id == id) return b;
            }
            return null;
        }

        /* Enabled backends, or all of them. */
        public Backend[] get_backends (bool all = false) {
            Backend[] r = {};
            foreach (var b in (all ? all_backends : backends)) r += b;
            return r;
        }

        /* The source options of all backends, enabled or not, by rank. */
        public SourceOption[] source_options () {
            var list = new GenericArray<SourceOption> ();
            foreach (var b in all_backends) {
                foreach (var o in b.source_options ()) {
                    o.backend_id = b.id;
                    int at = (int) list.length;
                    while (at > 0 && list[at - 1].rank > o.rank) at--;   // stable: equal ranks keep their order
                    list.insert (at, o);
                }
            }
            SourceOption[] r = {};
            foreach (var o in list) r += o;
            return r;
        }

        public bool is_enabled (string id) {
            foreach (var b in backends) if (b.id == id) return true;
            return false;
        }

        /*
         * Enables or disables a backend. A disabled backend is left out
         * everywhere but nothing is removed from the system.
         */
        public async void set_enabled (string id, bool on) {
            Backend? b = null;
            foreach (var x in all_backends) if (x.id == id) b = x;
            if (b == null || (!on && !b.can_be_disabled ()) || on == is_enabled (id)) return;
            if (!on) { backends.remove (b); return; }
            if (!loaded.contains (id)) {
                try { yield b.load (); loaded.add (id); }
                catch (Error e) { warning ("Backend %s failed to load: %s", id, e.message); }
            }
            // Keep registration order.
            var order = new GenericArray<Backend> ();
            foreach (var x in all_backends) if (x == b || is_enabled (x.id)) order.add (x);
            backends = order;
        }

        /*
         * Loads all backends in parallel. Each one reports backend_loaded as it
         * finishes. SOLUS_SM_TIMING=1 prints how long each took.
         */
        public async void load_all (Cancellable? c = null) {
            int left = (int) backends.length;
            if (left == 0) return;
            bool timing = Environment.get_variable ("SOLUS_SM_TIMING") != null;
            var t0 = get_monotonic_time ();
            foreach (var b in backends) {
                b.load.begin (c, (obj, res) => {
                    try {
                        b.load.end (res);
                    } catch (Error e) {
                        warning ("Backend %s failed to load: %s", b.id, e.message);
                    }
                    // Loaded even if it failed: it won't get better by waiting.
                    loaded.add (b.id);
                    var ms = (get_monotonic_time () - t0) / 1000;
                    if (timing) stderr.printf ("[startup] %-10s loaded after %5" + int64.FORMAT + " ms\n", b.id, ms);
                    debug ("%s loaded after %" + int64.FORMAT + " ms", b.id, ms);
                    backend_loaded (b);
                    if (--left == 0) Idle.add (load_all.callback);
                });
            }
            yield;
        }

        /* Enabled backends still loading, by display name. */
        public string[] loading_names () {
            string[] r = {};
            foreach (var b in backends) if (!loaded.contains (b.id)) r += b.display_name;
            return r;
        }

        /* Fetches new metadata for every backend, then reloads. */
        public async void refresh_all (ProgressSink sink, Cancellable? c = null) throws Error {
            Error? first = null;
            foreach (var b in backends) {
                try {
                    yield b.refresh (sink, c);
                } catch (Error e) {
                    if (e is BackendError.NOT_AUTHORIZED) throw e;
                    warning ("%s: refresh failed: %s", b.id, e.message);
                    if (first == null) first = e;
                }
            }
            if (first != null) throw first;
        }

        /*
         * For background checks: refreshes each backend that needs no password
         * and isn't busy, so one that can't (eopkg while another tool holds its
         * lock) doesn't hold back the others. Failures are left to the next check.
         */
        public async void refresh_silently (ProgressSink sink, Cancellable? c = null) {
            foreach (var b in backends) {
                if (!b.can_refresh_silently () || b.is_busy ()) continue;
                try {
                    yield b.refresh (sink, c);
                } catch (Error e) {
                    debug ("%s: refresh failed: %s", b.id, e.message);
                }
            }
        }

        public bool can_refresh_silently () {
            foreach (var b in backends) if (!b.can_refresh_silently ()) return false;
            return true;
        }

        /* The first backend whose package manager is in use, null if none. */
        public Backend? first_busy () {
            foreach (var b in backends) if (b.is_busy ()) return b;
            return null;
        }

        public bool any_busy () {
            foreach (var b in backends) if (b.is_busy ()) return true;
            return false;
        }

        /* Updates page groups of all backends. */
        public UpdateGroupInfo[] update_groups () {
            UpdateGroupInfo[] r = {};
            foreach (var b in backends) foreach (var g in b.update_groups ()) r += g;
            return r;
        }

        private enum Query { UPDATES, INSTALLED, SEARCH }

        /* One backend's answer, filled in when it arrives. */
        private class Part {
            public Backend backend;
            public GenericArray<Package>? result = null;
            public Part (Backend b) { backend = b; }
        }

        private static async GenericArray<Package> ask (Backend b, Query q, string text, Cancellable? c) throws Error {
            switch (q) {
            case Query.UPDATES:   return yield b.list_updates (c);
            case Query.INSTALLED: return yield b.list_installed (c);
            default:              return yield b.search (text, c);
            }
        }

        /*
         * Asks every enabled backend at once and joins the answers in
         * registration order, so a slow one (the Snap Store) doesn't hold up
         * the others. A failing backend doesn't hide the others.
         */
        private async GenericArray<Package> gather (Query q, string text, Cancellable? c) {
            var parts = new GenericArray<Part> ();
            foreach (var b in backends) parts.add (new Part (b));
            var all = new GenericArray<Package> ();
            int left = (int) parts.length;
            if (left == 0) return all;
            foreach (var part in parts) {
                ask.begin (part.backend, q, text, c, (o, r) => {
                    try {
                        part.result = ask.end (r);
                    } catch (Error e) {
                        warning ("%s: %s failed: %s", part.backend.id, q.to_string (), e.message);
                    }
                    if (--left == 0) Idle.add (gather.callback);
                });
            }
            yield;
            foreach (var part in parts) if (part.result != null) foreach (var p in part.result) all.add (p);
            return all;
        }

        public async GenericArray<Package> list_updates (Cancellable? c = null) {
            return yield gather (Query.UPDATES, "", c);
        }

        public async GenericArray<Package> list_installed (Cancellable? c = null) {
            return yield gather (Query.INSTALLED, "", c);
        }

        public async GenericArray<Package> search (string query, Cancellable? c = null) {
            return yield gather (Query.SEARCH, query, c);
        }

        /* Splits a selection into one plan per backend. */
        public async Plan[] plan (PackageAction[] actions, Cancellable? c = null) throws Error {
            var by_backend = new HashTable<string, GenericArray<PackageAction>> (str_hash, str_equal);
            foreach (var a in actions) {
                var list = by_backend.lookup (a.pkg_ref.backend_id);
                if (list == null) {
                    list = new GenericArray<PackageAction> ();
                    by_backend.insert (a.pkg_ref.backend_id, list);
                }
                list.add (a);
            }
            Plan[] plans = {};
            foreach (var id in by_backend.get_keys ()) {
                var b = get_backend (id);
                if (b == null) {
                    throw new BackendError.NOT_FOUND ("No backend '%s'", id);
                }
                PackageAction[] acts = {};
                foreach (var a in by_backend.lookup (id)) acts += a;
                var p = yield b.plan (acts, c);
                if (!p.is_empty ()) plans += p;
            }
            return plans;
        }

        /* Plans come from plan (), so their backends exist. */
        public Transaction[] execute (Plan[] plans) {
            Transaction[] ts = {};
            foreach (var p in plans) {
                var b = get_backend (p.backend_id);
                if (b == null) {
                    warning ("no backend %s for a plan, skipped", p.backend_id);
                    continue;
                }
                ts += queue.enqueue (b, p);
            }
            return ts;
        }

        /* Sources of all backends. */
        public async GenericArray<PackageSource> list_sources (Cancellable? c = null) {
            var all = new GenericArray<PackageSource> ();
            foreach (var b in backends) {
                if (!(b is SourceProvider)) continue;
                try {
                    var r = yield ((SourceProvider) b).list_sources (c);
                    foreach (var s in r) all.add (s);
                } catch (Error e) {
                    warning ("%s: list_sources failed: %s", b.id, e.message);
                }
            }
            return all;
        }

        /* Which backend provided each task, for showing it next to the task. */
        private HashTable<MaintenanceTask, Backend> task_provider = new HashTable<MaintenanceTask, Backend> (direct_hash, direct_equal);

        /* Every provider's tasks, in backend order. */
        public MaintenanceTask[] get_maintenance_tasks () {
            MaintenanceTask[] tasks = {};
            task_provider.remove_all ();
            foreach (var b in backends) {
                if (b is MaintenanceProvider) {
                    foreach (var t in ((MaintenanceProvider) b).get_maintenance_tasks ()) {
                        tasks += t;
                        task_provider[t] = b;
                    }
                }
            }
            return tasks;
        }

        /* The backend a task from get_maintenance_tasks () came from. */
        public Backend? provider_of (MaintenanceTask t) {
            return task_provider[t];
        }
    }

    /* Holds an owned delegate in a GenericArray. */
    internal class BackendHookBox {
        public BackendRegistry.BackendHook hook;
        public BackendHookBox (owned BackendRegistry.BackendHook hook) { this.hook = (owned) hook; }
    }
}
