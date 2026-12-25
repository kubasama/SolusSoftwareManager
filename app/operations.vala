/*
 * What happens when the user asks for a change: plan it, confirm it, run
 * it, reload, and remember it for "Try Again". No GTK: the window shows the
 * dialogs and the progress through OperationView, and tests use a fake one.
 */
namespace SolSM.App {

    /* What the user asked for, in the words the UI uses for it. */
    public enum Operation {
        INSTALL,
        UPDATE,
        REMOVE;

        public string verb () {
            switch (this) {
            case INSTALL: return _("Install");
            case REMOVE:  return _("Remove");
            default:      return _("Update");
            }
        }

        /* Heading while it runs. */
        public string working_title () {
            return this == UPDATE ? _("Installing updates") : verb ();
        }

        /* Heading when it's done. */
        public string done_title () {
            switch (this) {
            case INSTALL: return _("Installed");
            case REMOVE:  return _("Removed");
            default:      return _("Updates installed");
            }
        }

        public bool destructive () { return this == REMOVE; }
    }

    /* The window's side of an operation: dialogs, progress and the pages. */
    public interface OperationView : Object {
        /* The plans, and which unneeded dependencies the user also wants removed. False if canceled. */
        public abstract async bool confirm_plans (Plan[] plans, Operation op, out GenericArray<Package> also_remove);
        /* Installs wait for pending updates. True if the user wants to go to them. */
        public abstract async bool offer_updates_first (Backend backend, int pending);
        public abstract async bool confirm_task (MaintenanceTask task, TaskEstimate? estimate);
        public abstract async bool confirm_rollback (HistoryEntry entry, RollbackCheck check);

        /* Shows the progress screen. Its sink reports maintenance and rollbacks. */
        public abstract ProgressSink begin_work (string title, string icon);
        public abstract void add_steps (string title, PlanStep[] steps);
        public abstract void track (Transaction t, int index);
        public abstract void finish_work (string title, string? note);
        public abstract void fail_work (ErrorInfo info);
        public abstract string[] work_log ();

        public abstract void show_error (string message);
        public abstract void show_toast (string message);
        public abstract void show_updates ();
        public abstract void restart_needed ();

        /* Pending updates of a backend whose installs need a current system. */
        public abstract int pending_updates (string backend_id);
        /* Waits for a running update check, so a change never runs during one. */
        public abstract async void wait_for_refresh ();
        /* Reloads the pages after a change. */
        public abstract async void reload ();
    }

    public class Operations : Object {
        public BackendRegistry registry { get; construct; }
        public OperationView view { get; construct; }
        /* True while something is changing the system. */
        public bool working { get; private set; default = false; }

        /* What "Try Again" repeats: actions with their operation, or a task. */
        private PackageAction[] last_actions = {};
        private Operation last_op = Operation.UPDATE;
        private MaintenanceTask? last_task = null;
        private TaskEstimate? last_estimate = null;

        public Operations (BackendRegistry registry, OperationView view) {
            Object (registry: registry, view: view);
        }

        /* The progress screen was closed. */
        public void end_work () {
            working = false;
        }

        public void retry () {
            if (last_task != null) run_task.begin (last_task, last_estimate);
            else if (last_actions.length > 0) apply.begin (last_actions, last_op);
        }

        /* Plans the actions, asks, then runs them. */
        public async void apply (PackageAction[] actions_in, Operation op) {
            if (working || actions_in.length == 0) return;
            PackageAction[] actions = actions_in;   // async methods don't copy array parameters
            yield view.wait_for_refresh ();
            if (working) return;
            remember (actions, op, null, null);
            if (!yield allowed_with_pending_updates (actions)) return;

            Plan[] plans;
            try {
                plans = yield registry.plan (actions);
            } catch (Error e) {
                var info = ErrorInfo.explain (e);
                view.show_error (info.hint != "" ? "%s. %s".printf (info.title, info.hint) : e.message);
                return;
            }
            if (plans.length == 0) {
                view.show_toast (_("Nothing to do"));
                return;
            }
            if (yield would_update_partly (plans)) return;
            var shown = new GenericSet<string> (str_hash, str_equal);
            while (true) {
                GenericArray<Package> extra;
                if (!yield view.confirm_plans (plans, op, out extra)) return;
                if (extra.length == 0) break;
                // Plan again with the dependencies the user also wants removed.
                changes_of (plans, shown);
                foreach (var p in extra) {
                    actions += new PackageAction (ActionKind.REMOVE, p.pkg_ref);
                    shown.add ("remove " + p.pkg_ref.to_string ());
                }
                try {
                    plans = yield registry.plan (actions);
                } catch (Error e) {
                    view.show_error (e.message);
                    return;
                }
                remember (actions, op, null, null);
                // Nothing runs that wasn't shown: if the new plan does more, ask again.
                bool more = false;
                var now = new GenericSet<string> (str_hash, str_equal);
                changes_of (plans, now);
                foreach (var c in now.get_values ()) if (!shown.contains (c)) more = true;
                if (!more) break;
            }
            yield run_plans (plans, op);
        }

        /* Adds every change in the plans to a set, like "remove eopkg:krita". */
        private static void changes_of (Plan[] plans, GenericSet<string> into) {
            foreach (var p in plans) {
                foreach (var x in p.to_install) into.add ("install " + x.pkg_ref.to_string ());
                foreach (var x in p.to_upgrade) into.add ("upgrade " + x.pkg_ref.to_string ());
                foreach (var x in p.to_remove) into.add ("remove " + x.pkg_ref.to_string ());
            }
        }

        /* Runs plans that need no confirmation (the UI smoke test). */
        public async void run_confirmed (Plan[] plans, Operation op) {
            if (working) return;
            yield run_plans (plans, op);
        }

        private void remember (PackageAction[] actions, Operation op, MaintenanceTask? task, TaskEstimate? est) {
            last_actions = actions;
            last_op = op;
            last_task = task;
            last_estimate = est;
        }

        /* eopkg installs with pending updates would be a partial upgrade, so they wait. */
        private async bool allowed_with_pending_updates (PackageAction[] actions) {
            Backend? blocking = null;
            foreach (var a in actions) {
                if (a.kind == ActionKind.INSTALL && view.pending_updates (a.pkg_ref.backend_id) > 0)
                    blocking = registry.get_backend (a.pkg_ref.backend_id);
            }
            if (blocking == null) return true;
            if (yield view.offer_updates_first (blocking, view.pending_updates (blocking.id))) view.show_updates ();
            return false;
        }

        /*
         * True, and the user is told, if a plan would install or update some of a backend's own
         * packages while others of its updates stay behind: a Third Party build that needs a package
         * from the repository, or updates found only when running the plan.
         */
        private async bool would_update_partly (Plan[] plans_in) {
            Plan[] plans = plans_in;   // async methods don't copy array parameters
            foreach (var p in plans) {
                var b = registry.get_backend (p.backend_id);
                int pending = b != null && b.installs_need_current_system () ? view.pending_updates (b.id) : 0;
                if (pending == 0) continue;
                int installs = 0, updates = 0;
                foreach (var x in p.to_install) if ((x.update_group ?? b.id) == b.id) installs++;
                foreach (var x in p.to_upgrade) if ((x.update_group ?? b.id) == b.id) updates++;
                if (installs + updates == 0 || updates >= pending) continue;
                if (yield view.offer_updates_first (b, pending)) view.show_updates ();
                return true;
            }
            return false;
        }

        private async void run_plans (Plan[] plans_in, Operation op) {
            Plan[] plans = plans_in;
            bool reboot = false;

            working = true;
            view.begin_work (op.working_title (), "sm-updates-symbolic");
            foreach (var p in plans) {
                var b = registry.get_backend (p.backend_id);
                var steps = b.plan_steps (p);
                foreach (var st in steps) st.label = Format.step_label (st.phase, group_title (b, st.group));
                view.add_steps (plan_heading (b, p), steps);
            }
            foreach (var p in plans) reboot |= p.needs_reboot;
            var ts = registry.execute (plans);
            int pending = ts.length;
            int index = 0;
            foreach (var t in ts) {
                view.track (t, index++);
                t.done.connect (() => { if (--pending == 0) run_plans.callback (); });
            }
            yield;

            // A backend that would do more than was shown did nothing. Its plan is complete now.
            Error? failure = null;
            Plan[] changed = {};
            foreach (var t in ts) {
                if (t.error is BackendError.PLAN_CHANGED) changed += t.plan;
                else if (t.error != null && failure == null) failure = t.error;
            }
            foreach (var t in ts)
                if (failure == null && t.phase == Phase.CANCELLED) failure = new IOError.CANCELLED ("");
            yield view.reload ();
            if (failure == null && changed.length > 0) {
                GenericArray<Package> ignored;
                // The reload may have found updates that weren't known before.
                if (!(yield would_update_partly (changed)) && yield view.confirm_plans (changed, op, out ignored)) {
                    yield run_plans (changed, op);
                    return;
                }
                foreach (var t in ts) if (t.error != null) { failure = t.error; break; }
            }

            if (failure != null) {
                view.fail_work (ErrorInfo.explain (failure, view.work_log ()));
                return;
            }
            view.finish_work (op.done_title (), reboot ? _("Restart the computer to finish.") : null);
            if (reboot) view.restart_needed ();
        }

        /* The title of a backend's update group, null for none or its own. */
        private static string? group_title (Backend b, string? group) {
            if (group == null || group == b.id) return null;
            foreach (var g in b.update_groups ()) if (g.id == group) return g.title;
            return group;
        }

        /* The group's title if everything in the plan belongs to one other group (Third Party), else the backend's name. */
        public static string plan_heading (Backend b, Plan p) {
            if (p.to_remove.length > 0 || p.to_install.length + p.to_upgrade.length == 0) return b.short_name ();
            string? only = null;
            foreach (var list in new GenericArray<Package>[] { p.to_install, p.to_upgrade }) {
                foreach (var x in list) {
                    var g = x.update_group ?? b.id;
                    if (only != null && only != g) return b.short_name ();
                    only = g;
                }
            }
            return group_title (b, only) ?? b.short_name ();
        }

        /* Runs a maintenance task after confirmation. True if it succeeded. */
        public async bool run_task (MaintenanceTask task, TaskEstimate? est) {
            yield view.wait_for_refresh ();
            if (working) return false;
            if (!yield view.confirm_task (task, est)) return false;

            remember ({}, Operation.UPDATE, task, est);
            working = true;
            var sink = view.begin_work (task.title, "sm-maintenance-symbolic");
            try {
                yield task.run (sink);
                yield view.reload ();
                string? note = task.outcome ();
                if (note == null && est != null && est.reclaimable_bytes > 0)
                    note = _("Freed about %s.").printf (Format.size ((int64) est.reclaimable_bytes));
                view.finish_work (_("Done"), note);
                if (task.needs_restart ()) view.restart_needed ();
                return true;
            } catch (Error e) {
                yield view.reload ();
                view.fail_work (ErrorInfo.explain (e, view.work_log ()));
                return false;
            }
        }

        /* Rolls back after showing what changes. */
        public async void run_rollback (HistoryProvider hp, HistoryEntry entry) {
            yield view.wait_for_refresh ();
            if (working) return;
            RollbackCheck check;
            try {
                check = yield hp.check_rollback (entry);
            } catch (Error e) {
                view.show_error (e.message);
                return;
            }
            if (!yield view.confirm_rollback (entry, check)) return;

            remember ({}, Operation.UPDATE, null, null);
            working = true;
            var sink = view.begin_work (_("Rolling back"), "sm-maintenance-symbolic");
            try {
                yield hp.roll_back (entry, sink);
                yield view.reload ();
                view.finish_work (_("Rolled back"), _("Restart the computer if system packages changed."));
            } catch (Error e) {
                yield view.reload ();
                view.fail_work (ErrorInfo.explain (e, view.work_log ()));
            }
        }
    }
}
