using NoGit.UI;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

namespace NoGit.App {

    /**
     * The NoGit application. Applies theme and icons once at startup, owns app-level actions
     * ("app." prefix: quit, ...) and opens the start screen on activate.
     *
     * Repository commands live in each window's "repo" action group (see View.repo_actions),
     * not here, because several repositories can be open in several windows.
     */
    public class Application : Gtk.Application {
        /** Screen to open on activate; null runs the start-up flow (see activate). */
        public string? start_screen { get; construct; }
        /** Repository given on the command line; opened in the configured main window. */
        public string? repository_path { get; construct; }
        public bool demo_mode { get; construct; default = false; }
        public AppServices? services { get; private set; default = null; }
        private PerfMonitor? perf = null;

        /** Non-zero when the start screen failed to build. */
        public int launch_rc { get; private set; default = 0; }

        public Application (string? start_screen = null,
                            bool demo_mode = false,
                            string? repository_path = null,
                            bool new_instance = false) {
            var app_flags = GLib.ApplicationFlags.HANDLES_OPEN;
            if (new_instance) {
                app_flags |= GLib.ApplicationFlags.NON_UNIQUE;
            }
            unowned string? test_id = GLib.Environment.get_variable ("NOGIT_TEST_APP_ID");
            string app_id = (test_id != null && test_id != "") ? test_id : NoGit.Core.APP_ID;
            Object (
                application_id: app_id,
                flags: app_flags,
                start_screen: start_screen,
                demo_mode: demo_mode,
                repository_path: repository_path
            );
        }

        protected override void startup () {
            Theme.ensure_resources ();
            try {
                Theme.ensure_applied ();
            } catch (GLib.Error e) {
                warning ("Theme setup failed: %s", e.message);
            }
            base.startup ();
            var navigator = Navigator.get_default ();
            services = demo_mode ? navigator.demo_services () : new AppServices (new CliBackend ());
            navigator.services = services;
            services.credentials.set_prompt_handler (new AppPromptHandler (this));
            if (PerfMonitor.enabled_by_env ()) {
                perf = new PerfMonitor ();
                perf.start ();
            }
            var quit_action = new GLib.SimpleAction ("quit", null);
            quit_action.activate.connect (on_quit);
            add_action (quit_action);

            var shortcuts_action = new GLib.SimpleAction ("shortcuts", null);
            shortcuts_action.activate.connect (() => {
                foreach (var w in get_windows ()) {
                    var existing = w as NoGit.UI.ShortcutsWindow;
                    if (existing != null) {
                        existing.present ();
                        return;
                    }
                }
                var sw = new NoGit.UI.ShortcutsWindow (get_active_window ());
                sw.set_application (this);
                sw.present ();
            });
            add_action (shortcuts_action);

            var about_action = new GLib.SimpleAction ("about", null);
            about_action.activate.connect (() => {
                var dlg = new Gtk.AboutDialog ();
                dlg.set_transient_for (get_active_window ());
                dlg.set_modal (true);
                dlg.set_program_name (NoGit.Core.APP_NAME);
                dlg.set_version (NoGit.Core.BuildConfig.version_display ());
                dlg.set_logo_icon_name (NoGit.Core.APP_ID);
                dlg.set_comments (_("Fast native GTK 4 Git client with commit graph, 3-way conflict solver, and AI coding agents."));
                dlg.set_website ("https://github.com/nogit-dev/nogit");
                dlg.set_license_type (Gtk.License.GPL_3_0);
                dlg.present ();
            });
            add_action (about_action);

            NoGit.UI.ShortcutRegistry.install_app_accels (this);

            var init_action = new GLib.SimpleAction ("repo_init", null);
            init_action.activate.connect (() => {
                NoGit.UI.RepoSelectionView.open_init_from_app (get_active_window (), services);
            });
            add_action (init_action);

            var open_action = new GLib.SimpleAction ("repo_open", null);
            open_action.activate.connect (() => {
                open_repository_from_app (get_active_window ());
            });
            add_action (open_action);

            var clone_action = new GLib.SimpleAction ("repo_clone", null);
            clone_action.activate.connect (() => {
                NoGit.UI.RepoSelectionView.open_clone_from_app (get_active_window (), services);
            });
            add_action (clone_action);

            var agent_action = new GLib.SimpleAction ("agent_window", null);
            agent_action.activate.connect (() => {
                open_or_focus_screen ("agent_window");
            });
            add_action (agent_action);

            var setup_action = new GLib.SimpleAction ("setup", null);
            setup_action.activate.connect (() => {
                open_setup_wizard ();
            });
            add_action (setup_action);

            var prefs_action = new GLib.SimpleAction ("preferences", null);
            prefs_action.activate.connect (() => {
                open_or_focus_screen ("prefs_window");
            });
            add_action (prefs_action);

            foreach (unowned string name_pair in new string[] {
                "open_standard:standard_history",
                "open_log:log_window",
                "open_wt:working_tree_window"
            }) {
                string[] parts = name_pair.split (":");
                string act_name = parts[0];
                string sid = parts[1];
                var act = new GLib.SimpleAction (act_name, null);
                act.activate.connect (() => {
                    open_or_focus_screen (sid);
                });
                add_action (act);
            }
        }

        public override void window_added (Gtk.Window win) {
            base.window_added (win);
            var app_ref = new WeakObjectRef (this);
            var win_ref = new WeakWindowRef (win);
            win.notify["is-active"].connect (() => {
                var self = app_ref.get_obj () as Application;
                var w = win_ref.get_window ();
                if (self != null && w != null && w.is_active) {
                    self.sync_bare_window_actions (w);
                }
            });
            if (win.is_active) {
                sync_bare_window_actions (win);
            }
            win.close_request.connect (() => {
                var self = app_ref.get_obj () as Application;
                var w = win_ref.get_window ();
                if (self == null || w == null || self.services == null) {
                    return false;
                }
                if (self.get_windows ().length () <= 1 && self.services.agents.active_sessions_count () > 0) {
                    confirm_stop_agents_and_quit.begin (w);
                    return true;
                }
                return false;
            });
        }

        private void sync_bare_window_actions (Gtk.Window win) {
            var v = NoGit.UI.View.for_window (win);
            bool bare = (v != null && v.context != null && v.context.session != null
                && (v.context.session.info.is_bare || v.context.session.info.work_tree == null));
            var act_std = lookup_action ("open_standard") as GLib.SimpleAction;
            if (act_std != null) {
                act_std.set_enabled (!bare);
            }
            var act_wt = lookup_action ("open_wt") as GLib.SimpleAction;
            if (act_wt != null) {
                act_wt.set_enabled (!bare);
            }
        }

        /**
         * app.repo_open (Repository → Open…, Ctrl+O). In Select Repository it opens the folder
         * chooser; from a main window it opens Select Repository, which then opens the choice.
         */
        private void open_repository_from_app (Gtk.Window? active) {
            var active_view = (active != null) ? NoGit.UI.View.for_window (active) : null;
            var rsv = active_view as NoGit.UI.RepoSelectionView;
            if (rsv != null && rsv.view_model != null) {
                NoGit.UI.RepoSelectionView.prompt_open_folder (active, rsv.view_model);
                return;
            }
            if (active != null && active_view != null && active_view.navigator != null
                && NoGit.App.Navigator.is_main_screen (active_view.screen_id)) {
                // From a main window: a chosen repository is shown in that window, so this
                // selection window is only transient for it (not modal, which would block the switch).
                try {
                    var win = Navigator.build_window ("repo_selection_view", this);
                    win.set_transient_for (active);
                    var view = NoGit.UI.View.for_window (win) as NoGit.UI.RepoSelectionView;
                    if (view != null) {
                        view.set_origin (active);
                    }
                    win.present ();
                } catch (GLib.Error e) {
                    warning ("Unable to open repository selection: %s", e.message);
                }
                return;
            }
            open_or_focus_screen ("repo_selection_view");
        }

        /** Runs the setup wizard again (Preferences → Run Setup Again…). Closing it only closes it. */
        public void open_setup_wizard () {
            try {
                var win = Navigator.build_window ("welcome_wizard_revisit", this);
                win.present ();
            } catch (GLib.Error e) {
                warning ("Unable to open setup wizard: %s", e.message);
            }
        }

        private void open_or_focus_screen (string screen_id) {
            var active = get_active_window ();
            var active_view = (active != null) ? NoGit.UI.View.for_window (active) : null;
            if (active_view != null && active_view.context != null && active_view.context.session != null
                && (active_view.context.session.info.is_bare || active_view.context.session.info.work_tree == null)
                && (screen_id == "working_tree_window" || screen_id.has_prefix ("standard_"))) {
                return;
            }
            foreach (var w in get_windows ()) {
                var v = NoGit.UI.View.for_window (w);
                if (v != null && v.screen_id == screen_id) {
                    w.present ();
                    return;
                }
            }
            if (active != null && screen_id != "prefs_window") {
                View.open_from (active, screen_id, false);
                return;
            }
            try {
                var win = Navigator.build_window (screen_id, this);
                win.present ();
            } catch (GLib.Error e) {
                warning ("Unable to open screen '%s': %s", screen_id, e.message);
            }
        }

        protected override void shutdown () {
            if (perf != null) {
                perf.stop ();
            }
            if (services != null) {
                services.shutdown ();
                services.settings.sync ();
            }
            base.shutdown ();
        }

        /*
         * - a repository path: open it in the main window chosen in the welcome wizard;
         * - an explicit screen (--screen / --gallery): that screen;
         * - otherwise: the welcome wizard on first run, else repository selection.
         */
        protected override void activate () {
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            var timing = profiler.is_enabled () ? profiler.begin_window () : null;
            if (repository_path != null) {
                hold ();
                open_repository_file.begin (GLib.File.new_for_commandline_arg (repository_path), timing);
                return;
            }
            if (start_screen == null && get_windows () != null) {
                var existing = get_active_window () ?? get_windows ().data;
                if (existing != null) {
                    existing.present ();
                    return;
                }
            }
            string screen;
            if (start_screen != null) {
                screen = start_screen;
            } else {
                var last = services.registry.recent (1);
                bool has_last = last.size > 0;
                var action = NoGit.ViewModels.StartupPlan.decide (
                    services.settings.first_run_completed,
                    services.settings.show_repo_selection_on_startup,
                    has_last
                );
                if (action == NoGit.ViewModels.StartupAction.OPEN_LAST) {
                    open_last_repository.begin (last.get (0).path, timing);
                    return;
                }
                screen = (action == NoGit.ViewModels.StartupAction.WIZARD) ? "welcome_wizard" : "repo_selection_view";
            }
            try {
                var win = Navigator.build_window (screen, this);
                View.track_first_frame (win, timing);
                win.present ();
            } catch (GLib.Error e) {
                stderr.printf ("nogit: failed to build screen '%s': %s\n", screen, e.message);
                launch_rc = 1;
                if (get_windows () == null) {
                    quit ();
                }
            }
        }

        protected override void open (GLib.File[] files, string hint) {
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            foreach (unowned GLib.File file in files) {
                var timing = profiler.is_enabled () ? profiler.begin_window () : null;
                hold ();
                open_repository_file.begin (file, timing);
            }
        }

        private async void open_repository_file (GLib.File file, NoGit.Core.StartupWindowTiming? timing = null) {
            string screen = services.settings.main_window_style.screen_id ();
            try {
                var win = yield Navigator.get_default ().open_repository (
                    screen, file, this
                );
                View.track_first_frame (win, timing);
                win.present ();
            } catch (GLib.Error e) {
                string label = file.get_path () ?? file.get_uri ();
                stderr.printf ("nogit: cannot open '%s': %s\n", label, e.message);
                if (get_windows () == null) {
                    launch_rc = 2;
                }
                show_open_failure (label, e);
            }
            release ();
        }

        /* After this long, a start-up open shows Select Repository with "Opening…" and Cancel. */
        private const uint OPENING_DELAY_MS = 1000;

        /**
         * Start-up with "Show on startup" off: opens the last used repository. If it can't be
         * opened, Select Repository shows the reason in its error banner.
         */
        private async void open_last_repository (string path, NoGit.Core.StartupWindowTiming? timing) {
            hold ();
            string screen = services.settings.main_window_style.screen_id ();
            var cancellable = new GLib.Cancellable ();
            bool finished = false;
            bool timer_fired = false;
            uint timer = GLib.Timeout.add (OPENING_DELAY_MS, () => {
                timer_fired = true;
                if (!finished) {
                    show_opening (path, cancellable);
                }
                return GLib.Source.REMOVE;
            });
            try {
                var win = yield Navigator.get_default ().open_repository (
                    screen, GLib.File.new_for_path (path), this, cancellable
                );
                finished = true;
                if (!timer_fired) {
                    GLib.Source.remove (timer);
                }
                close_opening_window ();
                View.track_first_frame (win, timing);
                win.present ();
            } catch (GLib.Error e) {
                finished = true;
                if (!timer_fired) {
                    GLib.Source.remove (timer);
                }
                if (e is GLib.IOError.CANCELLED) {
                    // Cancel from the opening state: Select Repository stays, without the banner.
                    hide_opening ();
                } else {
                    // Failure: the same window stays and shows the reason in its error banner.
                    hide_opening ();
                    opening_window_ref = null;
                    show_open_failure (path, e);
                }
            }
            release ();
        }

        /* Window that shows the opening state; set only when this start-up open showed it. */
        private WeakWindowRef? opening_window_ref = null;

        private void show_opening (string path, GLib.Cancellable cancellable) {
            var win = selection_window ();
            if (win == null) {
                return;
            }
            opening_window_ref = new WeakWindowRef (win);
            var rsv = NoGit.UI.View.for_window (win) as NoGit.UI.RepoSelectionView;
            if (rsv != null) {
                rsv.show_opening (GLib.Path.get_basename (path), cancellable);
            }
            win.present ();
        }

        private void hide_opening () {
            var win = (opening_window_ref != null) ? opening_window_ref.get_window () : null;
            var rsv = (win != null) ? NoGit.UI.View.for_window (win) as NoGit.UI.RepoSelectionView : null;
            if (rsv != null) {
                rsv.hide_opening ();
            }
        }

        /* Success: the selection window that showed the opening state closes. */
        private void close_opening_window () {
            var win = (opening_window_ref != null) ? opening_window_ref.get_window () : null;
            opening_window_ref = null;
            if (win != null) {
                win.close ();
            }
        }

        /* The Select Repository window (reused if one is open, built otherwise), or null if it can't be built. */
        private Gtk.Window? selection_window () {
            foreach (var w in get_windows ()) {
                var v = NoGit.UI.View.for_window (w);
                if (v != null && v.screen_id == "repo_selection_view") {
                    return w;
                }
            }
            try {
                return Navigator.build_window ("repo_selection_view", this);
            } catch (GLib.Error build_err) {
                stderr.printf ("nogit: failed to build repository selection: %s\n", build_err.message);
                return null;
            }
        }

        /**
         * A path from the command line or the file manager ("Open With", `nogit %F`) failed to
         * open: show it in repository selection's error banner (R3: Initialize… / Choose
         * Another), reusing an open repository-selection window when there is one.
         */
        private void show_open_failure (string path, GLib.Error err) {
            Gtk.Window? win = null;
            foreach (var w in get_windows ()) {
                var v = NoGit.UI.View.for_window (w);
                if (v != null && v.screen_id == "repo_selection_view") {
                    win = w;
                    break;
                }
            }
            if (win == null) {
                try {
                    win = Navigator.build_window ("repo_selection_view", this);
                } catch (GLib.Error build_err) {
                    stderr.printf ("nogit: failed to build repository selection: %s\n", build_err.message);
                    return;
                }
            }
            win.present ();
            var rsv = NoGit.UI.View.for_window (win) as NoGit.UI.RepoSelectionView;
            if (rsv != null && rsv.view_model != null) {
                rsv.view_model.open_failed (path, err);
            }
        }

        private void on_quit () {
            if (services != null && services.agents.active_sessions_count () > 0) {
                confirm_stop_agents_and_quit.begin (get_active_window ());
                return;
            }
            quit ();
        }

        private async void confirm_stop_agents_and_quit (Gtk.Window? parent) {
            if (services == null) {
                quit ();
                return;
            }
            int active = services.agents.active_sessions_count ();
            if (active <= 0) {
                quit ();
                return;
            }
            bool ok = yield Confirm.ask (
                parent,
                _("Stop %d running agent session%s?").printf (active, active == 1 ? "" : "s"),
                _("Active agent subprocesses cannot run after NoGit exits."),
                _("Stop all & Quit"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            hold ();
            yield services.agents.stop_all_async ();
            release ();
            quit ();
        }

        private class AppPromptHandler : GLib.Object, AskpassPromptHandler {
            private GLib.WeakRef app_ref;

            public AppPromptHandler (Application app) {
                app_ref = GLib.WeakRef (app);
            }

            public async CredentialAnswer? prompt (
                CredentialPromptInfo info,
                JobAuthContext ctx,
                GLib.Cancellable? cancellable
            ) {
                var parent = pick_prompt_parent (ctx.repo_key);
                return yield NoGit.UI.CredentialDialogView.ask (parent, info, ctx, cancellable);
            }

            private Gtk.Window? pick_prompt_parent (string? repo_key) {
                var self = app_ref.get () as Application;
                if (self == null) {
                    return null;
                }
                Gtk.Window? active = self.get_active_window ();
                if (repo_key != null && repo_key != "") {
                    if (window_matches_repo (active, repo_key)) {
                        return active;
                    }
                    foreach (var w in self.get_windows ()) {
                        if (window_matches_repo (w, repo_key)) {
                            return w;
                        }
                    }
                } else {
                    if (is_clone_or_setup_window (active)) {
                        return active;
                    }
                    foreach (var w in self.get_windows ()) {
                        if (is_clone_or_setup_window (w)) {
                            return w;
                        }
                    }
                }
                return active;
            }

            private static bool window_matches_repo (Gtk.Window? w, string repo_key) {
                var v = (w != null) ? NoGit.UI.View.for_window (w) : null;
                return v != null && v.context != null && v.context.session != null
                    && v.context.session.repo_key == repo_key;
            }

            private static bool is_clone_or_setup_window (Gtk.Window? w) {
                var v = (w != null) ? NoGit.UI.View.for_window (w) : null;
                return v is NoGit.UI.CloneDialogView || v is NoGit.UI.RepoSelectionView
                    || v is NoGit.UI.WelcomeWizardView;
            }
        }
    }
}
