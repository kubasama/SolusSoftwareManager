/*
 * Works out plans and helper requests from one IndexSnapshot, following
 * eopkg's rules. The request says what the plan holds, and the helper compares
 * that with eopkg's own planner: if eopkg would do more, nothing runs and
 * add_unplanned () completes the plan for another confirmation.
 */
namespace SolSM.Eopkg {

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
            bool extra = false;   // a file or a build needs something from the repositories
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
                    var p = be.make_package (s, rec.name, file.entry, now, id);
                    if (p.installed_version != null) plan.to_upgrade.add (p); else plan.to_install.add (p);
                    plan.warn (WarningKind.FROM_FILE, { rec.name, Path.get_basename (file.path) });
                    seen.add (rec.name);
                    extra |= add_deps (rec.name, rec.depends, rec.depends_min, plan, queue);
                    continue;
                }
                var e = s.lookup (id);
                if (a.kind == ActionKind.INSTALL && (e == null || e.available == null) && !s.is_installed (id)) {
                    var prov = be.catalog_provider (id);
                    if (prov != null) {
                        var info = prov.lookup (id);
                        plan.to_install.add (be.catalog_package (prov, info));
                        plan.download_size_unknown = true;
                        seen.add (id);
                        want_build_tool ();
                        extra |= tool_queued | add_deps (id, info.depends, info.depends_min, plan, queue);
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
                    if (e.origin == Origin.EXTERNAL) {
                        if (seen.contains (id)) break;
                        seen.add (id);
                        if (!be.buildable (e)) { plan.warn (WarningKind.NO_RECIPE, { id }); break; }
                        plan.to_upgrade.add (pkg (id, e));
                        plan.download_size_unknown = true;
                        want_build_tool ();
                        extra |= tool_queued | add_deps (id, e.ext.depends, e.ext.depends_min, plan, queue);
                        break;
                    }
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

            if (queue.length > 0) add_implied (actions, extra, plan, queue);

            // Dependencies for install and upgrade.
            string? name;
            while ((name = queue.pop_head ()) != null) {
                if (seen.contains (name)) continue;
                seen.add (name);
                var e = s.lookup (name);
                var p = pkg (name, e);

                if (e.installed == null) plan.to_install.add (p);
                else plan.to_upgrade.add (p);

                add_deps (name, e.available.depends, e.available.depends_min, plan, queue);
            }

            // Only when all that was asked for is removing. After an update, new versions may need what
            // nothing installed needs now. Maintenance offers what is left over then.
            bool only_removes = actions.length > 0;
            foreach (var a in actions) only_removes &= a.kind == ActionKind.REMOVE;
            if (only_removes) collect_unneeded (plan);
            add_sizes (plan);
            return plan;
        }

        /*
         * What eopkg adds to every install and upgrade: missing or outdated base
         * packages. To upgrades also the packages that replace installed ones,
         * and the removal of installed packages the repository retired.
         * extra: something else needs packages from the repositories.
         */
        private void add_implied (PackageAction[] actions, bool extra, Plan plan, Queue<string> queue) {
            bool from_repo = extra, upgrade = false;
            foreach (var a in actions) {
                var e = s.lookup (a.pkg_ref.id);
                if (e == null || e.available == null || a.kind == ActionKind.REMOVE) continue;
                from_repo = true;
                upgrade |= a.kind == ActionKind.UPGRADE && be.is_update (a.pkg_ref.id, e);
            }
            if (!from_repo) return;
            var gone = new GenericSet<string> (str_hash, str_equal);
            foreach (var p in plan.to_remove) gone.add (p.pkg_ref.id);
            foreach (var e in s.entries.get_values ()) {
                if (e.available != null) {
                    var name = e.available.name;
                    bool base_system = e.available.part_of == SYSTEM_BASE
                        && (e.installed == null || (e.origin == Origin.REPO && be.is_update (name, e)));
                    if (base_system || (upgrade && replaces_installed (e.available))) queue.push_tail (name);
                }
                if (upgrade && e.installed != null && e.obsolete && !gone.contains (e.installed.name))
                    plan.to_remove.add (pkg (e.installed.name, e));
            }
        }

        private bool replaces_installed (PisiRecord rec) {
            foreach (var r in rec.replaces) {
                var old = s.lookup (r.name);
                if (old != null && old.installed != null && old.installed.release >= r.from && old.installed.release <= r.to)
                    return true;
            }
            return false;
        }

        /* Completes a plan with what the helper found out from eopkg. */
        public void add_unplanned (Plan plan, string[] install, string[] upgrade, string[] remove) {
            foreach (var n in install) plan.to_install.add (known_or_named (n, PackageState.AVAILABLE));
            foreach (var n in upgrade) plan.to_upgrade.add (known_or_named (n, PackageState.UPDATABLE));
            foreach (var n in remove) plan.to_remove.add (known_or_named (n, PackageState.INSTALLED));
            string[] all = {};
            foreach (var n in install) all += n;
            foreach (var n in upgrade) all += n;
            foreach (var n in remove) all += n;
            plan.warn (WarningKind.ALSO_NEEDED, all);
            add_sizes (plan);
        }

        private Package known_or_named (string name, PackageState state) {
            var e = s.lookup (name);
            if (e != null) return pkg (name, e);
            var p = new Package (new PackageRef (be.id, name), SourceKind.SYSTEM, name);
            p.state = state;
            return p;
        }

        /* Queues dependencies that are missing or too old; warns about ones no repo has. True if it queued any. */
        private bool add_deps (string name, GenericArray<string> depends, GenericArray<int> depends_min, Plan plan,
                               Queue<string> queue) {
            uint had = queue.length;
            for (uint i = 0; i < depends.length; i++) {
                var dep = depends[i];
                int min = depends_min[i];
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
            return queue.length > had;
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
                var file = be.opened_file (p.pkg_ref.id);
                var e = s.lookup (p.name);
                var after = file != null ? file.entry.available : (e != null ? e.available : null);
                if (e != null && after != null && e.installed != null)
                    delta += (int64) after.installed_size - (int64) e.installed.installed_size;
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
            string[] install = {}, reinstall = {}, upgrade = {}, remove = {};
            OpenedFile[] files = {};
            string[] build_names = {}, build_urls = {};
            bool tool = false;
            foreach (var a in plan.requested) {
                var id = a.pkg_ref.id;
                var file = be.opened_file (id);
                if (file != null) {
                    if (a.kind == ActionKind.INSTALL) { files += file; continue; }   // eopkg installs its dependencies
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
            if (files.length > 0) {
                b.set_member_name ("install_files").begin_array ();
                foreach (var f in files) {
                    b.begin_object ();
                    b.set_member_name ("path").add_string_value (f.path);
                    b.set_member_name ("sha256").add_string_value (f.sha256);
                    b.end_object ();
                }
                b.end_array ();
            }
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
            add_expect (b, names (plan.to_install), names (plan.to_upgrade), names (plan.to_remove));
            b.end_object ();
            return b.get_root ();
        }

        /* Everything the user agreed to. The helper stops if eopkg would do more. */
        public static void add_expect (Json.Builder b, string[] install, string[] upgrade, string[] remove) {
            b.set_member_name ("expect").begin_object ();
            add_list (b, "install", install);
            add_list (b, "upgrade", upgrade);
            add_list (b, "remove", remove);
            b.end_object ();
        }

        private static string[] names (GenericArray<Package> list) {
            string[] r = {};
            foreach (var p in list) r += p.name;
            return r;
        }

        private static void add_list (Json.Builder b, string key, string[] items) {
            if (items.length == 0) return;
            b.set_member_name (key).begin_array ();
            foreach (var i in items) b.add_string_value (i);
            b.end_array ();
        }
    }
}
