/*
 * Progress for anything that changes the system.
 *
 *   [icon]  Installing updates
 *           Solus · Installing                         Step 3 of 6
 *           [================ whole job ================]
 *
 *           Solus
 *             ✓ Downloading                              130 / 130
 *             ● Installing                               111 / 130
 *               [---- this step ----]
 *               brave 1.100.62-311
 *             ○ Configuring
 *
 * Steps come from Backend.plan_steps (), or are added as phases are reported.
 * The main bar never goes backwards. Only the step list scrolls, everything
 * else stays in place.
 */
namespace SolSM.App {

    public class ProgressView : Gtk.Box, ProgressSink {
        public signal void closed ();
        public signal void action_requested (ErrorAction a);

        private Gtk.Image icon;
        private Gtk.Label title;
        private Gtk.Label phase;      // "Solus · Installing", or the result
        private Gtk.Label step_of;    // "Step 3 of 6"
        private Gtk.ProgressBar bar;
        private Gtk.Box steps_box;
        private Gtk.ScrolledWindow steps_scroll;
        private Gtk.Expander details;
        private Gtk.TextView log_view;
        private Gtk.Button done_button;
        private Gtk.Button cancel_button;       // only while waiting for a lock
        private Transaction? waiting = null;
        private Gtk.Button action_button;
        private Gtk.Label hint;
        private ErrorAction pending_action = ErrorAction.NONE;
        private GenericArray<string> lines = new GenericArray<string> ();
        private uint pulse_id = 0;

        private GenericArray<StepRow> steps = new GenericArray<StepRow> ();
        private string[] sections = {};
        private int section = 0;      // the plan running now
        private int cur = -1;         // index into steps
        private double shown = 0;     // main bar, never backwards

        public ProgressView () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12);
            margin = 24;

            var top = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            top.vexpand = true;

            icon = new Gtk.Image.from_icon_name ("software-update-available-symbolic", Gtk.IconSize.DIALOG);
            icon.pixel_size = 80;
            top.add (icon);
            title = new Gtk.Label ("");
            title.get_style_context ().add_class ("sm-title");
            top.add (title);

            var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            phase = new Gtk.Label ("");
            phase.xalign = 0;
            phase.hexpand = true;
            phase.ellipsize = Pango.EllipsizeMode.END;
            line.add (phase);
            step_of = Util.dim_label ("");
            line.add (step_of);
            top.add (line);
            bar = new Gtk.ProgressBar ();
            bar.get_style_context ().add_class ("sm-active");
            top.add (bar);

            // The list scrolls and keeps the running step in view.
            steps_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            steps_box.margin_end = 12;   // space for the scrollbar
            steps_scroll = Util.vscroll (steps_box);
            steps_scroll.margin_top = 10;
            top.add (steps_scroll);

            done_button = new Gtk.Button.with_label (_("Done"));
            done_button.halign = Gtk.Align.CENTER;
            done_button.get_style_context ().add_class ("suggested-action");
            done_button.no_show_all = true;
            done_button.clicked.connect (() => closed ());
            hint = new Gtk.Label ("");
            hint.wrap = true;
            hint.max_width_chars = 70;
            hint.justify = Gtk.Justification.CENTER;
            hint.no_show_all = true;
            top.add (hint);
            action_button = new Gtk.Button ();
            action_button.no_show_all = true;
            action_button.get_style_context ().add_class ("suggested-action");
            action_button.clicked.connect (() => action_requested (pending_action));
            var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            buttons.halign = Gtk.Align.CENTER;
            buttons.margin_top = 6;
            buttons.height_request = 38;   // reserve space for Done
            cancel_button = new Gtk.Button.with_label (_("Cancel"));
            cancel_button.no_show_all = true;
            cancel_button.clicked.connect (() => { if (waiting != null) waiting.cancel (); });
            buttons.add (cancel_button);
            buttons.add (action_button);
            buttons.add (done_button);
            top.add (buttons);
            add (new Clamp (top, 520));

            details = new Gtk.Expander (_("Details"));
            log_view = new Gtk.TextView ();
            log_view.editable = false;
            log_view.cursor_visible = false;
            log_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            log_view.get_style_context ().add_class ("sm-log");
            log_view.left_margin = log_view.right_margin = 8;
            var sw = new Gtk.ScrolledWindow (null, null);
            sw.height_request = 180;
            sw.shadow_type = Gtk.ShadowType.IN;
            sw.add (log_view);
            details.add (sw);
            add (details);
        }

        public void begin (string heading, string icon_name = "software-update-available-symbolic") {
            title.label = heading;
            icon.icon_name = icon_name;
            phase.label = _("Starting…");
            phase.get_style_context ().remove_class ("error");
            step_of.label = "";
            log_view.buffer.text = "";
            lines = new GenericArray<string> ();
            details.expanded = false;
            done_button.hide ();
            action_button.hide ();
            cancel_button.hide ();
            hint.hide ();
            bar.visible = true;
            bar.opacity = 1;
            done_button.get_style_context ().add_class ("suggested-action");
            bar.get_style_context ().add_class ("sm-active");
            foreach (var c in steps_box.get_children ()) c.destroy ();
            steps = new GenericArray<StepRow> ();
            sections = {};
            section = 0;
            cur = -1;
            shown = 0;
            start_pulse ();
        }

        /* Adds a plan's steps before it runs. */
        public void add_section (string heading, PlanStep[] plan_steps) {
            int s = sections.length;
            sections += heading;
            add_heading (heading);
            foreach (var st in plan_steps) append_step (new StepRow (st.phase, st.label, s));
            steps_box.show_all ();
            update_header ();
        }

        private void add_heading (string text) {
            var h = new Gtk.Label (text);
            h.xalign = 0;
            h.margin_top = steps_box.get_children ().length () > 0 ? 8 : 0;
            h.get_style_context ().add_class ("sm-step-heading");
            steps_box.add (h);
        }

        private void append_step (StepRow r) {
            steps.add (r);
            steps_box.add (r);
        }

        /* Adds an unplanned step after the current one. */
        private int insert_step (Phase p) {
            var r = new StepRow (p, null, section);
            int at = cur + 1;
            if (at >= steps.length) {
                if (steps.length == 0 && sections.length == 0) { /* plain list */ }
                append_step (r);
                at = (int) steps.length - 1;
            } else {
                steps.insert (at, r);
                // Right after the current row.
                int pos = 0, i = 0;
                foreach (var c in steps_box.get_children ()) {
                    if (c == steps[cur]) { pos = i + 1; break; }
                    i++;
                }
                steps_box.add (r);
                steps_box.reorder_child (r, pos);
            }
            r.show_all ();
            return at;
        }

        /* Running */

        /* Transaction k reports into section k. */
        public void track (Transaction t, int plan_index = 0) {
            t.notify["phase"].connect (() => {
                section = plan_index;
                set_phase (t.phase);
                // Nothing has started while it waits for another package manager.
                waiting = t.phase == Phase.WAITING_FOR_LOCK ? t : null;
                cancel_button.visible = waiting != null;
            });
            t.notify["fraction"].connect (() => set_progress (t.fraction));
            t.notify["current-item"].connect (() => set_current_item (t.current_item));
            t.counts_changed.connect ((d, n) => set_counts (d, n));
            t.log.connect ((l) => log_line (l));
            t.done.connect (() => {
                if (t.error != null || t.phase == Phase.CANCELLED) {
                    // Not done, whatever comes after it. Nothing has failed if it only has to be confirmed again.
                    bool failed = t.error != null && !(t.error is BackendError.PLAN_CHANGED);
                    int at = cur >= 0 && cur < steps.length && steps[cur].section == plan_index ? cur : first_of (plan_index);
                    for (int i = 0; i < steps.length; i++) {
                        if (steps[i].section != plan_index) continue;
                        if (failed && i == at) steps[i].mark_state (StepState.FAILED);
                        else if (!failed || steps[i].state == StepState.CURRENT) steps[i].mark_state (StepState.PENDING);
                    }
                    return;
                }
                // Steps that weren't needed count as done.
                for (int i = 0; i < steps.length; i++)
                    if (steps[i].section == plan_index && steps[i].state != StepState.DONE) {
                        if (i == cur || i > cur) steps[i].mark_state (StepState.DONE);
                    }
                advance_to (last_of (plan_index) + 1);
            });
            foreach (var l in t.log_history) log_line (l);
            // It may have started already: what it reported until now was not heard here.
            if (t.phase != Phase.QUEUED) {
                section = plan_index;
                set_phase (t.phase);
                set_progress (t.fraction);
                if (t.counts_total > 0) set_counts (t.counts_done, t.counts_total);
                set_current_item (t.current_item);
            }
        }

        /* How the steps stand, like "Solus: done done, Flatpak: current pending". */
        public string smoke_steps () {
            string[] r = {};
            for (int s = 0; s < sections.length; s++) {
                string t = sections[s] + ":";
                foreach (var x in steps) if (x.section == s) t += " " + x.state.to_string ().substring ("SOL_SM_APP_STEP_STATE_".length).down ();
                r += t;
            }
            return string.joinv (", ", r);
        }

        /* The phase of the running step, QUEUED if none runs. */
        public Phase running_phase () {
            return cur >= 0 && cur < steps.length ? steps[cur].phase : Phase.QUEUED;
        }

        private int last_of (int s) {
            int r = cur;
            for (int i = 0; i < steps.length; i++) if (steps[i].section == s) r = i;
            return r;
        }

        /* Marks its section's steps before i as done and makes i the current step. */
        private void advance_to (int i) {
            // Other sections were settled when they ended, not always as done.
            int s = i < steps.length ? steps[i].section : -1;
            for (int k = 0; k < i && k < steps.length; k++)
                if (steps[k].section == s) steps[k].mark_state (StepState.DONE);
            cur = int.min (i, (int) steps.length);
            if (cur < steps.length) {
                steps[cur].mark_state (StepState.CURRENT);
                scroll_to (steps[cur]);
            }
            update_header ();
            update_bar (0);
        }

        public void set_phase (Phase p) {
            switch (p) {
            case Phase.QUEUED:
            case Phase.FINISHED:
            case Phase.FAILED:
            case Phase.CANCELLED:
                return;
            case Phase.WAITING_FOR_LOCK:
            case Phase.AUTHORIZING:
                phase.label = Format.phase_label (p);
                return;
            default:
                break;
            }
            // The next step with this phase. A repeated phase stays where it is.
            int from = cur >= 0 && cur < steps.length && steps[cur].section == section ? cur : first_of (section);
            int found = -1;
            for (int i = int.max (from, 0); i < steps.length; i++) {
                if (steps[i].section != section) continue;
                if (steps[i].phase == p) { found = i; break; }
            }
            if (found < 0) {
                if (cur >= 0 && cur < steps.length && steps[cur].phase == p) return;
                found = insert_step (p);
            }
            if (found != cur) advance_to (found);
        }

        private int first_of (int s) {
            for (int i = 0; i < steps.length; i++) if (steps[i].section == s) return i;
            return cur + 1;
        }

        public void set_progress (double f) {
            if (cur < 0 || cur >= steps.length) {
                if (f >= 0 && steps.length == 0) { stop_pulse (); bar.fraction = double.max (bar.fraction, double.min (1.0, f)); }
                return;
            }
            steps[cur].set_fraction (f);
            update_bar (f < 0 ? 0 : f);
        }

        public void set_counts (int done, int total) {
            if (cur >= 0 && cur < steps.length) steps[cur].set_counts (done, total);
        }

        public void set_current_item (string? s) {
            if (cur >= 0 && cur < steps.length) steps[cur].set_item (s);
        }

        /* Progress of the whole job. */
        private void update_bar (double step_fraction) {
            if (steps.length == 0) return;
            stop_pulse ();
            double f = (double.max (cur, 0) + double.min (1.0, step_fraction)) / steps.length;
            if (f > shown) shown = double.min (1.0, f);
            bar.fraction = shown;
        }

        /* Scrolls to the running step once it's laid out. */
        private void scroll_to (StepRow r) {
            Idle.add (() => {
                Gtk.Allocation a;
                r.get_allocation (out a);
                var adj = steps_scroll.vadjustment;
                double want_top = a.y - 40, want_bottom = a.y + a.height + 60;
                if (want_bottom > adj.value + adj.page_size) adj.value = double.min (want_bottom - adj.page_size, adj.upper - adj.page_size);
                if (want_top < adj.value) adj.value = double.max (0, want_top);
                return Source.REMOVE;
            });
        }

        private void update_header () {
            if (cur < 0 || cur >= steps.length) { step_of.label = ""; return; }
            var st = steps[cur];
            string name = st.title ();
            phase.label = sections.length > 0 ? "%s · %s".printf (sections[st.section], name) : name;
            step_of.label = steps.length > 1 ? _("Step %d of %u").printf (cur + 1, steps.length) : "";
        }

        public void log_line (string line) {
            lines.add (line);
            Gtk.TextIter end;
            var buf = log_view.buffer;
            buf.get_end_iter (out end);
            buf.insert (ref end, line + "\n", -1);
            log_view.scroll_to_mark (buf.get_insert (), 0, false, 0, 1);
            buf.get_end_iter (out end);
            buf.place_cursor (end);
        }

        public string[] log_lines () {
            string[] r = {};
            foreach (var l in lines) r += l;
            return r;
        }

        /* The end */

        public void finish (bool ok, string heading, string? message = null) {
            stop_pulse ();
            title.label = heading;
            icon.icon_name = ok ? "emblem-ok-symbolic" : "dialog-error-symbolic";
            phase.label = message ?? "";
            step_of.label = "";
            if (ok) {
                foreach (var r in steps) r.mark_state (StepState.DONE);
                steps_scroll.vadjustment.value = 0;
                bar.fraction = 1.0;
            } else if (cur >= 0 && cur < steps.length) {
                steps[cur].mark_state (StepState.FAILED);
            }
            bar.get_style_context ().remove_class ("sm-active");
            if (!ok) details.expanded = true;
            done_button.label = ok ? _("Done") : _("Close");
            done_button.show ();
            done_button.grab_focus ();
        }

        /* A failure with what to do about it. */
        public void fail (ErrorInfo info) {
            finish (false, info.title, info.cancelled ? info.message : (info.cause ?? info.message));
            if (!info.cancelled) phase.get_style_context ().add_class ("error");
            hint.label = info.hint;
            hint.visible = info.hint != "";
            pending_action = info.action;
            switch (info.action) {
            case ErrorAction.RETRY:       action_button.label = _("Try Again"); break;
            case ErrorAction.MAINTENANCE: action_button.label = _("Open Maintenance"); break;
            case ErrorAction.UPDATES:     action_button.label = _("Go to Updates"); break;
            default: break;
            }
            action_button.visible = info.action != ErrorAction.NONE;
            bar.opacity = 0;   // hidden but keeps its space
            if (action_button.visible) {
                done_button.get_style_context ().remove_class ("suggested-action");
                action_button.grab_focus ();
            }
            details.expanded = !info.cancelled;
        }

        private void start_pulse () {
            if (pulse_id == 0) pulse_id = Timeout.add (120, () => { bar.pulse (); return Source.CONTINUE; });
        }

        private void stop_pulse () {
            if (pulse_id != 0) { Source.remove (pulse_id); pulse_id = 0; }
        }
    }

    public enum StepState { PENDING, CURRENT, DONE, FAILED }

    /* A step. Its bar and item only show while it's the current step. */
    public class StepRow : Gtk.Box {
        public Phase phase { get; construct; }
        public int section { get; construct; }
        public StepState state { get; private set; default = StepState.PENDING; }
        private string? label_text;
        private Gtk.Label mark;
        private Gtk.Label name_label;
        private Gtk.Label count;
        private Gtk.Revealer more;
        private Gtk.ProgressBar bar;
        private Gtk.Label item;
        private uint pulse = 0;

        public StepRow (Phase phase, string? label, int section) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 2, phase: phase, section: section);
            label_text = label;
            var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            mark = new Gtk.Label ("\u25cb");
            mark.width_chars = 2;
            mark.get_style_context ().add_class ("sm-step-mark");
            line.add (mark);
            name_label = new Gtk.Label (title ());
            name_label.xalign = 0;
            name_label.hexpand = true;
            name_label.ellipsize = Pango.EllipsizeMode.END;
            line.add (name_label);
            count = Util.dim_label ("");
            line.add (count);
            add (line);

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            box.margin_start = 30;
            bar = new Gtk.ProgressBar ();
            bar.get_style_context ().add_class ("sm-thin");
            box.add (bar);
            item = Util.dim_label (" ");
            item.xalign = 0;
            item.ellipsize = Pango.EllipsizeMode.MIDDLE;
            item.get_style_context ().add_class ("sm-small");
            box.add (item);
            more = new Gtk.Revealer ();
            more.transition_duration = 0;
            more.add (box);
            add (more);
            get_style_context ().add_class ("sm-step");
            get_style_context ().add_class ("pending");
        }

        public string title () { return label_text ?? Format.phase_label (phase); }

        public void mark_state (StepState s) {
            if (s == state) return;
            var ctx = get_style_context ();
            foreach (var c in new string[] { "pending", "current", "done", "failed" }) ctx.remove_class (c);
            state = s;
            switch (s) {
            case StepState.CURRENT: mark.label = "\u25cf"; ctx.add_class ("current"); break;
            case StepState.DONE:    mark.label = "\u2713"; ctx.add_class ("done"); break;
            case StepState.FAILED:  mark.label = "\u2717"; ctx.add_class ("failed"); break;
            default:                mark.label = "\u25cb"; ctx.add_class ("pending"); break;
            }
            more.reveal_child = s == StepState.CURRENT;
            if (s != StepState.CURRENT) stop ();
            if (s == StepState.CURRENT && bar.fraction == 0) set_fraction (-1);
            if (s == StepState.DONE) item.label = " ";
        }

        public void set_fraction (double f) {
            if (f < 0) {
                if (pulse == 0) pulse = Timeout.add (120, () => { bar.pulse (); return Source.CONTINUE; });
            } else {
                stop ();
                bar.fraction = double.min (1.0, f);
            }
        }

        public void set_counts (int done, int total) {
            if (total > 0) count.label = "%d / %d".printf (done, total);
            else if (done > 0) count.label = "%d".printf (done);
            else count.label = "";
        }

        /* " " keeps the line's height when there's no item. */
        public void set_item (string? s) { item.label = s != null && s != "" ? s : " "; }

        private void stop () {
            if (pulse != 0) { Source.remove (pulse); pulse = 0; }
        }
    }

    /* For background operations. Keeps the log for error reports. */
    public class LogSink : Object, ProgressSink {
        public GenericArray<string> lines = new GenericArray<string> ();
        /* What's happening now, for a status line: the current item or the last log line. */
        public signal void activity (string text);
        public void set_phase (Phase p) { activity (Format.phase_label (p)); }
        public void set_progress (double f) {}
        public void set_current_item (string? s) { if (s != null && s != "") activity (s); }
        public void log_line (string l) {
            lines.add (l);
            var t = l.has_prefix ("[") && "] " in l ? l.substring (l.index_of ("] ") + 2) : l;
            if (t.strip () != "") activity (t.strip ());
        }
        public string[] log_lines () {
            string[] r = {};
            foreach (var l in lines) r += l;
            return r;
        }
    }
}
