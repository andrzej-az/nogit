namespace NoGit.UI {

    /** Static description of a screen: which .ui file, which root object, default title. */
    public class ScreenSpec : GLib.Object {
        public string ui_file { get; private set; }
        public string root_id { get; private set; }
        public string title { get; private set; }
        public string? mode_page { get; private set; }

        public ScreenSpec (string ui_file, string root_id, string title, string? mode_page = null) {
            this.ui_file = ui_file;
            this.root_id = root_id;
            this.title = title;
            this.mode_page = mode_page;
        }
    }

    /** Called with every window a view opens, instead of (non-modal) or after (modal) presenting it. */
    public delegate void OpenWindowHook (Gtk.Window child);

    /**
     * Builds windows for screen ids. Implemented by the app layer (NoGit.App.Navigator) so that
     * views can open other screens without depending on the screen registry.
     */
    public interface ScreenNavigator : GLib.Object {
        /**
         * Builds, but does not present, the window for screen_id. `context` is the view context
         * to use (a child context of the opening window), or null for the navigator's default.
         */
        public abstract Gtk.Window build_window_for (string screen_id,
                                                     Gtk.Application? app,
                                                     ViewContext? context = null) throws GLib.Error;

        /** Opens `repository` and builds `screen_id` for it (not presented). */
        public abstract async Gtk.Window open_repository_window (string screen_id,
                                                                 GLib.File repository,
                                                                 Gtk.Application? app) throws GLib.Error;

        /**
         * Shows `repository` in `window` itself: the window's view is replaced by a view for the
         * repository (same window, same kind of screen). Throws, leaving the window as it was, when
         * the repository can't be opened or a dialog of this window is still open.
         */
        public abstract async void switch_repository (Gtk.Window window,
                                                      GLib.File repository,
                                                      Gtk.Application? app) throws GLib.Error;

        /**
         * Shows `screen_id` (Standard, Log or Working Tree) in `window` itself, for the repository
         * the window already shows. Nothing is reloaded. Throws, leaving the window as
         * it was, when the change can't be made.
         */
        public abstract void switch_screen (Gtk.Window window, string screen_id) throws GLib.Error;
    }

    internal class OpenWindowHookBox : GLib.Object {
        public OpenWindowHook hook;

        public OpenWindowHookBox (owned OpenWindowHook hook) {
            this.hook = (owned) hook;
        }
    }

    public class WeakWindowRef : GLib.Object {
        private GLib.WeakRef _ref;

        public WeakWindowRef (Gtk.Window window) {
            _ref = GLib.WeakRef (window);
        }

        public Gtk.Window? get_window () {
            return _ref.get () as Gtk.Window;
        }
    }

    public class WeakObjectRef : GLib.Object {
        private GLib.WeakRef _ref;

        public WeakObjectRef (GLib.Object obj) {
            _ref = GLib.WeakRef (obj);
        }

        public GLib.Object? get_obj () {
            return _ref.get ();
        }
    }

    internal class DockMountResult : GLib.Object {
        public DockWorkspace workspace { get; private set; }
        public Gee.Map<string, Gtk.Widget> panel_widgets { get; private set; }

        public DockMountResult (DockWorkspace workspace, Gee.Map<string, Gtk.Widget> panel_widgets) {
            this.workspace = workspace;
            this.panel_widgets = panel_widgets;
        }
    }

    internal class ModePageMeta : GLib.Object {
        public string page_name { get; private set; }
        public string button_id { get; private set; }
        public string label { get; private set; }
        public string title { get; private set; }

        public ModePageMeta (string page_name, string button_id, string label, string title) {
            this.page_name = page_name;
            this.button_id = button_id;
            this.label = label;
            this.title = title;
        }
    }

    /**
     * Base class of every screen. A view loads its .ui file, owns the Gtk.Builder, and wires the
     * widgets in configure(). The window owns the view (one typed link, see for_window()); the view
     * only holds a weak reference back, so closing the window releases view, builder and widgets.
     *
     * Action groups inserted on every window: "repo" (repository commands, repo_actions),
     * "view" (editor/diff commands, view_actions) and, for dialogs, "dialog". "win" actions come
     * from Gtk.ApplicationWindow / DockWorkspace, "window.close" from GTK itself, "app" from
     * NoGit.App.Application.
     *
     * Rule for subclasses: signal handlers must not capture `this` (it would keep the view, and
     * through it the builder, alive). Note that every Vala lambda written inside an instance
     * method captures `this`, even when it does not use it, so do the wiring in static methods
     * (as the configure_* functions do) and hold widgets through weak references.
     */
    public abstract class View : GLib.Object {
        private const string WINDOW_KEY = "nogit-view";

        /** Used by open_from() when a window has no view (or its view has no navigator). */
        public static ScreenNavigator? default_navigator = null;

        public string screen_id { get; private set; }
        public ScreenSpec? spec { get; private set; }
        public Gtk.Builder? builder { get; private set; }
        public DockWorkspace? workspace { get; set; }
        public Gee.Map<string, DockWorkspace>? mode_workspaces { get; set; }
        public GLib.SimpleActionGroup repo_actions { get; private set; }
        /** Editor/diff commands of this window ("view." prefix: next_change, ignore_ws, ...). */
        public GLib.SimpleActionGroup view_actions { get; private set; }
        public ScreenNavigator? navigator { get; set; }
        /** Services and session for this view's view model; set before configure (). */
        public ViewContext? context { get; set; }

        private GLib.WeakRef _window;
        internal OpenWindowHookBox? open_window_hook = null;

        public Gtk.Window? window {
            owned get {
                return _window.get () as Gtk.Window;
            }
        }

        construct {
            repo_actions = new GLib.SimpleActionGroup ();
            view_actions = new GLib.SimpleActionGroup ();
        }

        /** Loads one root Gtk.Window from a .ui resource and destroys sibling top-level windows. */
        public static Gtk.Builder load_ui_window (string ui_file, string root_id, out Gtk.Window win) throws GLib.Error {
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            int64 t0 = profiler.is_enabled () ? GLib.get_monotonic_time () : 0;
            var b = new Gtk.Builder ();
            b.set_translation_domain (NoGit.Core.GETTEXT_DOMAIN);
            b.add_from_resource (Theme.RESOURCE_PREFIX + "/ui/" + ui_file);
            var root = b.get_object (root_id) as Gtk.Window;
            if (root == null) {
                throw new GLib.IOError.FAILED ("Object '%s' in %s is not a Gtk.Window", root_id, ui_file);
            }
            var siblings = new Gee.ArrayList<Gtk.Window> ();
            foreach (unowned GLib.Object obj in b.get_objects ()) {
                var w = obj as Gtk.Window;
                if (w != null && w != root) {
                    siblings.add (w);
                }
            }
            foreach (var sib in siblings) {
                sib.destroy ();
            }
            if (t0 != 0) {
                profiler.add_phase_us ("builder", GLib.get_monotonic_time () - t0);
            }
            win = root;
            return b;
        }

        /** Loads the .ui file, attaches this view to the root window and configures it. */
        public Gtk.Window load (string screen_id, ScreenSpec spec, Gtk.Application? app) throws GLib.Error {
            this.screen_id = screen_id;
            this.spec = spec;
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            if (profiler.is_enabled ()) {
                profiler.set_screen_id (screen_id);
            }

            Gtk.Window win;
            builder = load_ui_window (spec.ui_file, spec.root_id, out win);

            if (app != null) {
                win.set_application (app);
            }
            win.set_title (GLib.dgettext (NoGit.Core.GETTEXT_DOMAIN, spec.title));
            _window = GLib.WeakRef (win);
            win.set_data<View> (WINDOW_KEY, this);
            win.insert_action_group ("repo", repo_actions);
            win.insert_action_group ("view", view_actions);

            int64 cfg_t0 = profiler.is_enabled () ? GLib.get_monotonic_time () : 0;
            int64 dock_before = (profiler.current != null) ? profiler.current.docking_us : 0;
            configure ();
            if (configure_error != null) {
                // Never shown, so it is destroyed; the caller owns the context and releases it.
                try {
                    abort_configure (win);
                } finally {
                    win.destroy ();
                }
            }
            if (cfg_t0 != 0) {
                int64 dock_delta = (profiler.current != null) ? (profiler.current.docking_us - dock_before) : 0;
                int64 vm_us = (GLib.get_monotonic_time () - cfg_t0) - dock_delta;
                profiler.add_phase_us ("view_models", int64.max (0, vm_us));
            }
            if (context != null && context.session != null && context.services != null) {
                context.services.auto_fetch.window_opened (context.session);
            }
            follow_title (win, owns_title || win.get_title () != spec.title);
            ShortcutRegistry.install_menu_accels (builder, screen_id);
            ShortcutRegistry.install_window_shortcuts (win, screen_id);
            AccessibilityHelper.apply_defaults (win);

            // Connected after configure() so DockWorkspace close_request flush handlers run
            // before the view (and with it the builder) is released.
            connect_release (win);
            win.set_data<bool> ("nogit-release-wired", true);
            return win;
        }

        /**
         * Hooks the first rendered frame of `win` for `StartupProfiler`, finishing `timing` once
         * the frame clock finishes its first paint after map.
         */
        public static void track_first_frame (Gtk.Window win, NoGit.Core.StartupWindowTiming? timing) {
            if (timing == null) {
                return;
            }
            NoGit.Core.StartupProfiler.get_default ().mark_present (timing);
            var win_ref = new WeakWindowRef (win);
            ulong map_id = 0;
            map_id = win.map.connect (() => {
                var w = win_ref.get_window ();
                if (w == null) {
                    return;
                }
                if (map_id != 0) {
                    w.disconnect (map_id);
                    map_id = 0;
                }
                var clock = w.get_frame_clock ();
                if (clock == null) {
                    NoGit.Core.StartupProfiler.get_default ().finish_first_frame (timing);
                    return;
                }
                var clk_ref = new WeakObjectRef (clock);
                ulong paint_id = 0;
                paint_id = clock.after_paint.connect (() => {
                    var c = clk_ref.get_obj () as Gdk.FrameClock;
                    if (c != null && paint_id != 0) {
                        c.disconnect (paint_id);
                        paint_id = 0;
                    }
                    NoGit.Core.StartupProfiler.get_default ().finish_first_frame (timing);
                });
            });
        }

        /** True for views that set the window title from their data (the header label shows it at once). */
        protected virtual bool owns_title { get { return false; } }

        /**
         * True when the window holds edits that a repository switch would lose (an edited amend
         * message). Overridden by views with such editors.
         */
        public virtual bool has_unsaved_edits () {
            return false;
        }

        /** Name of a file with unsaved in-place edits a switch would lose, or null. */
        public virtual string? unsaved_file_name () {
            return null;
        }

        /**
         * Carry-over across a repository switch: the visible mode page and the
         * repository filter text. Views without them keep the defaults.
         */
        public virtual string? carried_mode_page () {
            return null;
        }

        public virtual void restore_mode_page (string page_name) {
        }

        public virtual string? carried_repos_filter () {
            return null;
        }

        public virtual void restore_repos_filter (string text) {
        }

        /** True while initial asynchronous view-model loading is still in progress. */
        public virtual bool is_loading { get { return false; } }

        /*
         * The header bars carry their own title label: it follows the window title from now on,
         * and takes it right away when the view set a real one (screens still on sample data keep
         * the label from the .ui file).
         */
        private static void follow_title (Gtk.Window win, bool sync_now) {
            var header = win.get_titlebar () as Gtk.HeaderBar;
            var label = header != null ? header.get_title_widget () as Gtk.Label : null;
            if (label == null) {
                return;
            }
            win.bind_property ("title", label, "label",
                               sync_now ? GLib.BindingFlags.SYNC_CREATE : GLib.BindingFlags.DEFAULT);
        }

        /** Wires widgets after the .ui file is loaded. */
        protected abstract void configure ();

        /**
         * Set by `configure ()` when the screen cannot be built (for example a panel template
         * failed to load). `load` and `load_into` then undo the view's partial state and throw it,
         * so callers see the failure and the navigator's rollback runs.
         */
        protected GLib.Error? configure_error = null;

        /*
         * Undoes what a failed configure attached to `w` (the context is the caller's to release)
         * and throws the recorded error.
         */
        private void abort_configure (Gtk.Window w) throws GLib.Error {
            GLib.Error err = configure_error.copy ();
            configure_error = null;
            cleanup ();
            OperationFeedback.detach_from (w);
            WindowAttachments.of (w).clear ();
            w.insert_action_group ("repo", null);
            w.insert_action_group ("view", null);
            workspace = null;
            mode_workspaces = null;
            if (for_window (w) == this) {
                w.set_data<View?> (WINDOW_KEY, null);
            }
            throw err;
        }

        /** Called once when the window closes or is destroyed, before the view is released. */
        protected virtual void cleanup () {
        }

        /* Static so the closures do not capture the view (Vala closures in instance methods ref `this`). */
        private static void connect_release (Gtk.Window win) {
            var win_ref = new WeakWindowRef (win);
            win.close_request.connect (() => {
                var w = win_ref.get_window ();
                if (w != null && !w.get_hide_on_close ()) {
                    release (w);
                }
                return false;
            });
            ((Gtk.Widget) win).destroy.connect (() => {
                var w = win_ref.get_window ();
                if (w != null) {
                    release (w);
                }
            });
        }

        private static void release (Gtk.Window w) {
            detach (w);
        }

        /**
         * Takes the view away from its window: flushes pending dock layouts, runs cleanup, removes
         * everything attached to the window (WindowAttachments) and releases the context. The
         * window itself is left alone, so the caller can load another view into it (load_into) or
         * let it close.
         */
        public static void detach (Gtk.Window w) {
            var view = for_window (w);
            if (view == null) {
                return;
            }
            if (view.workspace != null && view.workspace.has_pending_save) {
                view.workspace.flush_save ();
            }
            if (view.mode_workspaces != null) {
                foreach (var ws in view.mode_workspaces.values) {
                    if (ws.has_pending_save) {
                        ws.flush_save ();
                    }
                }
            }
            view.cleanup ();
            OperationFeedback.detach_from (w);
            WindowAttachments.of (w).clear ();
            w.insert_action_group ("dialog", null);
            w.insert_action_group ("repo", null);
            w.insert_action_group ("view", null);
            view.open_window_hook = null;
            view.workspace = null;
            view.mode_workspaces = null;
            if (view.context != null) {
                if (view.context.session != null && view.context.services != null) {
                    view.context.services.auto_fetch.window_closed (view.context.session);
                }
                view.context.release ();
                view.context = null;
            }
            w.set_data<View?> (WINDOW_KEY, null);
        }

        /**
         * Re-hosts this view in `existing`, a window that is showing another view (already detached
         * with `detach`). The window keeps its identity, size and title; its content is replaced by
         * this screen's content, built from the same .ui file a new window would use. The
         * window's own header bar stays (the .ui headers only carry the title).
         */
        public void load_into (Gtk.Window existing, string screen_id, ScreenSpec spec) throws GLib.Error {
            this.screen_id = screen_id;
            this.spec = spec;
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            if (profiler.is_enabled ()) {
                profiler.set_screen_id (screen_id);
            }

            Gtk.Window tmp;
            builder = load_ui_window (spec.ui_file, spec.root_id, out tmp);
            var content = tmp.get_child ();
            tmp.set_child (null);
            existing.set_child (content);
            tmp.destroy ();

            _window = GLib.WeakRef (existing);
            existing.set_title (GLib.dgettext (NoGit.Core.GETTEXT_DOMAIN, spec.title));
            existing.set_data<View> (WINDOW_KEY, this);
            existing.insert_action_group ("repo", repo_actions);
            existing.insert_action_group ("view", view_actions);

            configure ();
            if (configure_error != null) {
                // The navigator releases the context and re-hosts the previous screen.
                abort_configure (existing);
            }
            if (context != null && context.session != null && context.services != null) {
                context.services.auto_fetch.window_opened (context.session);
            }
            ShortcutRegistry.install_menu_accels (builder, screen_id);
            ShortcutRegistry.install_window_shortcuts (existing, screen_id);
            AccessibilityHelper.apply_defaults (existing);

            // The close and destroy hooks are wired once per window, not once per view.
            if (!existing.get_data<bool> ("nogit-release-wired")) {
                connect_release (existing);
                existing.set_data<bool> ("nogit-release-wired", true);
            }
        }

        // ---- typed lookups from a window -----------------------------------------------------

        public static unowned View? for_window (Gtk.Window win) {
            return win.get_data<View> (WINDOW_KEY);
        }

        public static Gtk.Builder? builder_of (Gtk.Window win) {
            var v = for_window (win);
            return (v != null) ? v.builder : null;
        }

        public static DockWorkspace? workspace_of (Gtk.Window win) {
            var v = for_window (win);
            return (v != null) ? v.workspace : null;
        }

        public static Gee.Map<string, DockWorkspace>? mode_workspaces_of (Gtk.Window win) {
            var v = for_window (win);
            return (v != null) ? v.mode_workspaces : null;
        }

        public static string? screen_id_of (Gtk.Window win) {
            var v = for_window (win);
            return (v != null) ? v.screen_id : null;
        }

        public static GLib.SimpleActionGroup? repo_actions_of (Gtk.Window win) {
            var v = for_window (win);
            return (v != null) ? v.repo_actions : null;
        }

        internal static void set_workspace_for (Gtk.Window win, DockWorkspace ws) {
            var v = for_window (win);
            if (v != null) {
                v.workspace = ws;
            }
        }

        internal static void set_mode_workspaces_for (Gtk.Window win, Gee.Map<string, DockWorkspace> map) {
            var v = for_window (win);
            if (v != null) {
                v.mode_workspaces = map;
            }
        }

        public static void set_open_window_hook (Gtk.Window win, owned OpenWindowHook? hook) {
            var v = for_window (win);
            if (v == null) {
                return;
            }
            v.open_window_hook = (hook == null) ? null : new OpenWindowHookBox ((owned) hook);
        }

        // ---- navigation ------------------------------------------------------------------------

        /** Opens a tool window (Compare, Blame, ...) for `target`, presented on its own. */
        public static Gtk.Window? open_tool (Gtk.Window parent, string screen_id, NoGit.ViewModels.FileTarget? target) {
            return open_from (parent, screen_id, false, true, target);
        }

        /**
         * Opens screen_id from parent. Modal windows are made transient for parent and presented,
         * then passed to parent's open-window hook. Non-modal windows go to the hook instead of
         * being presented (use_hook = false always presents).
         */
        public static Gtk.Window? open_from (
            Gtk.Window parent,
            string screen_id,
            bool modal,
            bool use_hook = true,
            NoGit.ViewModels.FileTarget? target = null
        ) {
            var view = for_window (parent);
            ViewContext? child_context = (view != null && view.context != null) ? view.context.for_child (target) : null;
            return open_from_context (parent, screen_id, modal, use_hook, child_context);
        }

        internal static void notify_opened_window (Gtk.Window? parent, Gtk.Window child) {
            var view = (parent != null) ? for_window (parent) : null;
            if (view != null && view.open_window_hook != null) {
                view.open_window_hook.hook (child);
            }
        }

        public static Gtk.Window? open_from_context (
            Gtk.Window parent,
            string screen_id,
            bool modal,
            bool use_hook,
            ViewContext? child_context
        ) {
            var view = for_window (parent);
            ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : default_navigator;
            if (nav == null) {
                warning ("No ScreenNavigator available to open %s", screen_id);
                return null;
            }
            try {
                var child = nav.build_window_for (screen_id, parent.get_application (), child_context);
                var hook_box = (use_hook && view != null) ? view.open_window_hook : null;
                if (modal) {
                    child.set_modal (true);
                    child.set_transient_for (parent);
                    child.present ();
                    if (hook_box != null) {
                        hook_box.hook (child);
                    }
                } else if (hook_box != null) {
                    hook_box.hook (child);
                } else {
                    child.present ();
                }
                return child;
            } catch (GLib.Error e) {
                if (child_context != null) {
                    child_context.release ();
                }
                warning ("Failed to open %s: %s", screen_id, e.message);
                return null;
            }
        }
    }
}
