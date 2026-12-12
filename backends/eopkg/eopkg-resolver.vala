/*
 * Works out plans and helper requests from one IndexSnapshot. Close enough
 * to eopkg for the confirmation dialog; eopkg makes the final decisions.
 */
namespace SolusSM.Eopkg {

    internal class Resolver {
        private EopkgBackend be;
        private IndexSnapshot s;
        private int64 now;

        public Resolver (EopkgBackend be, IndexSnapshot s) {
            this.be = be;
            this.s = s;
            this.now = new DateTime.now_utc ().to_unix ();
        }

        private Package pkg (string name, Entry e) {
            return be.make_package (s, name, e, now);
        }

        /*
         * Install and upgrade add missing dependencies and upgrade outdated
         * ones. Remove also removes everything that depends on the package.
         */
        public Plan plan (PackageAction[] actions) throws Error {
            var plan = new Plan (be.id);
            var seen = new GenericSet<string> (str_hash, str_equal);
            var queue = new Queue<string> ();
            bool tool_queued = false;

            // Third Party builds need eopkg.py. Queued once, if a repo has it.
            Step want_build_tool = () => {
                if (tool_queued || be.can_build ()) return;
                tool_queued = true;
                var te = s.lookup (BUILD_TOOL_PACKAGE);
                if (te != null && te.available != null) queue.push_tail (BUILD_TOOL_PACKAGE);
                else plan.warn (WarningKind.BUILD_TOOL_MISSING, { BUILD_TOOL_PACKAGE });
            };

            foreach (var a in actions) {
                plan.requested.add (a);
                var id = a.pkg_ref.id;
                var file = be.opened_file (id);
                if (file != null && a.kind != ActionKind.INSTALL) {
                    id = file.entry.available.name;   // once installed, it's the installed package
                    file = null;
                }
                if (file != null) {
                    var rec = file.entry.available;
                    plan.to_install.add (be.make_package (s, rec.name, file.entry, now, id));
                    plan.warn (WarningKind.FROM_FILE, { rec.name, Path.get_basename (file.path) });
                    seen.add (rec.name);
                    add_deps (rec.name, rec, plan, queue);
                    continue;
                }
                var e = s.lookup (id);
                if (a.kind == ActionKind.INSTALL && (e == null || e.available == null) && !s.is_installed (id)) {
                    var prov = be.catalog_provider (id);
                    if (prov != null) {
                        plan.to_install.add (be.catalog_package (prov, prov.lookup (id)));
                        plan.download_size_unknown = true;
                        seen.add (id);
                        want_build_tool ();
                        continue;
                    }
                }
                if (e == null) throw new BackendError.NOT_FOUND (_("No package %s"), id);

                switch (a.kind) {
                case ActionKind.INSTALL:
                    if (e.installed != null) { plan.warn (WarningKind.ALREADY_INSTALLED, { id }); break; }
                    if (e.available == null) throw new BackendError.NOT_FOUND (_("%s is not in any repo"), id);
                    queue.push_tail (id);
                    break;
                case ActionKind.UPGRADE:
                    if (!be.is_update (id, e)) { plan.warn (WarningKind.NO_UPDATE, { id }); break; }
                    queue.push_tail (id);
                    break;
                case ActionKind.REINSTALL:
                    if (e.installed == null || e.available == null)
                        throw new BackendError.UNSUPPORTED (_("%s can't be reinstalled from a repo"), id);
                    plan.to_install.add (pkg (id, e));
                    seen.add (id);
                    break;
                case ActionKind.REMOVE:
                    if (e.installed == null) { plan.warn (WarningKind.NOT_INSTALLED, { id }); break; }
                    if (e.installed.part_of == SYSTEM_BASE) plan.warn (WarningKind.BASE_SYSTEM, { id });
                    collect_removal (id, plan, seen);
                    break;
                }
            }

            // Dependencies for install and upgrade.
            string? name;
            while ((name = queue.pop_head ()) != null) {
                if (seen.contains (name)) continue;
                seen.add (name);
                var e = s.lookup (name);
                var p = pkg (name, e);

                if (e.origin == Origin.EXTERNAL) {
                    if (!be.buildable (e)) {
                        plan.warn (WarningKind.NO_RECIPE, { name });
                        continue;
                    }
                    // Built from its recipe, which handles its own dependencies.
                    plan.to_upgrade.add (p);
                    plan.download_size_unknown = true;
                    want_build_tool ();
                    continue;
                }
                if (e.installed == null) plan.to_install.add (p);
                else plan.to_upgrade.add (p);

                add_deps (name, e.available, plan, queue);
            }

            if (plan.to_remove.length > 0) collect_unneeded (plan);
            add_sizes (plan);
            return plan;
        }

        /* Queues rec's dependencies that are missing or too old; warns about ones no repo has. */
        private void add_deps (string name, PisiRecord rec, Plan plan, Queue<string> queue) {
            for (uint i = 0; i < rec.depends.length; i++) {
                var dep = rec.depends[i];
                int min = rec.depends_min[i];
                var de = s.lookup (dep);
                if (de == null || (de.installed == null && de.available == null)) {
                    plan.warn (WarningKind.DEPENDENCY_UNAVAILABLE, { name, dep });
                } else if (de.installed == null) {
                    queue.push_tail (dep);
                } else if (min > de.installed.release) {
                    if (de.available != null && de.available.release >= min && de.origin == Origin.REPO)
                        queue.push_tail (dep);
                    else
                        plan.warn (WarningKind.DEPENDENCY_TOO_OLD, { name, dep, min.to_string () });
                }
            }
        }

        private void add_sizes (Plan plan) {
            var cache = be.path ("var/cache/eopkg/packages");
            uint64 dl = 0;
            int64 delta = 0;
            bool reboot = false;
            foreach (var p in plan.to_install) {
                if (!cached (cache, p.pkg_ref.id)) dl += p.download_size;
                delta += (int64) p.installed_size;
                reboot |= p.needs_reboot;
            }
            foreach (var p in plan.to_upgrade) {
                if (!cached (cache, p.pkg_ref.id)) dl += p.download_size;
                var e = s.lookup (p.pkg_ref.id);
                if (e != null && e.available != null && e.installed != null)
                    delta += (int64) e.available.installed_size - (int64) e.installed.installed_size;
                reboot |= p.needs_reboot;
            }
            foreach (var p in plan.to_remove) delta -= (int64) p.installed_size;
            plan.download_size = dl;
            plan.disk_delta = delta;
            plan.needs_reboot = reboot;
        }

        private bool cached (string cache_dir, string name) {
            var e = s.lookup (name);
            if (e == null || e.available == null || e.available.package_uri == "") return false;
            return FileUtils.test (Path.build_filename (cache_dir, Path.get_basename (e.available.package_uri)),
                                   FileTest.EXISTS);
        }

        /* Removing `name` also removes every installed package depending on it. */
        private void collect_removal (string name, Plan plan, GenericSet<string> seen) {
            var todo = new Queue<string> ();
            todo.push_tail (name);
            string? n;
            while ((n = todo.pop_head ()) != null) {
                if (seen.contains (n)) continue;
                seen.add (n);
                var e = s.lookup (n);
                if (e == null || e.installed == null) continue;
                plan.to_remove.add (pkg (n, e));
                var rd = s.rdeps.lookup (n);
                if (rd != null) foreach (var r in rd) todo.push_tail (r);
            }
        }

        /* Dependencies that nothing else needs after the removal. Never the base system. */
        private void collect_unneeded (Plan plan) {
            var gone = new GenericSet<string> (str_hash, str_equal);
            var start = new Queue<string> ();
            foreach (var r in plan.to_remove) {
                gone.add (r.pkg_ref.id);
                var e = s.lookup (r.pkg_ref.id);
                if (e != null && e.installed != null) foreach (var d in e.installed.depends) start.push_tail (d);
            }
            foreach (var n in unneeded_after (s, gone, start, (e) => e.installed.part_of != SYSTEM_BASE)) {
                plan.unneeded.add (pkg (n, s.lookup (n)));
            }
        }

        public delegate bool Candidate (Entry e);
        private delegate void Step ();

        /*
         * Installed packages that become unneeded once `gone` is removed:
         * nothing outside `gone` depends on them. Starts from `start` and
         * follows dependencies, each package once. Adds them to `gone`.
         */
        public static string[] unneeded_after (IndexSnapshot s, GenericSet<string> gone, Queue<string> start,
                                               Candidate candidate) {
            string[] r = {};
            string? n;
            while ((n = start.pop_head ()) != null) {
                if (gone.contains (n)) continue;
                var e = s.lookup (n);
                if (e == null || e.installed == null || !candidate (e)) continue;
                bool needed = false;
                var rd = s.rdeps.lookup (n);
                if (rd != null) foreach (var x in rd) if (!gone.contains (x)) { needed = true; break; }
                if (needed) continue;
                gone.add (n);
                r += n;
                foreach (var d in e.installed.depends) start.push_tail (d);
            }
            return r;
        }

        /*
         * Auto-installed packages nothing depends on, and then whatever only
         * those needed. The same set `eopkg remove-orphans` removes. Sorted.
         */
        public static string[] orphans (IndexSnapshot s, out uint64 bytes) {
            var start = new Queue<string> ();
            foreach (var e in s.entries.get_values ())
                if (e.installed != null && e.auto_installed) start.push_tail (e.installed.name);
            var gone = new GenericSet<string> (str_hash, str_equal);
            var found = unneeded_after (s, gone, start, (e) => e.auto_installed);
            bytes = 0;
            foreach (var n in found) bytes += s.lookup (n).installed.installed_size;
            var sorted = new GenericArray<string> ();
            foreach (var n in found) sorted.add (n);
            sorted.sort (strcmp);
            return strv (sorted);
        }

        /*
         * The helper request for a plan. Packages are always named, so local
         * builds aren't replaced. Null if there is nothing to do.
         */
        public Json.Node? request (Plan plan) {
            string[] install = {}, reinstall = {}, upgrade = {}, remove = {}, files = {};
            string[] build_names = {}, build_urls = {};
            bool tool = false;
            foreach (var a in plan.requested) {
                var id = a.pkg_ref.id;
                var file = be.opened_file (id);
                if (file != null) {
                    if (a.kind == ActionKind.INSTALL) { files += file.path; continue; }   // eopkg installs its dependencies
                    id = file.entry.available.name;
                }
                var e = s.lookup (id);
                string? recipe = null;
                if (a.kind == ActionKind.INSTALL && (e == null || e.available == null) && !s.is_installed (id)) {
                    var prov = be.catalog_provider (id);
                    recipe = prov != null ? prov.recipe_url (id) : null;
                    if (recipe == null) continue;
                } else if (e == null) {
                    continue;
                } else if (a.kind == ActionKind.UPGRADE && e.origin == Origin.EXTERNAL) {
                    if (!be.is_update (id, e) || !be.buildable (e)) continue;
                    recipe = e.provider.recipe_url (id);
                }
                if (recipe != null) {
                    tool = true;
                    build_names += id;
                    build_urls += recipe;
                    continue;
                }
                switch (a.kind) {
                case ActionKind.INSTALL:   install += id; break;
                case ActionKind.REINSTALL: reinstall += id; break;
                case ActionKind.REMOVE:    remove += id; break;
                case ActionKind.UPGRADE:   if (be.is_update (id, e)) upgrade += id; break;
                }
            }
            if (tool && !be.can_build () && !(BUILD_TOOL_PACKAGE in install)) install += BUILD_TOOL_PACKAGE;
            if (install.length + reinstall.length + upgrade.length + remove.length + build_names.length + files.length == 0) return null;

            var b = new Json.Builder ();
            b.begin_object ();
            add_list (b, "install", install);
            add_list (b, "reinstall", reinstall);
            add_list (b, "upgrade", upgrade);
            add_list (b, "remove", remove);
            add_list (b, "install_files", files);
            if (build_names.length > 0) {
                b.set_member_name ("third_party").begin_array ();
                for (int i = 0; i < build_names.length; i++) {
                    b.begin_object ();
                    b.set_member_name ("name").add_string_value (build_names[i]);
                    b.set_member_name ("pspec").add_string_value (build_urls[i]);
                    b.end_object ();
                }
                b.end_array ();
            }
            b.end_object ();
            return b.get_root ();
        }

        private static void add_list (Json.Builder b, string key, string[] items) {
            if (items.length == 0) return;
            b.set_member_name (key).begin_array ();
            foreach (var i in items) b.add_string_value (i);
            b.end_array ();
        }
    }
}
