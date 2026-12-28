using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

namespace NoGitTests {

    /**
     * Finds the graph pill labelled `label` on the row of `oid_hex` by hit-testing across the
     * row, then double-click-activates it; asserts the pill is there.
     */
    private static bool activate_graph_pill (
        GraphCanvas gc,
        Gtk.DrawingArea canvas,
        NoGit.ViewModels.GraphPanelViewModel vm,
        string oid_hex,
        string label
    ) {
        int row = vm.row_of_oid (oid_hex);
        assert (row >= 0);
        vm.selected_index = row;
        drain_pending ();
        string[] labels;
        string[] kinds;
        vm.pills_at (row, out labels, out kinds);
        int want = -1;
        for (int i = 0; i < labels.length; i++) {
            if (labels[i] == label) {
                want = i;
            }
        }
        assert (want >= 0);
        double y = row * Renderers.GRAPH_ROW_HEIGHT + Renderers.GRAPH_ROW_HEIGHT * 0.5 - gc.adjustment.get_value ();
        for (double x = 0.0; x < canvas.get_width (); x += 2.0) {
            int hit_row, hit_index;
            if (gc.pill_at (x, y, out hit_row, out hit_index) && hit_row == row && hit_index == want) {
                return gc.activate_pill_at (x, y);
            }
        }
        assert_not_reached ();
    }

    private static int count_drawing_areas_in_widget (Gtk.Widget root) {
        int count = 0;
        var stack = new Gee.ArrayList<Gtk.Widget> ();
        stack.add (root);
        while (stack.size > 0) {
            var w = stack.remove_at (stack.size - 1);
            if (w is Gtk.DrawingArea) {
                count++;
            }
            var ch = w.get_first_child ();
            while (ch != null) {
                stack.add (ch);
                ch = ch.get_next_sibling ();
            }
        }
        return count;
    }


    private static Gee.ArrayList<Gtk.Widget> collect_row_widgets (Gtk.Widget root) {
        var widgets = new Gee.ArrayList<Gtk.Widget> ();
        var stack = new Gee.ArrayList<Gtk.Widget> ();
        var ch = root.get_first_child ();
        while (ch != null) {
            stack.add (ch);
            ch = ch.get_next_sibling ();
        }
        while (stack.size > 0) {
            var w = stack.remove_at (stack.size - 1);
            widgets.add (w);
            var sub = w.get_first_child ();
            while (sub != null) {
                stack.add (sub);
                sub = sub.get_next_sibling ();
            }
        }
        return widgets;
    }


    private static Gee.ArrayList<Gtk.CheckButton> collect_row_checkbuttons (Gtk.Widget list) {
        var checks = new Gee.ArrayList<Gtk.CheckButton> ();
        foreach (var w in collect_row_widgets (list)) {
            var chk = w as Gtk.CheckButton;
            if (chk != null) {
                checks.add (chk);
            }
        }
        return checks;
    }


    private static int count_commit_file_icons (Gtk.Widget list) {
        int icons = 0;
        foreach (var w in collect_row_widgets (list)) {
            var img = w as Gtk.Image;
            if (img != null && img.has_css_class ("sg-commit-file-icon")) {
                icons++;
            }
        }
        return icons;
    }


    private static WeakWindowTracker build_exercise_and_close_dialog (
        string screen_id,
        string? click_button_id = null
    ) throws GLib.Error {
        var win = Navigator.build_window (screen_id, make_test_app ());
        var builder = View.builder_of (win);
        assert (builder != null);
        var tracker = new WeakWindowTracker (win, builder);
        drain_window (win);
        if (screen_id == "commit_dialog") {
            var commit_view = View.for_window (win) as CommitDialogView;
            assert (commit_view != null);
            GLib.Object? ctrl = commit_view.view_model;
            tracker.track (commit_view);
            var files_list = builder.get_object ("commit_files_list");
            var more_chk = builder.get_object ("commit_more_options_check");
            var radio_local = builder.get_object ("commit_radio_local");
            assert (ctrl != null && files_list != null && more_chk != null && radio_local != null);
            tracker.track (ctrl);
            tracker.track (files_list);
            tracker.track (more_chk);
            tracker.track (radio_local);

            var msg_view = builder.get_object ("commit_message_view") as Gtk.TextView;
            assert (msg_view != null);
            msg_view.get_buffer ().set_text ("Test finalization", -1);
            win.activate_action_variant ("dialog.deselect_all", null);
            win.activate_action_variant ("dialog.select_all", null);
        } else if (screen_id == "add_branch_dialog") {
            var ab_view = View.for_window (win) as AddBranchDialogView;
            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn");
            assert (ab_view != null && ab_view.view_model != null && entry != null && create_btn != null);
            tracker.track (ab_view);
            tracker.track (ab_view.view_model);
            tracker.track (entry);
            tracker.track (create_btn);
            win.activate_action_variant ("dialog.suggest_branch", new GLib.Variant.string ("feature/"));
            if (click_button_id != null) {
                entry.set_text ("feature/weakref-close");
            }
        } else if (screen_id == "standard_history") {
            var ws = View.workspace_of (win);
            assert (ws != null && ws.frames.size > 0);
            tracker.track (ws);
            tracker.track (ws.frames.get (0));
            tracker.track (builder.get_object ("standard_mode_history_btn"));
        } else if (screen_id == "conflict_solver") {
            tracker.track (builder.get_object ("conflict_view_all"));
            tracker.track (builder.get_object ("conflict_view_merge_below"));
        } else if (screen_id == "compare_editor") {
            tracker.track (builder.get_object ("compare_find_toggle"));
        }

        Gee.HashMap<string, NoGit.Core.ConflictKind>? saved_conflicts = null;
        NoGit.Services.RepositorySession? conflict_session = null;
        NoGit.Fixtures.FakeGitBackend? conflict_fake = null;
        NoGit.Services.RepositorySession? branch_session = null;
        NoGit.Fixtures.FakeGitBackend? branch_fake = null;
        if (screen_id == "add_branch_dialog" && click_button_id == "add_branch_create_btn") {
            var ab = View.for_window (win) as AddBranchDialogView;
            if (ab != null && ab.view_model != null) {
                branch_session = ab.view_model.session;
                branch_fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
            }
        }
        if (screen_id == "commit_dialog" && click_button_id == "commit_ok_btn") {
            var cv = View.for_window (win) as CommitDialogView;
            if (cv != null && cv.view_model != null && cv.view_model.session != null) {
                conflict_session = cv.view_model.session;
                conflict_fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
                if (conflict_fake != null) {
                    saved_conflicts = new Gee.HashMap<string, NoGit.Core.ConflictKind> ();
                    saved_conflicts.set_all (conflict_fake.primary_state.conflict_by_path);
                    conflict_fake.primary_state.conflict_by_path.clear ();
                    conflict_fake.primary_state.rebuild_status ();
                    bool resolved = false;
                    ulong rid = conflict_session.refreshed.connect (() => { resolved = true; });
                    conflict_session.request_refresh (NoGit.Services.RefreshScope.STATUS);
                    wait_window_cond ("demo conflict resolved", () => resolved && !conflict_session.is_refreshing);
                    conflict_session.disconnect (rid);
                }
            }
        }

        if (click_button_id != null) {
            bool closed = false;
            win.close_request.connect (() => {
                closed = true;
                return false;
            });
            var btn = builder.get_object (click_button_id) as Gtk.Button;
            assert (btn != null);
            assert (btn.get_sensitive ());
            btn.clicked ();
            wait_window_cond ("dialog closed", () => closed);
        } else {
            win.close ();
        }

        if (branch_fake != null && branch_session != null) {
            bool deleted = false;
            branch_fake.delete_branch.begin (branch_session.info, "feature/weakref-close", true, null, (o, r) => {
                try { branch_fake.delete_branch.end (r); } catch (GLib.Error _e) {}
                deleted = true;
            });
            wait_window_cond ("demo branch cleanup", () => deleted);
            bool refreshed = false;
            branch_session.refresh_now.begin (NoGit.Services.RefreshScope.REFS, (o, r) => {
                branch_session.refresh_now.end (r);
                refreshed = true;
            });
            wait_window_cond ("demo branch refs refreshed", () => refreshed);
            branch_session = null;
            branch_fake = null;
        }

        if (saved_conflicts != null && conflict_fake != null && conflict_session != null) {
            conflict_fake.primary_state.conflict_by_path.set_all (saved_conflicts);
            conflict_fake.primary_state.rebuild_status ();
            bool restored = false;
            ulong rid = conflict_session.refreshed.connect (() => { restored = true; });
            conflict_session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("demo conflict restored", () => restored && !conflict_session.is_refreshing);
            conflict_session.disconnect (rid);
        }
        return tracker;
    }


    private static WeakWindowTracker trigger_modal_and_close (
        Gtk.Window parent,
        string expected_title,
        bool via_button,
        string action_name
    ) {
        Gtk.Window? modal_win = null;
        View.set_open_window_hook (parent, (child) => {
            modal_win = child;
        });

        if (via_button) {
            var b = View.builder_of (parent);
            assert (b != null);
            var btn = b.get_object ("std_btn_add_branch") as Gtk.Button;
            assert (btn != null);
            btn.clicked ();
        } else {
            assert (parent.activate_action_variant (action_name, null));
        }
        drain_pending ();

        assert (modal_win != null);
        assert (modal_win.get_modal ());
        assert (modal_win.get_transient_for () == parent);
        assert (modal_win.get_title () == expected_title);

        var modal_builder = View.builder_of (modal_win);
        assert (modal_builder != null);
        var tracker = new WeakWindowTracker (modal_win, modal_builder);
        modal_win.close ();
        modal_win = null;
        View.set_open_window_hook (parent, null);
        return tracker;
    }


    /* A Working Tree window showing the repository at `path`, or null. */
    private static Gtk.Window? find_main_window_for (string path) {
        string want = NoGit.Core.PathUtil.canonical_path (path);
        foreach (var w in Gtk.Window.list_toplevels ()) {
            var v = View.for_window (w);
            if (v == null || v.screen_id != "working_tree_window" || v.context == null || v.context.session == null) {
                continue;
            }
            var root = v.context.session.info.work_tree ?? v.context.session.info.git_dir;
            if (root.get_path () != null && NoGit.Core.PathUtil.canonical_path (root.get_path ()) == want) {
                return w;
            }
        }
        return null;
    }


    private static void collect_menu_actions (
        GLib.MenuModel m,
        Gee.HashMap<string, string?> actions,
        Gee.ArrayList<string> labels
    ) {
        for (int i = 0; i < m.get_n_items (); i++) {
            string? lbl = null;
            if (m.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out lbl) && lbl != null) {
                labels.add (lbl);
                string? act = null;
                m.get_item_attribute (i, GLib.Menu.ATTRIBUTE_ACTION, "s", out act);
                actions.set (lbl, act);
            }
            var sub = m.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            if (sub != null) {
                collect_menu_actions (sub, actions, labels);
            }
            var sec = m.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null) {
                collect_menu_actions (sec, actions, labels);
            }
        }
    }


    private static WeakWindowTracker run_credential_dialog_layouts_step () throws GLib.Error {
        var win = Navigator.build_window ("credential_helper", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as CredentialDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        var url_lbl = b.get_object ("cred_url_label") as Gtk.Label;
        var url_entry = b.get_object ("cred_url_entry") as Gtk.Entry;
        var prov_dd = b.get_object ("cred_provider_dropdown") as Gtk.DropDown;
        var user_entry = b.get_object ("cred_username_entry") as Gtk.Entry;
        var pass_lbl = b.get_object ("cred_password_label") as Gtk.Label;
        var pass_entry = b.get_object ("cred_password_entry") as Gtk.Entry;
        var rem_check = b.get_object ("cred_remember_check") as Gtk.CheckButton;
        var host_box = b.get_object ("cred_host_key_box") as Gtk.Box;
        var fp_lbl = b.get_object ("cred_fingerprint_label") as Gtk.Label;
        var auth_btn = b.get_object ("cred_auth_btn") as Gtk.Button;

        // 1. Default credentials layout
        assert (view.view_model.layout == NoGit.ViewModels.CredentialDialogLayout.CREDENTIALS);
        assert (url_lbl.get_visible () && url_entry.get_visible ());
        assert (prov_dd.get_visible () && user_entry.get_visible ());
        assert (pass_entry.get_visible () && rem_check.get_visible ());
        assert (!host_box.get_visible ());

        // 2. SSH key passphrase layout
        var ssh_info = NoGit.Git.CredentialPrompt.classify (
            "Enter passphrase for key '/home/user/.ssh/id_ed25519': ");
        view.view_model.apply_prompt (ssh_info);
        assert (view.view_model.layout == NoGit.ViewModels.CredentialDialogLayout.SSH_PASSPHRASE);
        assert (url_lbl.get_label () == "SSH Key:");
        assert (url_entry.get_text () == "/home/user/.ssh/id_ed25519");
        assert (!prov_dd.get_visible () && !user_entry.get_visible ());
        assert (!rem_check.get_visible ());
        assert (pass_lbl.get_label () == "Passphrase:");

        // 3. SSH host-key confirmation layout (first connection vs changed host key)
        var hk_info = NoGit.Git.CredentialPrompt.classify (
            "The authenticity of host 'example.org (1.2.3.4)' can't be established.\n" +
            "ED25519 key fingerprint is SHA256:AbCdEf123456.\n" +
            "Are you sure you want to continue connecting (yes/no/[fingerprint])?");
        view.view_model.apply_prompt (hk_info);
        assert (view.view_model.layout == NoGit.ViewModels.CredentialDialogLayout.HOST_KEY_CONFIRM);
        assert (host_box.get_visible ());
        assert ("example.org" in fp_lbl.get_label ());
        assert ("SHA256:AbCdEf123456" in fp_lbl.get_label ());
        assert (!url_entry.get_visible ());
        assert (!pass_entry.get_visible () && !rem_check.get_visible ());
        assert (auth_btn.get_label () == "Accept");
        var cancel_btn = b.get_object ("cred_cancel_btn") as Gtk.Button;
        assert (cancel_btn != null && cancel_btn.get_label () == "Reject");
        assert (!view.view_model.host_key_changed);

        var changed_hk = NoGit.Git.CredentialPrompt.classify (
            "REMOTE HOST IDENTIFICATION HAS CHANGED! " +
            "The fingerprint for the ED25519 key sent by host 'example.org' is SHA256:DeadBeef.\n" +
            "Are you sure you want to continue connecting (yes/no/[fingerprint])?");
        view.view_model.apply_prompt (changed_hk);
        assert (view.view_model.host_key_changed);

        win.close ();
        return tracker;
    }


    private static WeakWindowTracker exercise_push_dialog_once () throws GLib.Error {
        var win = Navigator.build_window ("push_dialog", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as PushDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        var lease_chk = b.get_object ("push_force_lease_check") as Gtk.CheckButton;
        var lease_box = b.get_object ("push_lease_warning_box") as Gtk.Widget;
        var ok_btn = b.get_object ("push_ok_btn") as Gtk.Button;
        var remote_dd = b.get_object ("push_remote_dropdown") as Gtk.DropDown;
        assert (lease_chk != null && lease_box != null && ok_btn != null && remote_dd != null);
        assert (!lease_chk.get_active ());
        assert (!lease_box.get_visible ());
        lease_chk.set_active (true);
        assert (lease_box.get_visible ());
        assert (ok_btn.get_sensitive ());

        win.close ();
        return tracker;
    }


    private static WeakWindowTracker exercise_pull_dialog_once () throws GLib.Error {
        var win = Navigator.build_window ("pull_dialog", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as PullDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        var mode_dd = b.get_object ("pull_mode_dropdown") as Gtk.DropDown;
        var auto_chk = b.get_object ("pull_autostash_check") as Gtk.CheckButton;
        var ok_btn = b.get_object ("pull_ok_btn") as Gtk.Button;
        assert (mode_dd != null && auto_chk != null && ok_btn != null);
        assert (ok_btn.get_sensitive ());
        mode_dd.set_selected (2);
        assert (view.view_model.selected_mode () == NoGit.Git.PullMode.FF_ONLY);
        auto_chk.set_active (true);
        assert (view.view_model.autostash);

        win.close ();
        return tracker;
    }


    private static void reset_demo_session (
        NoGit.Fixtures.FakeGitBackend fake,
        NoGit.Services.RepositorySession session,
        bool clear_conflicts = true
    ) {
        fake.reset_state ();
        fake.reset_counts ();
        if (clear_conflicts) {
            fake.primary_state.conflict_by_path.clear ();
            fake.primary_state.rebuild_status ();
        }
        bool refreshed = false;
        session.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => {
            session.refresh_now.end (r);
            refreshed = true;
        });
        wait_window_cond ("reset demo session refreshed", () => refreshed && !session.is_refreshing);
    }


    private static WeakWindowTracker build_clone_wizard_step (out Gtk.Window? opened_repo_win, string target_dir) throws GLib.Error {
        var win = Navigator.build_window ("clone_wizard", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as CloneDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        // Provider tabs and repo list disabled with honest tooltip; URL provider active
        var url_tab = b.get_object ("clone_provider_url") as Gtk.ToggleButton;
        var gh_tab = b.get_object ("clone_provider_github") as Gtk.ToggleButton;
        var repos_list = b.get_object ("clone_repos_list") as Gtk.ListBox;
        var filter_entry = b.get_object ("clone_filter_entry") as Gtk.SearchEntry;
        var clone_btn = b.get_object ("clone_next_btn") as Gtk.Button;
        assert (url_tab != null && url_tab.get_active ());
        assert (gh_tab != null && !gh_tab.get_sensitive () && gh_tab.get_tooltip_text () == "Hosting accounts arrive later");
        assert (repos_list != null && !repos_list.get_sensitive () && repos_list.get_tooltip_text () == "Hosting accounts arrive later");
        assert (filter_entry != null && !filter_entry.get_sensitive ());
        assert (clone_btn != null && !clone_btn.get_sensitive ());

        Gtk.Window? main_win = null;
        View.set_open_window_hook (win, (child) => { main_win = child; });
        var vm = view.view_model;
        vm.url = "https://git.orbital.example/team/cloned-app.git";
        vm.set_target_dir_from_browse (target_dir);
        assert (clone_btn.get_sensitive ());
        clone_btn.clicked ();
        wait_window_cond ("cloned repo main window opened", () => main_win != null && !vm.cloning);
        opened_repo_win = main_win;
        return tracker;
    }


    private static void run_git_flow_dialog_and_menu_workflow (
        RepoBuilder rb,
        string tmp,
        NoGit.Services.AppServices services,
        out WeakWindowTracker log_tracker,
        out WeakWindowTracker gf_tracker
    ) throws GLib.Error {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("s7 git-flow session ready",
            () => session != null && session.refs != null && session.config != null);

        var log_win = Navigator.get_default ().build_window_for (
            "log_window", null, new ViewContext (services, session, false)
        );
        log_tracker = new WeakWindowTracker (log_win, View.builder_of (log_win));
        log_win.present ();
        drain_pending ();

        // 1. Open Git-Flow setup dialog via repo.git_flow & save -> creates develop branch
        Gtk.Window? gf_dlg = null;
        View.set_open_window_hook (log_win, (child) => { gf_dlg = child; });
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.git_flow", null));
        wait_window_cond ("git-flow dialog opens", () => gf_dlg != null);
        View.set_open_window_hook (log_win, null);
        gf_tracker = new WeakWindowTracker (gf_dlg, View.builder_of (gf_dlg));

        var gf_b = View.builder_of (gf_dlg);
        var gf_view = View.for_window (gf_dlg) as WorkflowDialogView;
        assert (gf_b != null && gf_view != null && gf_view.git_flow_vm != null);
        var save_btn = gf_b.get_object ("gf_save_btn") as Gtk.Button;
        assert (save_btn != null);
        save_btn.clicked ();
        wait_window_cond ("git-flow saved & closed",
            () => !gf_dlg.get_visible () && NoGit.ViewModels.GitFlowConfig.load (session).is_initialized);

        // 2. Start Feature from Log toolbar menu action (repo.gf_feature)
        InputDialogView.set_test_handler ((vm) => {
            vm.value = "ui-feature";
            return vm.can_accept;
        });
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.gf_feature", null));
        wait_window_cond ("git-flow feature/ui-feature checked out",
            () => session.head != null && session.head.branch == "feature/ui-feature");
        InputDialogView.set_test_handler (null);

        save_btn = null;
        gf_b = null;
        gf_view = null;
        gf_dlg = null;
        log_win.close ();
        log_win = null;
        drain_pending ();
    }


    private static void test_commit_dialog_interactions () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("commit_dialog", make_test_app ());
            drain_window (win);
            var builder = View.builder_of (win);
            assert (builder != null);

            var radio_local = builder.get_object ("commit_radio_local") as Gtk.CheckButton;
            var radio_staged = builder.get_object ("commit_radio_staged") as Gtk.CheckButton;
            var count_lbl = builder.get_object ("commit_count_label") as Gtk.Label;
            var files_list = builder.get_object ("commit_files_list") as Gtk.ListView;
            var msg_view = builder.get_object ("commit_message_view") as Gtk.TextView;
            var ok_btn = builder.get_object ("commit_ok_btn") as Gtk.Button;
            var push_btn = builder.get_object ("commit_push_btn") as Gtk.Button;
            var more_chk = builder.get_object ("commit_more_options_check") as Gtk.CheckButton;
            var more_rev = builder.get_object ("commit_more_options_revealer") as Gtk.Revealer;
            var info_btn = builder.get_object ("commit_info_btn") as Gtk.MenuButton;
            assert (radio_local != null && radio_staged != null && count_lbl != null);
            assert (files_list != null && msg_view != null && ok_btn != null && push_btn != null);
            assert (more_chk != null && more_rev != null && info_btn != null && info_btn.get_popover () != null);

            // The shared demo session: its README.md conflict blocks committing, with a note.
            var dlg_view = View.for_window (win) as CommitDialogView;
            var note_lbl = builder.get_object ("commit_amend_note_label") as Gtk.Label;
            assert (dlg_view != null && dlg_view.view_model.session != null && note_lbl != null);
            var session = dlg_view.view_model.session;
            var fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
            assert (fake != null);
            msg_view.get_buffer ().set_text ("Blocked by the conflict", -1);
            assert (!ok_btn.get_sensitive ());
            assert (note_lbl.get_visible () && "Resolve" in note_lbl.get_label ());
            msg_view.get_buffer ().set_text ("", -1);
            // Resolve it for the selection checks; restored below for the other tests.
            var saved_conflicts = new Gee.HashMap<string, NoGit.Core.ConflictKind> ();
            saved_conflicts.set_all (fake.primary_state.conflict_by_path);
            fake.primary_state.conflict_by_path.clear ();
            fake.primary_state.rebuild_status ();
            bool resolved = false;
            ulong rid = session.refreshed.connect (() => { resolved = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("demo conflict resolved", () => resolved && !session.is_refreshing);
            session.disconnect (rid);
            assert (dlg_view.view_model.conflict_count == 0);

            // Initially Local Changes: 10 files, the staged ones checked, message empty -> buttons disabled
            assert (radio_local.get_active ());
            drain_pending ();
            assert (count_listview_items (files_list) == 10);
            assert (count_commit_file_icons (files_list) == 10);
            var checks = collect_row_checkbuttons (files_list);
            assert (checks.size == 10);
            int checked_n = 0;
            foreach (var c in checks) {
                if (c.get_active ()) {
                    checked_n++;
                }
            }
            assert (checked_n > 0 && checked_n < 10);
            assert (count_lbl.get_text () == "%d of 10 files selected".printf (checked_n));
            assert (dlg_view.view_model.checks_match_index ());
            assert (!ok_btn.get_sensitive ());
            assert (!push_btn.get_sensitive ());

            // Toggle to Staged Changes -> the checked files
            radio_staged.set_active (true);
            drain_pending ();
            int staged_n = count_listview_items (files_list);
            assert (staged_n == checked_n);
            assert (count_commit_file_icons (files_list) == staged_n);
            assert (count_lbl.get_text () == "%d files (~%d)".printf (staged_n, staged_n));

            // Toggle back to Local Changes -> 10 files, still the staged ones checked
            radio_local.set_active (true);
            drain_pending ();
            assert (count_listview_items (files_list) == 10);
            assert (count_lbl.get_text () == "%d of 10 files selected".printf (checked_n));

            // Select menu actions: Deselect All -> 0 selected, buttons insensitive
            assert (win.activate_action_variant ("dialog.deselect_all", null));
            assert (count_lbl.get_text () == "0 of 10 files selected" || count_lbl.get_text () == "0 files (~0)");
            assert (!ok_btn.get_sensitive ());
            assert (!push_btn.get_sensitive ());

            // Enter commit message while 0 files selected -> buttons still insensitive
            msg_view.get_buffer ().set_text ("Bind Ctrl+Shift+P shortcut preset", -1);
            assert (!ok_btn.get_sensitive ());
            assert (!push_btn.get_sensitive ());

            // Select All -> all 10 selected + non-empty message -> Commit and Commit & Push sensitive (Stage 6.4)
            assert (win.activate_action_variant ("dialog.select_all", null));
            assert (count_lbl.get_text () == "10 files (~10)");
            assert (ok_btn.get_sensitive ());
            assert (push_btn.get_sensitive ());

            // Uncheck one file + Invert Selection -> 1 of 10 selected
            checks = collect_row_checkbuttons (files_list);
            assert (checks.size == 10);
            checks.get (0).set_active (false);
            assert (count_lbl.get_text () == "9 of 10 files selected");
            assert (ok_btn.get_sensitive ());
            assert (win.activate_action_variant ("dialog.invert_selection", null));
            assert (count_lbl.get_text () == "1 of 10 files selected");
            assert (checks.get (0).get_active ());
            assert (!checks.get (1).get_active ());
            assert (ok_btn.get_sensitive ());

            // More Options revealer toggles
            assert (!more_rev.get_reveal_child ());
            more_chk.set_active (true);
            assert (more_rev.get_reveal_child ());
            more_chk.set_active (false);
            assert (!more_rev.get_reveal_child ());

            win.close ();
            drain_pending ();

            fake.primary_state.conflict_by_path.set_all (saved_conflicts);
            fake.primary_state.rebuild_status ();
            resolved = false;
            rid = session.refreshed.connect (() => { resolved = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("demo conflict restored", () => resolved && !session.is_refreshing);
            session.disconnect (rid);
        } catch (GLib.Error e) {
            error ("Unexpected error in commit dialog test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_add_branch_dialog_interactions () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("add_branch_dialog", make_test_app ());
            var builder = View.builder_of (win);
            var ab_view = View.for_window (win) as AddBranchDialogView;
            assert (builder != null && ab_view != null && ab_view.view_model != null);

            var session = ab_view.view_model.session;
            string? orig_branch = (session.head != null) ? session.head.branch : null;
            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn") as Gtk.Button;
            var checkout_btn = builder.get_object ("add_branch_checkout_btn") as Gtk.Button;
            var err_lbl = builder.get_object ("add_branch_error_label") as Gtk.Label;
            assert (entry != null && create_btn != null && checkout_btn != null && err_lbl != null);

            assert (!create_btn.get_sensitive ());
            assert (!checkout_btn.get_sensitive ());
            assert (!err_lbl.get_visible ());

            entry.set_text ("feature/vala-rewrite");
            assert (create_btn.get_sensitive ());
            assert (checkout_btn.get_sensitive ());
            assert (!err_lbl.get_visible ());

            entry.set_text ("bad branch");
            assert (!create_btn.get_sensitive ());
            assert (!checkout_btn.get_sensitive ());
            assert (err_lbl.get_visible ());

            entry.set_text ("develop");
            assert (!create_btn.get_sensitive ());
            assert ("already exists" in err_lbl.get_text ());

            assert (win.activate_action_variant ("dialog.suggest_branch", new GLib.Variant.string ("release/4.2.x")));
            assert (entry.get_text () == "release/4.2.x");
            assert (entry.get_position () == "release/4.2.x".length);
            assert (create_btn.get_sensitive ());
            assert (checkout_btn.get_sensitive ());

            bool closed = false;
            win.close_request.connect (() => {
                closed = true;
                return false;
            });
            drain_window (win);
            entry.set_text ("   ");
            GLib.Signal.emit_by_name (entry, "activate");
            drain_pending ();
            assert (!closed);
            var fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
            var saved_conflicts = new Gee.HashMap<string, NoGit.Core.ConflictKind> ();
            if (fake != null && fake.primary_state.conflict_by_path.size > 0) {
                saved_conflicts.set_all (fake.primary_state.conflict_by_path);
                fake.primary_state.conflict_by_path.clear ();
                fake.primary_state.rebuild_status ();
            }
            OperationFeedback.set_test_hook ((o, t, s, d) => {
                // Keep feedback alerts non-blocking if any error occurs.
            });
            entry.set_text ("feature/enter-submit");
            GLib.Signal.emit_by_name (entry, "activate");
            wait_window_cond ("add_branch_dialog closed after submit", () => closed);
            OperationFeedback.set_test_hook (null);
            drain_pending ();

            // Restore demo repo state cleanly for subsequent tests
            if (fake != null && orig_branch != null) {
                bool done = false;
                fake.switch_to.begin (session.info, new NoGit.Git.SwitchTarget.local (orig_branch), null, (o, r) => {
                    try { fake.switch_to.end (r); } catch (GLib.Error _e) {}
                    fake.delete_branch.begin (session.info, "feature/enter-submit", true, null, (o2, r2) => {
                        try { fake.delete_branch.end (r2); } catch (GLib.Error _e2) {}
                        done = true;
                    });
                });
                wait_window_cond ("demo branch restored", () => done);
                if (saved_conflicts.size > 0) {
                    fake.primary_state.conflict_by_path.set_all (saved_conflicts);
                    fake.primary_state.rebuild_status ();
                }
                bool refreshed = false;
                session.refresh_now.begin (
                    NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS,
                    (o, r) => {
                        session.refresh_now.end (r);
                        refreshed = true;
                    }
                );
                wait_window_cond ("demo session refreshed", () => refreshed);
            }
        } catch (GLib.Error e) {
            error ("Unexpected error in add branch dialog test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static Gtk.Widget nw_obj (Gtk.Builder b, string id) {
        var o = b.get_object (id) as Gtk.Widget;
        assert (o != null);
        return o;
    }

    /* Drops the worktrees a test added from the demo repository and reloads the list. */
    private static void nw_forget_worktrees (NoGit.Services.RepositorySession session, string[] paths) {
        var fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
        var st = fake.state_for (session.info);
        var keep = new Gee.ArrayList<NoGit.Core.WorktreeInfo> ();
        foreach (var w in st.worktrees) {
            if (!((w.path.get_path () ?? "") in paths)) {
                keep.add (w);
            }
        }
        st.worktrees.clear ();
        st.worktrees.add_all (keep);
        bool done = false;
        session.worktrees.refresh.begin ((o, r) => { session.worktrees.refresh.end (r); done = true; });
        wait_window_cond ("worktrees reloaded", () => done);
    }

    /* The New Worktree dialog: each mode, its command preview, validation, folder, color, Create. */
    private static void test_new_worktree_dialog () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("new_worktree_dialog", make_test_app ());
            drain_window (win);     // GTK ignores close () on a window that was never shown
            var b = View.builder_of (win);
            var view = View.for_window (win) as NewWorktreeDialogView;
            assert (view != null && view.view_model != null);
            var vm = view.view_model;
            var session = vm.session;
            wait_window_cond ("worktrees loaded", () => session.worktrees.loaded);
            var branch = (Gtk.Entry) nw_obj (b, "nw_branch_entry");
            var start = (Gtk.Entry) nw_obj (b, "nw_start_entry");
            var commit = (Gtk.Entry) nw_obj (b, "nw_commit_entry");
            var path = (Gtk.Entry) nw_obj (b, "nw_path_entry");
            var stack = (Gtk.Stack) nw_obj (b, "nw_mode_stack");
            var choice_msg = (Gtk.Label) nw_obj (b, "nw_choice_message");
            var folder_msg = (Gtk.Label) nw_obj (b, "nw_folder_message");
            var cmd = (Gtk.Label) nw_obj (b, "nw_command_label");
            var cmd_box = nw_obj (b, "nw_command_box");
            var create = (Gtk.Button) nw_obj (b, "nw_create_btn");
            var reset = (Gtk.Button) nw_obj (b, "nw_path_reset_btn");
            var err = (Gtk.Label) nw_obj (b, "nw_error_label");
            var dd = (Gtk.DropDown) nw_obj (b, "nw_existing_dropdown");
            var track = (Gtk.Label) nw_obj (b, "nw_track_note");

            // Nothing typed: a quiet prompt under the branch field, Create off, no command.
            assert (stack.visible_child_name == "new" && start.text == "HEAD");
            assert (!create.sensitive && !cmd_box.visible && !err.visible);
            assert (choice_msg.visible && choice_msg.label == "Enter a name for the new branch.");
            assert (choice_msg.has_css_class ("sg-secondary") && !choice_msg.has_css_class ("sg-nw-error"));
            assert (!folder_msg.visible);

            // New branch: the folder follows the name; the preview is the command Create runs.
            branch.text = "feature/wt-dialog";
            assert (GLib.Path.get_basename (path.text) == "features-odyssey-feature-wt-dialog");
            assert (GLib.Path.get_dirname (path.text) == GLib.Path.get_dirname (session.info.work_tree.get_path ()));
            assert (create.sensitive && cmd_box.visible && !choice_msg.visible);
            assert (cmd.label == NoGit.Git.WorktreeCommands.preview (vm.build_request ()));
            assert (cmd.label.has_prefix ("git worktree add ") && "feature/wt-dialog" in cmd.label);
            branch.text = "bad branch";
            assert (!create.sensitive && !cmd_box.visible && choice_msg.visible);
            assert (choice_msg.has_css_class ("sg-nw-error"));

            // Existing branch: the first free branch; a remote one notes the tracking branch it makes.
            ((Gtk.ToggleButton) nw_obj (b, "nw_mode_existing")).active = true;
            assert (vm.mode == NoGit.Git.WorktreeAddMode.EXISTING_BRANCH && stack.visible_child_name == "existing");
            var first = vm.first_selectable ();
            assert (first != null && vm.existing_branch == first.name);
            assert (((NoGit.ViewModels.WorktreeBranchChoice) dd.selected_item).name == first.name);
            assert (create.sensitive && first.name in cmd.label && !track.visible);
            NoGit.ViewModels.WorktreeBranchChoice? remote = null;
            for (uint i = 0; i < vm.branch_choices.get_n_items (); i++) {
                var ch = (NoGit.ViewModels.WorktreeBranchChoice) vm.branch_choices.get_item (i);
                if (ch.is_remote && vm.choice_for (ch.local_name) == null) {
                    remote = ch;
                    break;
                }
            }
            assert (remote != null);
            dd.selected = find_choice (vm, remote.name);
            assert (vm.existing_branch == remote.name && vm.track_remote);
            assert (track.visible && remote.local_name in track.label && remote.name in track.label);
            assert (create.sensitive && "--track" in cmd.label);

            // Commit or tag: detached; an empty field is only a prompt.
            ((Gtk.ToggleButton) nw_obj (b, "nw_mode_detached")).active = true;
            assert (stack.visible_child_name == "detached" && !create.sensitive);
            assert (choice_msg.label == "Enter a commit, tag or branch." && choice_msg.has_css_class ("sg-secondary"));
            commit.text = session.head.oid.hex;
            assert (create.sensitive && "--detach" in cmd.label);
            assert (GLib.Path.get_basename (path.text) == "features-odyssey-" + session.head.oid.hex.substring (0, 8));

            // Folder: a problem shows under the folder; the reset button brings back the suggestion.
            ((Gtk.ToggleButton) nw_obj (b, "nw_mode_new")).active = true;
            branch.text = "wt/dialog-stay";
            string suggested = path.text;
            assert (!reset.visible);
            path.text = "relative/folder";
            var hint = nw_obj (b, "nw_folder_hint");
            assert (vm.path_edited && reset.visible && !hint.visible && !create.sensitive);
            assert (folder_msg.visible && folder_msg.label == "Enter the full path of the folder." && !choice_msg.visible);
            reset.clicked ();
            assert (path.text == suggested && !reset.visible && hint.visible && !folder_msg.visible && create.sensitive);

            // Color swatches set the color; one is picked to start with.
            var colors = (Gtk.Box) nw_obj (b, "nw_color_box");
            Gtk.ToggleButton? orange = null;
            int checked = 0;
            for (var c = colors.get_first_child (); c != null; c = c.get_next_sibling ()) {
                var t = (Gtk.ToggleButton) c;
                checked += t.active ? 1 : 0;
                if (t.has_css_class ("sg-wt-orange")) {
                    orange = t;
                }
            }
            assert (checked == 1 && orange != null);
            orange.active = true;
            assert (vm.color == "orange");

            // A failed Create keeps the dialog open with git's message.
            bool closed = false;
            win.close_request.connect (() => { closed = true; return false; });
            ((Gtk.CheckButton) nw_obj (b, "nw_after_stay")).active = true;
            assert (vm.after == NoGit.ViewModels.WorktreeAfterCreate.STAY);
            var fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
            OperationFeedback.set_test_hook ((o, t, s2, d) => {});
            fake.fail_next (new NoGit.Core.GitError.FAILED ("disk full"), "worktree_add");
            create.clicked ();
            wait_window_cond ("error shown", () => err.visible);
            assert ("disk full" in err.label && !closed);

            // Create with "Stay here": the worktree exists with its color and the dialog closes.
            create.clicked ();
            wait_window_cond ("dialog closed", () => closed);
            OperationFeedback.set_test_hook (null);
            var made = session.worktrees.find_by_path (suggested);
            assert (made != null && made.color == "orange" && made.branch_label == "wt/dialog-stay");
            nw_forget_worktrees (session, { suggested });
            drain_pending ();
        } catch (GLib.Error e) {
            error ("new worktree dialog test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static uint find_choice (NoGit.ViewModels.NewWorktreeViewModel vm, string name) {
        for (uint i = 0; i < vm.branch_choices.get_n_items (); i++) {
            if (((NoGit.ViewModels.WorktreeBranchChoice) vm.branch_choices.get_item (i)).name == name) {
                return i;
            }
        }
        return Gtk.INVALID_LIST_POSITION;
    }

    /* Opens the dialog with `action` and returns it (`win`'s open-window hook catches it). */
    private static NewWorktreeDialogView nw_open (Gtk.Window win, string action, GLib.Variant? target) {
        Gtk.Window? opened = null;
        View.set_open_window_hook (win, (child) => { opened = child; });
        assert (((Gtk.Widget) win).activate_action_variant (action, target));
        wait_window_cond ("new worktree dialog opened", () => opened != null);
        View.set_open_window_hook (win, null);
        var v = View.for_window (opened) as NewWorktreeDialogView;
        assert (v != null && v.view_model != null && opened.get_transient_for () == win);
        return v;
    }

    /* Every entry point opens the dialog with its preset; "Then" switches here or opens a window. */
    private static void test_new_worktree_entry_points_and_after () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            var session = view.context.session;
            wait_window_cond ("worktrees loaded", () => session.worktrees.loaded);
            string head_hex = session.head.oid.hex;

            var plain = nw_open (win, "repo.new_worktree", null);
            assert (plain.view_model.mode == NoGit.Git.WorktreeAddMode.NEW_BRANCH && plain.view_model.start_point == "HEAD");
            plain.window.close ();
            var local = nw_open (win, "repo.new_worktree_for_branch", new GLib.Variant.string ("develop"));
            assert (local.view_model.mode == NoGit.Git.WorktreeAddMode.EXISTING_BRANCH);
            assert (local.view_model.existing_branch == "develop" && !local.view_model.track_remote);
            local.window.close ();
            var remote = nw_open (win, "repo.new_worktree_for_branch", new GLib.Variant.string ("origin/develop"));
            assert (remote.view_model.existing_branch == "origin/develop" && remote.view_model.track_remote);
            remote.window.close ();
            var at = nw_open (win, "repo.new_worktree_at", new GLib.Variant.string (head_hex));
            assert (at.view_model.mode == NoGit.Git.WorktreeAddMode.NEW_BRANCH && at.view_model.start_point == head_hex);
            at.window.close ();
            drain_pending ();

            // Branch menus: local branches not open anywhere and remote branches offer it; HEAD does not.
            var bvm = view.branches_vm;
            NoGit.ViewModels.BranchRow? dev = null, head = null, rdev = null;
            for (uint i = 0; i < bvm.local_branches.get_n_items (); i++) {
                var r = (NoGit.ViewModels.BranchRow) bvm.local_branches.get_item (i);
                if (r.name == "develop") dev = r;
                if (r.is_head) head = r;
            }
            for (uint i = 0; i < bvm.remote_branches.get_n_items (); i++) {
                var r = bvm.remote_branches.get_item (i) as NoGit.ViewModels.BranchRow;
                if (r != null && r.name == "origin/develop") rdev = r;
            }
            assert (dev != null && head != null && rdev != null);
            assert (menu_has (dev, "repo.new_worktree_for_branch", "develop"));
            assert (!menu_has (head, "repo.new_worktree_for_branch", head.name));
            assert (menu_has (rdev, "repo.new_worktree_for_branch", "origin/develop"));
            dev.checked_out_in = "elsewhere";
            assert (!menu_has (dev, "repo.new_worktree_for_branch", "develop"));
            dev.checked_out_in = "";

            // Dragging a branch row onto the Worktrees panel: the same rule, and the same dialog.
            assert (dev.can_open_in_new_worktree && !head.can_open_in_new_worktree && rdev.can_open_in_new_worktree);
            dev.checked_out_in = "elsewhere";
            assert (!dev.can_open_in_new_worktree);
            dev.checked_out_in = "";
            var plain_text = GLib.Value (typeof (string));
            plain_text.set_string ("develop");
            assert (PanelRows.branch_from_drop (plain_text) == null);
            var repo_drag = GLib.Value (typeof (string));
            repo_drag.set_string ("nogit-repo-tree:entry:1");
            assert (PanelRows.branch_from_drop (repo_drag) == null);
            var empty_drag = GLib.Value (typeof (string));
            empty_drag.set_string ("nogit-branch:");
            assert (PanelRows.branch_from_drop (empty_drag) == null);
            var stack = View.builder_of (win).get_object ("wt_worktrees_stack") as Gtk.Stack;
            assert (stack != null);
            bool has_drop = false;
            var ctrls = stack.observe_controllers ();
            for (uint i = 0; i < ctrls.get_n_items (); i++) {
                var dt = ctrls.get_item (i) as Gtk.DropTarget;
                if (dt != null && dt.actions == Gdk.DragAction.COPY && dt.preload) {
                    has_drop = true;
                }
            }
            assert (has_drop);
            assert (!WorktreesPanel.drop_branch (stack, plain_text));
            var branch_drag = GLib.Value (typeof (string));
            branch_drag.set_string ("nogit-branch:origin/develop");
            assert (PanelRows.branch_from_drop (branch_drag) == "origin/develop");
            Gtk.Window? dropped = null;
            View.set_open_window_hook (win, (child) => { dropped = child; });
            assert (WorktreesPanel.drop_branch (stack, branch_drag));
            wait_window_cond ("dialog opened by a drop", () => dropped != null);
            View.set_open_window_hook (win, null);
            var dropped_view = View.for_window (dropped) as NewWorktreeDialogView;
            assert (dropped_view != null && dropped_view.view_model.mode == NoGit.Git.WorktreeAddMode.EXISTING_BRANCH);
            assert (dropped_view.view_model.existing_branch == "origin/develop" && dropped_view.view_model.track_remote);
            dropped.close ();
            drain_pending ();

            // Then: switch this window to the new worktree.
            OperationFeedback.set_test_hook ((o, t, s2, d) => {});
            var sw = nw_open (win, "repo.new_worktree", null);
            sw.view_model.branch_name = "wt/switch-here";
            string sw_path = sw.view_model.path;
            assert (sw.view_model.after == NoGit.ViewModels.WorktreeAfterCreate.SWITCH_HERE);
            ((Gtk.Button) View.builder_of (sw.window).get_object ("nw_create_btn")).clicked ();
            wait_window_cond ("window switched", () => {
                var v = View.for_window (win) as MainWindowView;
                return v != null && v.context.session != null && v.context.session.info.work_tree != null
                    && v.context.session.info.work_tree.get_path () == sw_path;
            }, 10000000);

            // Then: open it in a new window; this one stays.
            int before = (int) Gtk.Window.get_toplevels ().get_n_items ();
            var nwin = nw_open (win, "repo.new_worktree", null);
            nwin.view_model.branch_name = "wt/new-window";
            nwin.view_model.after = NoGit.ViewModels.WorktreeAfterCreate.NEW_WINDOW;
            string nw_path = nwin.view_model.path;
            ((Gtk.Button) View.builder_of (nwin.window).get_object ("nw_create_btn")).clicked ();
            Gtk.Window? opened = null;
            wait_window_cond ("new window opened", () => {
                var tops = Gtk.Window.get_toplevels ();
                for (uint i = 0; i < tops.get_n_items (); i++) {
                    var w = (Gtk.Window) tops.get_item (i);
                    var v = View.for_window (w) as MainWindowView;
                    if (w != win && v != null && v.context.session != null && v.context.session.info.work_tree != null
                        && v.context.session.info.work_tree.get_path () == nw_path) {
                        opened = w;
                        return true;
                    }
                }
                return false;
            }, 10000000);
            assert (before >= 1);
            assert (((MainWindowView) View.for_window (win)).context.session.info.work_tree.get_path () == sw_path);
            OperationFeedback.set_test_hook (null);
            opened.close ();
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("new worktree entry points test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static bool menu_has (NoGit.ViewModels.BranchRow row, string action, string target) {
        var menu = new GLib.Menu ();
        PanelRows.populate_branch_menu (menu, row, "main");
        return model_has (menu, action, target);
    }

    private static bool model_has (GLib.MenuModel m, string action, string target) {
        for (int i = 0; i < m.get_n_items (); i++) {
            var sec = m.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null && model_has (sec, action, target)) {
                return true;
            }
            var a = m.get_item_attribute_value (i, GLib.Menu.ATTRIBUTE_ACTION, GLib.VariantType.STRING);
            var t = m.get_item_attribute_value (i, GLib.Menu.ATTRIBUTE_TARGET, GLib.VariantType.STRING);
            if (a != null && a.get_string () == action && t != null && t.get_string () == target) {
                return true;
            }
        }
        return false;
    }

    private static void test_dialog_weak_ref_finalization () {
        var sandbox = new WindowTestSandbox ();
        try {
            var t_commit = build_exercise_and_close_dialog ("commit_dialog");
            drain_pending ();
            t_commit.assert_all_finalized ();

            var t_commit_cancel = build_exercise_and_close_dialog ("commit_dialog", "commit_cancel_btn");
            drain_pending ();
            t_commit_cancel.assert_all_finalized ();

            var t_commit_ok = build_exercise_and_close_dialog ("commit_dialog", "commit_ok_btn");
            drain_pending ();
            t_commit_ok.assert_all_finalized ();

            var t_branch = build_exercise_and_close_dialog ("add_branch_dialog");
            drain_pending ();
            t_branch.assert_all_finalized ();

            var t_branch_cancel = build_exercise_and_close_dialog ("add_branch_dialog", "add_branch_cancel_btn");
            drain_pending ();
            t_branch_cancel.assert_all_finalized ();

            var t_branch_create = build_exercise_and_close_dialog ("add_branch_dialog", "add_branch_create_btn");
            drain_pending ();
            t_branch_create.assert_all_finalized ();

            var t_std = build_exercise_and_close_dialog ("standard_history");
            drain_pending ();
            t_std.assert_all_finalized ();

            var t_conflict = build_exercise_and_close_dialog ("conflict_solver");
            drain_pending ();
            t_conflict.assert_all_finalized ();

            var t_compare = build_exercise_and_close_dialog ("compare_editor");
            drain_pending ();
            t_compare.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in dialog finalization test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_main_window_triggers () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();

            var wt_win = Navigator.build_window ("working_tree_window", app);
            drain_window (wt_win);
            // Repository commands are window-scoped ("repo." group), not app-wide.
            assert (wt_win.get_application ().lookup_action ("commit") == null);
            var t_wt_win = trigger_modal_and_close (wt_win, "Commit", false, "repo.commit");
            drain_pending ();
            assert (t_wt_win.builder_ref.get () == null);
            assert (t_wt_win.win_ref.get () == null);

            // With another window open, repo.commit still opens the dialog on the window it fired in
            var log_win = Navigator.build_window ("log_window", app);
            drain_window (log_win);
            var t_wt_again = trigger_modal_and_close (wt_win, "Commit", false, "repo.commit");
            drain_pending ();
            t_wt_again.assert_all_finalized ();
            var t_log_commit = trigger_modal_and_close (log_win, "Commit", false, "repo.commit");
            drain_pending ();
            t_log_commit.assert_all_finalized ();
            log_win.close ();
            wt_win.close ();
            drain_pending ();

            var std_win = Navigator.build_window ("standard_history", app);
            drain_window (std_win);
            var t_std_btn = trigger_modal_and_close (std_win, "Add Branch", true, "");
            drain_pending ();
            assert (t_std_btn.builder_ref.get () == null);
            assert (t_std_btn.win_ref.get () == null);

            var t_std_win = trigger_modal_and_close (std_win, "Add Branch", false, "repo.add_branch");
            drain_pending ();
            assert (t_std_win.builder_ref.get () == null);
            assert (t_std_win.win_ref.get () == null);
            std_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in main window trigger test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_credential_dialog_layouts () {
        var sandbox = new WindowTestSandbox ();
        try {
            var tracker = run_credential_dialog_layouts_step ();
            drain_pending ();
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in credential dialog test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_push_dialog_and_commit_push_window () {
        var sandbox = new WindowTestSandbox ();
        try {
            // 1. Push dialog opens, toggles warning, finalizes cleanly
            var tracker = exercise_push_dialog_once ();
            drain_pending ();
            tracker.assert_all_finalized ();

            // 2. Standard Local push checkbox enabled + Commit & Push dialog button works & keeps commit on push error
            var std_win = Navigator.build_window ("standard_local_files", make_test_app ());
            drain_window (std_win, 1500, 1600);
            var std_b = View.builder_of (std_win);
            var std_view = View.for_window (std_win) as MainWindowView;
            assert (std_view != null && std_view.commit_box_vm != null);
            var std_push_chk = std_b.get_object ("std_local_commit_push_check") as Gtk.CheckButton;
            assert (std_push_chk != null && std_push_chk.get_sensitive ());

            // Check remote actions registered & delete_remote_head_branch disabled
            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win, 1500, 1600);
            var repo_grp = View.repo_actions_of (log_win);
            assert (repo_grp != null);
            assert (repo_grp.has_action ("push") && repo_grp.has_action ("push_to"));
            assert (repo_grp.has_action ("push_tag") && repo_grp.has_action ("delete_remote_tag"));
            assert (repo_grp.has_action ("delete_remote_branch"));
            assert (repo_grp.has_action ("delete_remote_head_branch"));
            assert (!repo_grp.get_action_enabled ("delete_remote_head_branch"));

            // Resolve conflict and open commit_dialog; reject push on remote to verify commit stays saved
            var demo_services = Navigator.get_default ().demo_services ();
            var fake = demo_services.raw_backend as NoGit.Fixtures.FakeGitBackend;
            assert (fake != null);
            var session = std_view.commit_box_vm.session;
            fake.primary_state.conflict_by_path.clear ();
            // Make the test self-contained: it needs a change to commit, not whatever an
            // earlier test left in the shared demo repository.
            fake.primary_state.worktree_files.set ("push_dialog_probe.txt", new GLib.Bytes ("probe\n".data));
            fake.primary_state.rebuild_status ();
            // "Add Tag and Push" creates the tag, then pushes that tag on its own.
            fake.reset_counts ();
            InputDialogView.set_test_handler ((ivm) => {
                assert (ivm.show_alt_ok && ivm.alt_ok_label == "Add Tag and Push");
                ivm.value = "v-add-and-push";
                ivm.accepted_alt = true;
                return ivm.can_accept;
            });
            assert (((Gtk.Widget) std_win).activate_action_variant ("repo.add_tag", null));
            wait_window_cond ("tag created and pushed", () => fake.push_calls == 1 && !session.operations.busy);
            InputDialogView.set_test_handler (null);
            bool tag_made = false;
            foreach (var r in session.refs) {
                if (r.kind == NoGit.Core.RefKind.TAG && r.short_name == "v-add-and-push") {
                    tag_made = true;
                }
            }
            assert (tag_made);

            fake.primary_state.push_rejection_reason = "protected branch";
            fake.reset_counts ();

            bool refreshed = false;
            ulong rid = session.refreshed.connect (() => { refreshed = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("conflict cleared", () => refreshed && !session.is_refreshing);
            session.disconnect (rid);

            string? hook_summary = null;
            OperationFeedback.set_test_hook ((outc, title, sum, det) => {
                hook_summary = sum;
            });

            var commit_dlg = View.open_from (std_win, "commit_dialog", true);
            assert (commit_dlg != null);
            drain_window (commit_dlg);
            var cb = View.builder_of (commit_dlg);
            var msg_view = cb.get_object ("commit_message_view") as Gtk.TextView;
            var push_btn = cb.get_object ("commit_push_btn") as Gtk.Button;
            assert (msg_view != null && push_btn != null);
            msg_view.get_buffer ().set_text ("Commit before rejected push", -1);
            assert (push_btn.get_sensitive ());
            NoGit.Core.Oid head_before_commit = session.head.oid;

            push_btn.clicked ();
            wait_window_cond ("push failure alert after commit", () => hook_summary != null);
            assert (!NoGit.Core.Oid.equal (session.head.oid, head_before_commit)); // commit stayed!
            assert ("saved locally" in hook_summary);
            assert (fake.push_calls == 1);

            OperationFeedback.set_test_hook (null);
            wait_window_cond ("push op finished", () => !session.operations.busy);
            log_win.close ();
            std_win.close ();
            drain_pending ();

            // 3. Working Tree push-after-commit checkbox + branch pill
            fake.reset_state ();
            fake.primary_state.conflict_by_path.clear ();
            fake.primary_state.rebuild_status ();
            fake.reset_counts ();
            bool reset_refreshed = false;
            ulong rrid = session.refreshed.connect (() => { reset_refreshed = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("wt push status ready", () => reset_refreshed && !session.is_refreshing);
            session.disconnect (rrid);

            var wt_win = Navigator.get_default ().build_window_for (
                "working_tree_window",
                make_test_app (),
                new ViewContext (demo_services, session, false)
            );
            drain_window (wt_win, 1500, 1600);
            var wt_b = View.builder_of (wt_win);
            var wt_view = View.for_window (wt_win) as MainWindowView;
            assert (wt_view != null && wt_view.commit_box_vm != null);
            var wt_branch_lbl = wt_b.get_object ("wt_commit_branch_label") as Gtk.Label;
            var wt_push_chk = wt_b.get_object ("wt_commit_push_check") as Gtk.CheckButton;
            var wt_msg = wt_b.get_object ("wt_commit_text") as Gtk.TextView;
            var wt_commit_btn = wt_b.get_object ("wt_commit_btn") as Gtk.Button;
            assert (wt_branch_lbl != null && wt_branch_lbl.get_label () != "");
            assert (wt_push_chk != null && wt_push_chk.get_sensitive ());
            wt_push_chk.set_active (true);
            wt_msg.get_buffer ().set_text ("WT commit and push", -1);
            wait_window_cond ("wt commit button sensitive", () => wt_commit_btn.get_sensitive ());
            wt_commit_btn.clicked ();
            wait_window_cond ("wt push-after-commit completes", () => fake.push_calls == 1 && !session.operations.busy);
            wt_win.close ();

            fake.reset_state ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in push dialog & commit+push test: %s", e.message);
        } finally {
            OperationFeedback.set_test_hook (null);
            var ds = Navigator.get_default ().demo_services ();
            var fb = ds.raw_backend as NoGit.Fixtures.FakeGitBackend;
            if (fb != null) {
                fb.reset_state ();
                fb.reset_counts ();
            }
            sandbox.cleanup ();
        }
    }


    private static void test_pull_dialog_toolbar_and_sync_window () {
        var sandbox = new WindowTestSandbox ();
        try {
            // 1. Pull dialog opens, toggles options, finalizes cleanly
            var tracker = exercise_pull_dialog_once ();
            drain_pending ();
            tracker.assert_all_finalized ();

            // 2. Log window toolbar Pull (ff-only diverged -> Merge/Rebase choice -> Merge) + Sync
            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win, 1500, 1600);
            var repo_grp = View.repo_actions_of (log_win);
            assert (repo_grp != null && repo_grp.has_action ("pull") && repo_grp.has_action ("pull_dialog") && repo_grp.has_action ("sync"));

            var demo_services = Navigator.get_default ().demo_services ();
            var fake = demo_services.raw_backend as NoGit.Fixtures.FakeGitBackend;
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (fake != null && log_view != null && log_view.branches_vm != null);
            var session = log_view.branches_vm.session;
            demo_services.settings.pull_strategy = NoGit.Services.PullStrategy.FF_ONLY;
            reset_demo_session (fake, session);

            // Confirm autostash for dirty tree, and pick "Merge" in the diverged choice dialog!
            bool saw_autostash_prompt = false;
            bool saw_diverged_choice = false;
            Confirm.set_test_handler ((title, body, destr, opt_lbl, ref opt) => {
                if ("Uncommitted Changes" in title) {
                    saw_autostash_prompt = true;
                    return true;
                }
                return true;
            });
            Confirm.set_choose_test_handler ((title, body, buttons, def_b, can_b) => {
                if ("Cannot Fast-Forward" in title) {
                    saw_diverged_choice = true;
                    assert ("Merge" in buttons && "Rebase" in buttons);
                    return 1; // Merge
                }
                return def_b;
            });

            fake.reset_counts ();
            NoGit.Core.Oid head_before_pull = session.head.oid;
            log_win.activate_action ("repo.pull", null);
            wait_window_cond ("ff-only diverged resolved via merge choice", () =>
                saw_autostash_prompt && saw_diverged_choice && !NoGit.Core.Oid.equal (session.head.oid, head_before_pull)
                && !session.operations.network_busy && !session.operations.busy
            );

            // Sync pulls and pushes
            demo_services.settings.pull_strategy = NoGit.Services.PullStrategy.MERGE;
            fake.reset_counts ();
            log_win.activate_action ("repo.sync", null);
            wait_window_cond ("sync completed pull + push", () =>
                fake.fetch_calls >= 1 && fake.push_calls >= 1 && !session.operations.network_busy && !session.operations.busy
            );

            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            reset_demo_session (fake, session, false);
            log_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in pull dialog & sync window test: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            sandbox.cleanup ();
        }
    }


    private static void test_clone_wizard_providers_and_open_repo () {
        var sandbox = new WindowTestSandbox ();
        try {
            string dest = Path.build_filename (sandbox.tmp_dir, "cloned-app");
            Gtk.Window? opened_repo_win = null;
            var tracker = build_clone_wizard_step (out opened_repo_win, dest);
            assert (opened_repo_win != null);
            assert (View.for_window (opened_repo_win) is MainWindowView);
            opened_repo_win.close ();
            opened_repo_win = null;
            drain_pending ();
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in clone wizard UI test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_remote_error_ux_actions () {
        var sandbox = new WindowTestSandbox ();
        OperationFeedback.set_test_hook (null);
        try {
            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win, 1500, 1600);
            var demo_services = Navigator.get_default ().demo_services ();
            var fake = demo_services.raw_backend as NoGit.Fixtures.FakeGitBackend;
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (fake != null && log_view != null && log_view.branches_vm != null);
            var session = log_view.branches_vm.session;
            reset_demo_session (fake, session, false);

            // 1. REMOTE_NOT_FOUND -> Edit Remote... opens repo_settings directly on remotes tab
            Gtk.Window? opened_settings = null;
            View.set_open_window_hook (log_win, (child) => { opened_settings = child; });
            fake.fail_next (
                new NoGit.Core.GitError.REMOTE_NOT_FOUND ("fatal: repository 'https://example.org/org/missing.git/' not found"),
                "fetch"
            );
            log_win.activate_action ("repo.fetch", null);
            wait_window_cond ("remote not found error dialog shown", () =>
                OperationFeedback.active_error_dialog_of (log_win) != null && !session.operations.network_busy
            );
            var err_dlg = OperationFeedback.active_error_dialog_of (log_win);
            assert (err_dlg != null);
            var edit_btn = find_button_by_name (err_dlg, "op_feedback_remote_btn_edit_remote");
            assert (edit_btn != null);
            edit_btn.clicked ();
            wait_window_cond ("repo_settings opened on remotes tab", () => opened_settings != null);
            var rs_stack = View.builder_of (opened_settings).get_object ("repo_settings_stack") as Gtk.Stack;
            assert (rs_stack != null && rs_stack.get_visible_child_name () == "remotes");
            opened_settings.close ();
            opened_settings = null;
            drain_pending ();

            // 2. AUTH_FAILED -> Try Again replays the fetch cleanly
            fake.reset_counts ();
            fake.fail_next (
                new NoGit.Core.GitError.AUTH_FAILED ("Authentication failed for 'https://github.com/org/app.git/'"),
                "fetch"
            );
            log_win.activate_action ("repo.fetch", null);
            wait_window_cond ("auth error dialog shown", () =>
                OperationFeedback.active_error_dialog_of (log_win) != null && !session.operations.network_busy
            );
            var auth_dlg = OperationFeedback.active_error_dialog_of (log_win);
            var try_btn = find_button_by_name (auth_dlg, "op_feedback_remote_btn_try_again");
            assert (try_btn != null);
            int before_retry_fetches = fake.fetch_calls;
            try_btn.clicked ();
            wait_window_cond ("retried fetch incremented", () => fake.fetch_calls > before_retry_fetches);
            wait_window_cond ("error dialog dismissed", () => OperationFeedback.active_error_dialog_of (log_win) == null);
            wait_window_cond ("network idle after retry", () => !session.operations.network_busy);

            // 3. REJECTED_NON_FF -> offers Pull and Push + Force Push...
            fake.fail_next (
                new NoGit.Core.GitError.REJECTED_NON_FF ("! [rejected] feature/2284-keyboard-command-shortcuts -> feature/2284-keyboard-command-shortcuts (fetch first)"),
                "push"
            );
            log_win.activate_action ("repo.push", null);
            wait_window_cond ("non-ff push error dialog shown", () =>
                OperationFeedback.active_error_dialog_of (log_win) != null && !session.operations.network_busy
            );
            var nff_dlg = OperationFeedback.active_error_dialog_of (log_win);
            assert (find_button_by_name (nff_dlg, "op_feedback_remote_btn_pull_and_push") != null);
            assert (find_button_by_name (nff_dlg, "op_feedback_remote_btn_force_push") != null);
            nff_dlg.destroy ();
            drain_pending ();

            View.set_open_window_hook (log_win, null);
            reset_demo_session (fake, session, false);
            log_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in remote error UX test: %s", e.message);
        } finally {
            OperationFeedback.set_test_hook (null);
            sandbox.cleanup ();
        }
    }


    private static void test_text_tags_and_branch_swatches () {
        var sandbox = new WindowTestSandbox ();
        try {
            var std_win = Navigator.build_window ("standard_history", make_test_app ());
            var std_b = View.builder_of (std_win);
            assert (std_b != null);
            var diff_right = std_b.get_object ("std_history_diff_right") as Gtk.TextView;
            assert (diff_right != null);
            var tag_table = diff_right.get_buffer ().get_tag_table ();
            assert (tag_table.lookup ("diff-added") != null);
            assert (tag_table.lookup ("diff-modified") != null);
            assert (tag_table.lookup ("diff-modified-inline") != null);
            assert (tag_table.lookup ("line-no") != null);
            std_win.close ();
            drain_pending ();

            var cs_win = Navigator.build_window ("conflict_solver", make_test_app ());
            var cs_b = View.builder_of (cs_win);
            assert (cs_b != null);
            var working_view = cs_b.get_object ("conflict_working_view") as Gtk.TextView;
            assert (working_view != null);
            var cs_tags = working_view.get_buffer ().get_tag_table ();
            assert (cs_tags.lookup ("conflict_unresolved") != null);
            assert (cs_tags.lookup ("conflict_resolved") != null);
            assert (cs_tags.lookup ("conflict_base") != null);
            cs_win.close ();
            drain_pending ();

            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win);
            var log_b = View.builder_of (log_win);
            assert (log_b != null);
            var branches_list = log_b.get_object ("log_branches_list") as Gtk.ListView;
            assert (branches_list != null);
            int swatches = count_drawing_areas_in_widget (branches_list);
            assert (swatches >= 4);
            log_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in text tags / branch swatches test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_branches_dialog_and_menu_actions () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-branch56-XXXXXX");
            run_git (tmp, "init -q -b main");
            run_git (tmp, "config user.name 'Win Test'");
            run_git (tmp, "config user.email 'win@example.com'");
            string data_path = Path.build_filename (tmp, "data.txt");
            FileUtils.set_contents (data_path, "v1\n");
            run_git (tmp, "add data.txt");
            run_git (tmp, "commit -q -m 'c1 base'");
            string c1_hex = git_out (tmp, "rev-parse HEAD");

            // Unmerged topic branch from c1
            run_git (tmp, "checkout -q -b unmerged");
            FileUtils.set_contents (Path.build_filename (tmp, "topic.txt"), "topic\n");
            run_git (tmp, "add topic.txt");
            run_git (tmp, "commit -q -m 'c3 unmerged'");

            // Back to main with c2 changing data.txt
            run_git (tmp, "checkout -q main");
            FileUtils.set_contents (data_path, "v2\n");
            run_git (tmp, "commit -q -am 'c2 main'");

            // Configured remote ref for tracking branch switch
            run_git (tmp, "config remote.origin.url https://example.invalid/repo.git");
            run_git (tmp, "config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'");
            run_git (tmp, "update-ref refs/remotes/origin/srv-fix " + c1_hex);

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("branch56 session ready",
                () => session != null && session.refs != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var b = View.builder_of (win);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null && std_view.branches_vm != null);
            wait_window_cond ("graph & branches loaded",
                () => std_view.graph_vm.row_count >= 2 && std_view.branches_vm.local_branches.get_n_items () >= 2);
            drain_window (win);

            // 1. Select c1 in graph & open Add Branch via repo.add_branch -> creates at c1 without checkout
            int c1_row = std_view.graph_vm.row_of_oid (c1_hex);
            assert (c1_row >= 0);
            std_view.graph_vm.selected_index = c1_row;

            Gtk.Window? opened_ab = null;
            View.set_open_window_hook (win, (child) => {
                opened_ab = child;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.add_branch", null));
            wait_window_cond ("add_branch_dialog opened", () => opened_ab != null);
            var ab_view = View.for_window (opened_ab) as AddBranchDialogView;
            var ab_b = View.builder_of (opened_ab);
            assert (ab_view != null && ab_view.view_model != null && ab_b != null);
            assert (ab_view.view_model.start_point == c1_hex);
            var ab_entry = ab_b.get_object ("add_branch_entry") as Gtk.Entry;
            var ab_create = ab_b.get_object ("add_branch_create_btn") as Gtk.Button;
            var ab_err = ab_b.get_object ("add_branch_error_label") as Gtk.Label;
            assert (ab_entry != null && ab_create != null && ab_err != null);
            ab_entry.set_text ("bad branch");
            assert (!ab_create.get_sensitive () && ab_err.get_visible ());
            ab_entry.set_text ("created/at-c1");
            assert (ab_create.get_sensitive () && !ab_err.get_visible ());
            bool ab_closed = false;
            opened_ab.close_request.connect (() => { ab_closed = true; return false; });
            ab_create.clicked ();
            wait_window_cond ("add_branch_dialog closed after create", () => ab_closed);
            wait_window_cond ("created/at-c1 visible in branches", () => std_view.branches_vm.has_local_branch ("created/at-c1"));
            assert (git_out (tmp, "rev-parse created/at-c1") == c1_hex);
            assert (git_out (tmp, "rev-parse --abbrev-ref HEAD") == "main");
            opened_ab = null;
            ab_view = null;
            ab_b = null;
            View.set_open_window_hook (win, null);

            // 2. Double-click branch row in Branches list to switch
            var br_list = b.get_object ("std_history_branches_list") as Gtk.ListView;
            assert (br_list != null);
            // The branch sits in a closed "created" folder of the tree.
            int target_pos = branch_list_position (br_list, "created/at-c1");
            assert (target_pos >= 0);
            var target_item = ((Gtk.TreeListRow) br_list.get_model ().get_item ((uint) target_pos)).get_item ();
            assert (((NoGit.ViewModels.BranchRow) target_item).leaf_name == "at-c1");
            br_list.activate ((uint) target_pos);
            wait_window_cond ("switched via double-click", () => session.head != null && session.head.branch == "created/at-c1");

            // Current branch delete disabled action check + unmerged branch delete with confirmation
            var repo_grp = View.repo_actions_of (win);
            assert (repo_grp != null);
            var del_cur_act = repo_grp.lookup_action ("delete_current_branch");
            assert (del_cur_act != null && !del_cur_act.get_enabled ());

            int del_asks = 0;
            bool saw_force = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                del_asks++;
                if (destructive == "Force Delete") {
                    saw_force = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.delete_branch", new GLib.Variant.string ("unmerged")));
            wait_window_cond ("unmerged branch force-deleted",
                () => !std_view.branches_vm.has_local_branch ("unmerged") && !session.operations.busy);
            Confirm.set_test_handler (null);
            assert (del_asks == 2 && saw_force);

            // 3. Rename branch via InputDialogView (Finding 8 nit)
            InputDialogView.set_test_handler ((ivm) => {
                ivm.value = "created/renamed";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.rename_branch", new GLib.Variant.string ("created/at-c1")));
            wait_window_cond ("branch renamed",
                () => session.head.branch == "created/renamed" && !std_view.branches_vm.has_local_branch ("created/at-c1"));
            InputDialogView.set_test_handler (null);

            // 4. Switch remote branch via a double-click in the Branches panel's origin category,
            // then prompt when local exists
            int rem_pos = branch_list_position (br_list, "origin/srv-fix");
            if (rem_pos < 0) {
                drain_window (win);
                rem_pos = branch_list_position (br_list, "origin/srv-fix");
            }
            assert (rem_pos >= 0);
            br_list.activate ((uint) rem_pos);
            wait_window_cond ("remote tracking branch created & switched",
                () => session.head.branch == "srv-fix" && !session.operations.busy);

            // Nit 8: when local 'srv-fix' already tracks 'origin/srv-fix', switching from main offers
            // "Switch to 'srv-fix'" as default or "Create With Another Name…".
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("switched to main before remote re-check",
                () => session.head.branch == "main" && !session.operations.busy);

            bool saw_existing_choice = false;
            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, can_btn) => {
                saw_existing_choice = (def_btn == 2 && ("Switch to 'srv-fix'" in buttons[2]));
                return def_btn;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_remote", new GLib.Variant.string ("origin/srv-fix")));
            wait_window_cond ("switched to existing tracking branch srv-fix",
                () => session.head.branch == "srv-fix" && !session.operations.busy && saw_existing_choice);
            Confirm.set_choose_test_handler (null);

            int rem_prompts = 0;
            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, can_btn) => {
                return 1;   // "Create With Another Name…"
            });
            InputDialogView.set_test_handler ((ivm) => {
                rem_prompts++;
                assert ("srv-fix" in ivm.banner_subtitle);
                ivm.value = "srv-fix-2";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_remote", new GLib.Variant.string ("origin/srv-fix")));
            wait_window_cond ("alternate local tracking branch switched",
                () => session.head.branch == "srv-fix-2" && !session.operations.busy);
            InputDialogView.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            assert (rem_prompts == 1);

            // 5. Dirty file triggers WOULD_OVERWRITE -> confirm Stash and Switch -> switches and saves stash
            FileUtils.set_contents (data_path, "dirty local modification\n");
            bool saw_stash_offer = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch" && "data.txt" in body) {
                    saw_stash_offer = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("stash and switch completed",
                () => session.head.branch == "main" && !session.operations.busy && saw_stash_offer);
            Confirm.set_test_handler (null);
            assert (git_out (tmp, "stash list") != "");

            // 6. Graph checkout of a commit a local branch points at: the prompt offers the
            // branch or a detached HEAD; choosing detached checks out the commit.
            bool saw_detach = false;
            Confirm.set_choose_test_handler ((title, body, buttons, def, cancel) => {
                saw_detach = ("detached" in body && buttons.length == 3 && buttons[1] == "Check Out Detached");
                return 1;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.checkout_commit", new GLib.Variant.string (c1_hex)));
            wait_window_cond ("detached checkout completed",
                () => session.head.detached && NoGit.Core.Oid.equal (session.head.oid, NoGit.Core.Oid.parse (c1_hex)) && !session.operations.busy);
            Confirm.set_choose_test_handler (null);
            assert (saw_detach);

            // 7. Double-clicking a branch pill in the graph switches to it; the checked-out
            // branch's pill does nothing.
            var graph_canvas = b.get_object ("std_history_graph_canvas") as Gtk.DrawingArea;
            var gc = GraphCanvas.of (graph_canvas);
            assert (gc != null && graph_canvas.get_width () > 0);
            string main_hex = git_out (tmp, "rev-parse main");
            wait_window_cond ("graph shows detached HEAD",
                () => std_view.graph_vm.row_of_oid (main_hex) >= 0 && std_view.graph_vm.head_row () == std_view.graph_vm.row_of_oid (c1_hex));
            std_view.graph_vm.selected_index = std_view.graph_vm.row_of_oid (main_hex);
            drain_window (win);
            double main_y = std_view.graph_vm.row_of_oid (main_hex) * Renderers.GRAPH_ROW_HEIGHT
                + Renderers.GRAPH_ROW_HEIGHT * 0.5 - gc.adjustment.get_value ();
            assert (!gc.activate_pill_at (2.0, main_y));   // the lanes, not a pill
            assert (activate_graph_pill (gc, graph_canvas, std_view.graph_vm, main_hex, "main"));
            wait_window_cond ("pill double-click switched to main",
                () => session.head.branch == "main" && !session.head.detached && !session.operations.busy);
            wait_window_cond ("graph shows main as HEAD",
                () => std_view.graph_vm.head_row () == std_view.graph_vm.row_of_oid (main_hex));
            assert (!activate_graph_pill (gc, graph_canvas, std_view.graph_vm, main_hex, "▶ main"));
            assert (session.head.branch == "main");

            win.close ();
            services.shutdown ();
            win = null;
            b = null;
            std_view = null;
            br_list = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.6 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            InputDialogView.set_test_handler (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }


    private static void test_branches_stash_and_switch_errors () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-branch56rev-XXXXXX");
            run_git (tmp, "init -q -b main");
            run_git (tmp, "config user.name 'Win Rev Test'");
            run_git (tmp, "config user.email 'rev@example.com'");
            string data_path = Path.build_filename (tmp, "data.txt");
            FileUtils.set_contents (data_path, "v1\n");
            run_git (tmp, "add data.txt");
            run_git (tmp, "commit -q -m 'c1 base'");
            string c1_hex = git_out (tmp, "rev-parse HEAD");

            // Branch with untracked-conflict file
            run_git (tmp, "checkout -q -b has-untr");
            FileUtils.set_contents (Path.build_filename (tmp, "untr.txt"), "from-branch\n");
            run_git (tmp, "add untr.txt");
            run_git (tmp, "commit -q -m 'add untr'");

            // Back to main with c2 modifying data.txt
            run_git (tmp, "checkout -q main");
            FileUtils.set_contents (data_path, "v2\n");
            run_git (tmp, "commit -q -am 'c2 main'");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("rev56 cli session ready",
                () => session != null && session.refs != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null);
            wait_window_cond ("rev56 graph loaded", () => std_view.graph_vm.row_count >= 2);
            drain_window (win);

            // Finding 1: Add Branch at older commit (c1) -> Create and switch -> Stash and Switch
            FileUtils.set_contents (data_path, "dirty-for-create\n");
            int c1_row = std_view.graph_vm.row_of_oid (c1_hex);
            assert (c1_row >= 0);
            std_view.graph_vm.selected_index = c1_row;

            Gtk.Window? opened_ab = null;
            View.set_open_window_hook (win, (child) => { opened_ab = child; });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.add_branch", null));
            wait_window_cond ("rev56 add_branch_dialog opened", () => opened_ab != null);
            var ab_b = View.builder_of (opened_ab);
            var ab_entry = ab_b.get_object ("add_branch_entry") as Gtk.Entry;
            var ab_chk_btn = ab_b.get_object ("add_branch_checkout_btn") as Gtk.Button;
            assert (ab_entry != null && ab_chk_btn != null);
            ab_entry.set_text ("created/stash-switch");
            bool ab_closed = false;
            opened_ab.close_request.connect (() => { ab_closed = true; return false; });

            bool saw_create_stash = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch" && "data.txt" in body) {
                    saw_create_stash = true;
                }
                return true;
            });
            ab_chk_btn.clicked ();
            wait_window_cond ("create-and-switch stashed and closed dialog",
                () => ab_closed && saw_create_stash && session.head.branch == "created/stash-switch" && !session.operations.busy);
            Confirm.set_test_handler (null);
            View.set_open_window_hook (win, null);
            assert (git_out (tmp, "rev-parse created/stash-switch") == c1_hex);
            assert ("Before switching" in git_out (tmp, "stash list"));

            // Finding 2 (untracked blocker): untracked untr.txt blocks switch to has-untr -> stash -u -> in stash@{0}^3
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("switched back to main", () => session.head.branch == "main" && !session.operations.busy);
            FileUtils.set_contents (Path.build_filename (tmp, "untr.txt"), "local-untracked\n");
            bool saw_untracked_note = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch"
                    && "untr.txt" in body
                    && "Untracked files untr.txt will be stashed too" in body) {
                    saw_untracked_note = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("has-untr")));
            wait_window_cond ("untracked stash and switch completed",
                () => session.head.branch == "has-untr" && !session.operations.busy && saw_untracked_note);
            Confirm.set_test_handler (null);
            assert (git_out (tmp, "show stash@{0}^3:untr.txt") == "local-untracked");

            // Finding 3: Unsuppressed direct ops.switch_to still triggers OperationFeedback alert on WOULD_OVERWRITE
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("switched back to main for finding 3",
                () => session.head.branch == "main" && !session.operations.busy);
            FileUtils.set_contents (Path.build_filename (tmp, "untr.txt"), "unsuppressed-untracked\n");
            int ow_alerts = 0;
            bool saw_ow_error = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                ow_alerts++;
                if (outcome.error is NoGit.Core.GitError.WOULD_OVERWRITE) {
                    saw_ow_error = true;
                }
            });
            NoGit.Services.OpOutcome? direct_out = null;
            session.operations.switch_to.begin (new NoGit.Git.SwitchTarget.local ("has-untr"), false, false, (o, r) => {
                direct_out = session.operations.switch_to.end (r);
            });
            wait_window_cond ("unsuppressed switch_to triggered feedback alert",
                () => direct_out != null && ow_alerts == 1 && saw_ow_error);
            OperationFeedback.set_test_hook (null);

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            drain_pending ();

            // Finding 2 (post-stash forced failure alert): fake-backed window shows "Your changes were stashed..."
            var fake = new NoGit.Fixtures.FakeGitBackend ();
            var f_settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var f_services = new NoGit.Services.AppServices (fake, f_settings, null, 0, false, false);
            NoGit.Services.RepositorySession? f_sess = null;
            f_services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { f_sess = f_services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("fake rev56 session ready",
                () => f_sess != null && f_sess.refs != null && f_sess.head != null && !f_sess.is_refreshing);
            var st = fake.primary_state;
            st.conflict_by_path.clear ();
            st.rebuild_status ();
            var f_ctx = new ViewContext (f_services, f_sess, false);
            var f_win = Navigator.get_default ().build_window_for ("standard_history", null, f_ctx);

            // Commit a file on a new branch, switch back to orig, dirty that file, and fail post-stash switch_to
            string orig_br = st.head.branch;
            bool prep_done = false;
            fake.create_branch.begin (f_sess.info, "fail-target", orig_br, true, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { error (e.message); }
                st.worktree_files.set ("stash_fail.txt", new GLib.Bytes ("v2\n".data));
                st.index_files.set ("stash_fail.txt", new GLib.Bytes ("v2\n".data));
                st.rebuild_status ();
                fake.commit.begin (f_sess.info, new NoGit.Git.CommitRequest () { message = "add stash_fail" }, null, (o2, r2) => {
                    try { fake.commit.end (r2); } catch (GLib.Error e) { error (e.message); }
                    fake.switch_to.begin (f_sess.info, new NoGit.Git.SwitchTarget.local (orig_br), null, (o3, r3) => {
                        try { fake.switch_to.end (r3); } catch (GLib.Error e) { error (e.message); }
                        prep_done = true;
                    });
                });
            });
            wait_window_cond ("fake branch prep done", () => prep_done);
            st.worktree_files.set ("stash_fail.txt", new GLib.Bytes ("dirty\n".data));
            st.rebuild_status ();
            bool f_ref = false;
            f_sess.refresh_now.begin (NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS, (o, r) => {
                f_sess.refresh_now.end (r);
                f_ref = true;
            });
            wait_window_cond ("fake session refreshed", () => f_ref);

            bool saw_stashed_fail_alert = false;
            int stashes_before = st.stashes.size;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if ("Your changes were stashed as 'Before switching' (stash@{0}); the switch failed:" in summary) {
                    saw_stashed_fail_alert = true;
                }
            });
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch") {
                    fake.fail_next (new NoGit.Core.GitError.FAILED ("forced post-stash switch error"), "switch_to");
                    return true;
                }
                return false;
            });
            assert (((Gtk.Widget) f_win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("fail-target")));
            wait_window_cond ("post-stash forced failure alert shown",
                () => saw_stashed_fail_alert && st.stashes.size == stashes_before + 1 && !f_sess.operations.busy);
            OperationFeedback.set_test_hook (null);
            Confirm.set_test_handler (null);

            // R2: When stash_push saved nothing (clean worktree), failed retry must NOT claim stash@{0} was saved
            bool f_ref2 = false;
            f_sess.refresh_now.begin (NoGit.Services.RefreshScope.STATUS | NoGit.Services.RefreshScope.STASHES, (o, r) => {
                f_sess.refresh_now.end (r);
                f_ref2 = true;
            });
            wait_window_cond ("fake clean refresh done", () => f_ref2);

            int stashes_before_noop = st.stashes.size;
            bool saw_clean_fail_alert = false;
            bool wrongly_claimed_stash = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if ("stash@{0}" in summary || "Your changes were stashed" in summary) {
                    wrongly_claimed_stash = true;
                }
                if ("forced clean post-stash error" in summary && title == "Switching branch Failed") {
                    saw_clean_fail_alert = true;
                }
            });
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch") {
                    fake.fail_next (new NoGit.Core.GitError.FAILED ("forced clean post-stash error"), "switch_to");
                    return true;
                }
                return false;
            });
            fake.fail_next (
                new NoGit.Core.GitError.WOULD_OVERWRITE (
                    "error: Your local changes to the following files would be overwritten by checkout:\n\tstash_fail.txt\nAborting"
                ),
                "switch_to"
            );
            assert (((Gtk.Widget) f_win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("fail-target")));
            wait_window_cond ("clean post-stash forced failure alert shown",
                () => saw_clean_fail_alert && st.stashes.size == stashes_before_noop && !f_sess.operations.busy);
            assert (!wrongly_claimed_stash);
            OperationFeedback.set_test_hook (null);
            Confirm.set_test_handler (null);

            f_win.close ();
            f_services.shutdown ();
            f_win = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.6 review test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            InputDialogView.set_test_handler (null);
            OperationFeedback.set_test_hook (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }


    private static void test_tags_and_stashes_dialogs_menus_and_show_changes () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-tagstash57-XXXXXX");
            run_git (tmp, "init -q -b main");
            run_git (tmp, "config user.name 'Tag Stash Test'");
            run_git (tmp, "config user.email 'tagstash@example.com'");
            string f_path = Path.build_filename (tmp, "app.txt");
            FileUtils.set_contents (f_path, "v1\n");
            run_git (tmp, "add app.txt");
            run_git (tmp, "commit -q -m 'c1 initial'");
            string c1_hex = git_out (tmp, "rev-parse HEAD");

            FileUtils.set_contents (f_path, "v2\n");
            run_git (tmp, "commit -q -am 'c2 update'");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("step57 cli session ready",
                () => session != null && session.refs != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var b = View.builder_of (win);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null && std_view.branches_vm != null);
            wait_window_cond ("step57 graph loaded", () => std_view.graph_vm.row_count >= 2);
            drain_window (win);

            var repo_grp = View.repo_actions_of (win);
            var apply_act = repo_grp.lookup_action ("apply_stash");
            var save_act = repo_grp.lookup_action ("save_stash");
            assert (apply_act != null && !apply_act.get_enabled ());
            assert (save_act != null && !save_act.get_enabled ());   // Finding 3: disabled on clean tree

            // 1. Add annotated tag at selected graph commit (c1) via repo.add_tag
            int c1_row = std_view.graph_vm.row_of_oid (c1_hex);
            assert (c1_row >= 0);
            std_view.graph_vm.selected_index = c1_row;
            InputDialogView.set_test_handler ((ivm) => {
                assert (c1_hex.substring (0, 8) in ivm.banner_subtitle);
                ivm.value = "v1.0-graph";
                ivm.message = "Tagged from graph";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.add_tag", null));
            wait_window_cond ("v1.0-graph tag visible", () => std_view.branches_vm.tags.get_n_items () == 1 && !session.operations.busy);
            InputDialogView.set_test_handler (null);
            assert (git_out (tmp, "cat-file -t v1.0-graph") == "tag");
            assert (git_out (tmp, "rev-parse v1.0-graph^{commit}") == c1_hex);

            // Create lightweight tag via repo.create_tag_at and delete with Confirm via repo.delete_tag
            InputDialogView.set_test_handler ((ivm) => {
                ivm.value = "v0.1-lw";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.create_tag_at", new GLib.Variant.string (c1_hex)));
            wait_window_cond ("v0.1-lw created", () => std_view.branches_vm.tags.get_n_items () == 2 && !session.operations.busy);
            InputDialogView.set_test_handler (null);

            bool saw_del_tag_confirm = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if ("v0.1-lw" in title && destructive == "Delete") {
                    saw_del_tag_confirm = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.delete_tag", new GLib.Variant.string ("v0.1-lw")));
            wait_window_cond ("v0.1-lw deleted",
                () => std_view.branches_vm.tags.get_n_items () == 1 && !session.operations.busy && saw_del_tag_confirm);
            Confirm.set_test_handler (null);

            // 2. Save Stash with untracked file via repo.save_stash -> enables repo.apply_stash
            FileUtils.set_contents (f_path, "v2-stashed-edit\n");
            FileUtils.set_contents (Path.build_filename (tmp, "untr57.txt"), "untracked57\n");
            bool dirty_sync = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                dirty_sync = true;
            });
            wait_window_cond ("dirty status enables save_stash", () => dirty_sync && save_act.get_enabled ());
            InputDialogView.set_test_handler ((ivm) => {
                assert (ivm.show_check1 && ivm.show_check2 && ivm.allow_empty_entry);
                ivm.value = "Step 5.7 stash";
                ivm.check1_active = true;   // Include untracked files
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.save_stash", null));
            wait_window_cond ("stash saved", () => std_view.branches_vm.has_stashes && !session.operations.busy);
            InputDialogView.set_test_handler (null);
            assert (apply_act.get_enabled ());
            assert (!save_act.get_enabled ());
            assert (!FileUtils.test (Path.build_filename (tmp, "untr57.txt"), FileTest.EXISTS));

            // 3. A double-click on a stash in the Branches panel / "Show Changes" loads the real commit
            // and includes -u untracked files (Findings 5 & 6)
            var stash_list = b.get_object ("std_history_branches_list") as Gtk.ListView;
            assert (stash_list != null);
            int stash_pos = branch_list_position (stash_list, "stash@{0}");
            if (stash_pos < 0) {
                drain_window (win);
                stash_pos = branch_list_position (stash_list, "stash@{0}");
            }
            assert (stash_pos >= 0);
            Gtk.Window? opened_log = null;
            View.set_open_window_hook (win, (child) => {
                opened_log = child;
            });
            stash_list.activate ((uint) stash_pos);
            wait_window_cond ("log window opened for stash changes", () => opened_log != null);
            var log_v = View.for_window (opened_log) as MainWindowView;
            assert (log_v != null && log_v.details_vm != null && log_v.files_vm != null);
            wait_window_cond ("stash commit details loaded in log window",
                () => log_v.details_vm.details != null && log_v.files_vm.total_count >= 2);
            assert (log_v.details_vm.author == "Tag Stash Test");
            assert (log_v.details_vm.details.commit.parents.size == 3);
            assert ("parents " in log_v.details_vm.parents_text);
            bool saw_tracked_in_stash = false;
            bool saw_untr_in_stash = false;
            for (uint fi = 0; fi < log_v.files_vm.files.get_n_items (); fi++) {
                var fr = log_v.files_vm.files.get_item (fi) as NoGit.ViewModels.FileRow;
                if (fr != null && fr.path == "app.txt") saw_tracked_in_stash = true;
                if (fr != null && fr.path == "untr57.txt") saw_untr_in_stash = true;
            }
            assert (saw_tracked_in_stash && saw_untr_in_stash);
            View.set_open_window_hook (win, null);
            opened_log.close ();
            opened_log = null;
            log_v = null;
            drain_pending ();

            // 4. Stash untracked collision via pop alerts STASH_UNTRACKED_EXISTS without Conflict Solver, then Apply & Drop (Findings 2 & 4)
            FileUtils.set_contents (Path.build_filename (tmp, "untr57.txt"), "local-existing\n");
            string stash0_target = "0|%s".printf (std_view.branches_vm.stash_at (0).oid.hex);
            bool saw_untr_alert = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if (outcome.error is NoGit.Core.GitError.STASH_UNTRACKED_EXISTS
                    && title == "Untracked Files Not Restored"
                    && "untr57.txt" in summary
                    && !("Conflict Solver" in summary)) {
                    saw_untr_alert = true;
                }
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.pop_stash_index", new GLib.Variant.string (stash0_target)));
            wait_window_cond ("stash untracked exists alerted cleanly",
                () => saw_untr_alert && std_view.branches_vm.has_stashes && !session.operations.busy);
            OperationFeedback.set_test_hook (null);
            string app_after_uerr = "";
            FileUtils.get_contents (f_path, out app_after_uerr);
            assert (app_after_uerr == "v2-stashed-edit\n");
            run_git (tmp, "checkout -- app.txt");
            FileUtils.remove (Path.build_filename (tmp, "untr57.txt"));

            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, can_btn) => {
                assert ("Step 5.7 stash" in body);
                return 1;   // "Apply"
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.apply_stash", null));
            wait_window_cond ("stash applied without drop",
                () => FileUtils.test (Path.build_filename (tmp, "untr57.txt"), FileTest.EXISTS)
                   && std_view.branches_vm.has_stashes && !session.operations.busy);
            Confirm.set_choose_test_handler (null);

            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                return ("Step 5.7 stash" in body && destructive == "Drop");
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.drop_stash_index", new GLib.Variant.string (stash0_target)));
            wait_window_cond ("stash dropped cleanly", () => !std_view.branches_vm.has_stashes && !session.operations.busy);
            Confirm.set_test_handler (null);
            assert (!apply_act.get_enabled ());

            // 5. Pop conflicting stash -> leaves conflict, keeps stash, alert points at Conflict Solver
            FileUtils.remove (Path.build_filename (tmp, "untr57.txt"));
            FileUtils.set_contents (f_path, "stash-conflict-side\n");
            InputDialogView.set_test_handler ((ivm) => {
                ivm.value = "Conflicting stash";
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.save_stash", null));
            wait_window_cond ("second stash saved", () => std_view.branches_vm.has_stashes && !session.operations.busy);
            InputDialogView.set_test_handler (null);

            FileUtils.set_contents (f_path, "head-conflict-side\n");
            run_git (tmp, "commit -q -am 'c3 conflict'");
            bool refreshed_c3 = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                refreshed_c3 = true;
            });
            wait_window_cond ("c3 refreshed", () => refreshed_c3);

            string conflict_target = "0|%s".printf (std_view.branches_vm.stash_at (0).oid.hex);
            bool saw_conflict_alert = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if (outcome.error is NoGit.Core.GitError.STASH_CONFLICT
                    && "Conflict Solver" in summary) {
                    saw_conflict_alert = true;
                }
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.pop_stash_index", new GLib.Variant.string (conflict_target)));
            wait_window_cond ("stash pop conflict alerted with Conflict Solver",
                () => saw_conflict_alert && std_view.branches_vm.has_stashes && !session.operations.busy);
            OperationFeedback.set_test_hook (null);
            assert ("UU app.txt" in git_out (tmp, "status --short"));

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            b = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.7 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            InputDialogView.set_test_handler (null);
            OperationFeedback.set_test_hook (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }


    private static void write_file (string dir, string name, string text) throws GLib.Error {
        FileUtils.set_contents (Path.build_filename (dir, name), text);
    }

    /* Push Up To, Fast-Forward Merge, Rebase HEAD To, Merge, Check Out (branch offer) and
     * Use Message for Commit from the graph commit menu, against a real repository. */
    private static string git_out_quiet (string dir, string cmd) {
        try {
            return git_out (dir, cmd);
        } catch (GLib.Error e) {
            return "";
        }
    }

    private static void test_graph_commit_menu_actions () {
        string? tmp = null;
        string? remote_dir = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-commitmenu-XXXXXX");
            remote_dir = DirUtils.make_tmp ("nogit-win-commitmenu-remote-XXXXXX");
            run_git (remote_dir, "init -q --bare -b main");
            run_git (tmp, "init -q -b main");
            run_git (tmp, "config user.name 'Menu User'");
            run_git (tmp, "config user.email 'menu@example.com'");
            write_file (tmp, "a.txt", "a\n");
            run_git (tmp, "add a.txt");
            run_git (tmp, "commit -q -m 'c1 base'");
            string c1_hex = git_out (tmp, "rev-parse HEAD");
            run_git (tmp, "remote add origin " + Shell.quote (remote_dir));
            run_git (tmp, "push -q -u origin main");
            write_file (tmp, "b.txt", "b\n");
            run_git (tmp, "add b.txt");
            run_git (tmp, "commit -q -m 'c2 second' -m 'Body of c2.'");
            string c2_hex = git_out (tmp, "rev-parse HEAD");
            write_file (tmp, "c.txt", "c\n");
            run_git (tmp, "add c.txt");
            run_git (tmp, "commit -q -m 'c3 third'");
            // ahead: main + a1; onto: c1 + o1; side: c1 + s1
            run_git (tmp, "checkout -q -b ahead");
            write_file (tmp, "d.txt", "d\n");
            run_git (tmp, "add d.txt");
            run_git (tmp, "commit -q -m 'a1 ahead'");
            string a1_hex = git_out (tmp, "rev-parse HEAD");
            run_git (tmp, "checkout -q -b onto " + c1_hex);
            write_file (tmp, "o.txt", "o\n");
            run_git (tmp, "add o.txt");
            run_git (tmp, "commit -q -m 'o1 onto'");
            string o1_hex = git_out (tmp, "rev-parse HEAD");
            run_git (tmp, "checkout -q -b side " + c1_hex);
            write_file (tmp, "s.txt", "s\n");
            run_git (tmp, "add s.txt");
            run_git (tmp, "commit -q -m 's1 side'");
            string s1_hex = git_out (tmp, "rev-parse HEAD");
            run_git (tmp, "checkout -q main");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("commit menu session ready",
                () => session != null && session.status != null && !session.is_refreshing);
            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null);
            wait_window_cond ("commit menu graph loaded",
                () => !std_view.graph_vm.loading && std_view.graph_vm.row_of_oid (s1_hex) >= 0);
            drain_window (win);
            var g = std_view.graph_vm;
            var w = (Gtk.Widget) win;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => true);

            // Push Up To c2: only c1..c2 reach origin/main; c3 stays local.
            var sec = NoGit.ViewModels.CommitMenuModel.build (g, g.row_of_oid (c2_hex));
            assert (NoGit.ViewModels.CommitMenuModel.find (sec, "push_up_to").enabled);
            assert (!NoGit.ViewModels.CommitMenuModel.find (NoGit.ViewModels.CommitMenuModel.build (g, g.row_of_oid (c1_hex)), "push_up_to").enabled);
            assert (w.activate_action_variant ("repo.push_up_to", new GLib.Variant.string (c2_hex)));
            wait_window_cond ("pushed up to c2",
                () => !session.operations.busy && git_out_quiet (remote_dir, "rev-parse main") == c2_hex);

            // Fast-Forward Merge to a1 (branch 'ahead').
            assert (NoGit.ViewModels.CommitMenuModel.find (NoGit.ViewModels.CommitMenuModel.build (g, g.row_of_oid (a1_hex)), "ff_merge").enabled);
            assert (!NoGit.ViewModels.CommitMenuModel.find (NoGit.ViewModels.CommitMenuModel.build (g, g.row_of_oid (s1_hex)), "ff_merge").enabled);
            assert (w.activate_action_variant ("repo.ff_merge_commit", new GLib.Variant.string (a1_hex)));
            wait_window_cond ("fast-forwarded to a1",
                () => !session.operations.busy && session.head.oid != null && session.head.oid.hex == a1_hex);

            // Rebase HEAD To o1: main's commits are replayed on top of o1.
            assert (w.activate_action_variant ("repo.rebase_head_to", new GLib.Variant.string (o1_hex)));
            wait_window_cond ("rebased onto o1",
                () => !session.operations.busy && git_out_quiet (tmp, "merge-base main onto") == o1_hex
                    && session.head.branch == "main");

            // Merge s1 (branch 'side'): a merge commit with two parents.
            wait_window_cond ("graph reloaded after rebase",
                () => !g.loading && g.row_of_oid (s1_hex) >= 0 && g.head_row () >= 0);
            assert (NoGit.ViewModels.CommitMenuModel.find (NoGit.ViewModels.CommitMenuModel.build (g, g.row_of_oid (s1_hex)), "merge").enabled);
            assert (w.activate_action_variant ("repo.merge_commit", new GLib.Variant.string (s1_hex)));
            wait_window_cond ("merged side",
                () => !session.operations.busy && git_out_quiet (tmp, "rev-list --parents -n1 HEAD").split (" ").length == 3);
            assert ("side" in git_out (tmp, "log -1 --format=%s"));

            // Check Out on a commit with a local branch offers the branch.
            string[]? seen_buttons = null;
            Confirm.set_choose_test_handler ((t, body, btns, def, can) => {
                seen_buttons = btns;
                return 2;
            });
            assert (w.activate_action_variant ("repo.checkout_commit", new GLib.Variant.string (s1_hex)));
            wait_window_cond ("switched to side", () => !session.operations.busy && session.head.branch == "side");
            assert (seen_buttons != null && seen_buttons.length == 3 && seen_buttons[2] == "Switch to 'side'");
            Confirm.set_choose_test_handler (null);

            // Use Message for Commit fills the commit box and switches to Local Files.
            var cb = std_view.commit_box_vm;
            assert (cb != null);
            assert (w.activate_action_variant ("repo.use_commit_message", new GLib.Variant.string (c2_hex)));
            wait_window_cond ("message copied into commit box", () => cb.message.has_prefix ("c2 second"));
            assert ("Body of c2." in cb.message);
            var stack = View.builder_of (win).get_object ("main_mode_stack") as Gtk.Stack;
            assert (stack != null && stack.get_visible_child_name () == "page_local_files");

            // Reset… to c1 choosing Mixed: HEAD moves, s.txt stays as an untracked file.
            Confirm.set_choose_test_handler ((t, body, btns, def, can) => {
                assert (btns.length == 4 && btns[2] == "Mixed");
                return 2;
            });
            assert (w.activate_action_variant ("repo.reset_dialog", new GLib.Variant.string (c1_hex)));
            wait_window_cond ("mixed reset to c1",
                () => !session.operations.busy && session.head.oid != null && session.head.oid.hex == c1_hex);
            assert ("?? s.txt" in git_out (tmp, "status --short"));

            // Reset Advanced… back to s1 choosing Keep, with a local change in a.txt that is the
            // same in both commits: the change survives.
            FileUtils.remove (Path.build_filename (tmp, "s.txt"));
            write_file (tmp, "a.txt", "a local\n");
            Confirm.set_choose_test_handler ((t, body, btns, def, can) => {
                assert (btns.length == 3 && btns[1] == "Keep");
                return 1;
            });
            assert (w.activate_action_variant ("repo.reset_advanced", new GLib.Variant.string (s1_hex)));
            wait_window_cond ("keep reset to s1",
                () => !session.operations.busy && session.head.oid != null && session.head.oid.hex == s1_hex);
            assert (git_out (tmp, "status --short") == "M a.txt");
            Confirm.set_choose_test_handler (null);

            // Format Patch… for c1 and c2 writes two numbered patch files.
            string patch_dir = DirUtils.make_tmp ("nogit-win-patches-XXXXXX");
            CommitActions.set_folder_test_handler (() => GLib.File.new_for_path (patch_dir));
            assert (w.activate_action_variant ("repo.format_patch", new GLib.Variant.string (c1_hex + " " + c2_hex)));
            wait_window_cond ("patches written",
                () => !session.operations.busy
                    && FileUtils.test (Path.build_filename (patch_dir, "0002-c2-second.patch"), FileTest.EXISTS));
            assert (FileUtils.test (Path.build_filename (patch_dir, "0001-c1-base.patch"), FileTest.EXISTS));
            CommitActions.set_folder_test_handler (null);
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (patch_dir));

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("graph commit menu window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            CommitActions.set_folder_test_handler (null);
            foreach (string? d in new string?[] { tmp, remote_dir }) {
                if (d != null) {
                    try {
                        Process.spawn_command_line_sync ("rm -rf " + Shell.quote (d));
                    } catch (GLib.Error _e) {}
                }
            }
        }
    }

    private static void refresh_session_now (NoGit.Services.RepositorySession session) {
        bool done = false;
        session.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => {
            session.refresh_now.end (r);
            done = true;
        });
        wait_window_cond ("session refreshed", () => done);
    }

    /* Edit Commit Message / Edit Author (HEAD and older), Squash Commits and Modify or Split
     * Commit from the graph commit menu, against a real repository. */
    private static void test_graph_commit_menu_rewrites () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-rewrite-XXXXXX");
            run_git (tmp, "init -q -b main");
            run_git (tmp, "config user.name 'Rewrite User'");
            run_git (tmp, "config user.email 'rewrite@example.com'");
            string[] names = { "r1", "r2", "r3", "r4", "r5" };
            foreach (string n in names) {
                write_file (tmp, n + ".txt", n + "\n");
                run_git (tmp, "add " + n + ".txt");
                run_git (tmp, "commit -q -m '" + n + " subject' -m '" + n + " body'");
            }
            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("rewrite session ready",
                () => session != null && session.status != null && !session.is_refreshing);
            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var std_view = View.for_window (win) as MainWindowView;
            var g = std_view.graph_vm;
            wait_window_cond ("rewrite graph loaded", () => !g.loading && g.commit_count == 5);
            drain_window (win);
            var w = (Gtk.Widget) win;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => true);
            string? next_message = null;
            string? next_value = null;
            InputDialogView.set_test_handler ((ivm) => {
                if (next_message != null) {
                    ivm.message = next_message;
                }
                if (next_value != null) {
                    ivm.value = next_value;
                }
                return true;
            });

            // 1. Edit the HEAD message: amend, with a staged change left out of the commit.
            write_file (tmp, "r1.txt", "staged edit\n");
            run_git (tmp, "add r1.txt");
            string head_hex = git_out (tmp, "rev-parse HEAD");
            next_message = "r5 reworded\n\nnew body";
            assert (w.activate_action_variant ("repo.edit_commit_message", new GLib.Variant.string (head_hex)));
            wait_window_cond ("HEAD message edited",
                () => !session.operations.busy && git_out_quiet (tmp, "log -1 --format=%s") == "r5 reworded");
            assert (git_out (tmp, "diff --cached --name-only") == "r1.txt");
            assert (git_out (tmp, "show --name-only --format= HEAD") == "r5.txt");
            run_git (tmp, "reset -q --hard");
            refresh_session_now (session);

            // 2. Edit an older message (r2): rebase with reword; later commits are kept.
            string r2_hex = git_out (tmp, "rev-parse HEAD~3");
            next_message = "r2 reworded";
            wait_window_cond ("graph has r2", () => !g.loading && g.row_of_oid (r2_hex) >= 0);
            assert (w.activate_action_variant ("repo.edit_commit_message", new GLib.Variant.string (r2_hex)));
            wait_window_cond ("r2 message edited",
                () => !session.operations.busy && git_out_quiet (tmp, "log -1 --format=%s HEAD~3") == "r2 reworded");
            assert (git_out (tmp, "log -1 --format=%s") == "r5 reworded");
            assert (git_out (tmp, "rev-list --count HEAD") == "5");
            next_message = null;

            // 3. Edit the author of HEAD~1 (r4): exec amend during the rebase.
            string r4_hex = git_out (tmp, "rev-parse HEAD~1");
            next_value = "Other Person <other@example.com>";
            wait_window_cond ("graph has r4", () => !g.loading && g.row_of_oid (r4_hex) >= 0);
            assert (w.activate_action_variant ("repo.edit_commit_author", new GLib.Variant.string (r4_hex)));
            wait_window_cond ("r4 author edited",
                () => !session.operations.busy
                    && git_out_quiet (tmp, "log -1 --format=%an%x20%ae HEAD~1") == "Other Person other@example.com");
            assert (git_out (tmp, "log -1 --format=%s HEAD~1") == "r4 subject");
            assert (git_out (tmp, "log -1 --format=%an HEAD") == "Rewrite User");

            // 4. Edit the author of HEAD: amend.
            next_value = "Head Person <head@example.com>";
            string head2 = git_out (tmp, "rev-parse HEAD");
            wait_window_cond ("graph has new HEAD", () => !g.loading && g.row_of_oid (head2) >= 0);
            assert (w.activate_action_variant ("repo.edit_commit_author", new GLib.Variant.string (head2)));
            wait_window_cond ("HEAD author edited",
                () => !session.operations.busy && git_out_quiet (tmp, "log -1 --format=%an") == "Head Person");
            assert (git_out (tmp, "log -1 --format=%s") == "r5 reworded");
            next_value = null;

            // 5. Squash r2 + r3 (HEAD~3, HEAD~2) into one commit with a new message.
            string sq_old = git_out (tmp, "rev-parse HEAD~3");
            string sq_new = git_out (tmp, "rev-parse HEAD~2");
            next_message = "r2+r3 squashed";
            wait_window_cond ("graph has squash rows", () => !g.loading && g.row_of_oid (sq_old) >= 0);
            assert (w.activate_action_variant ("repo.squash_commits", new GLib.Variant.string (sq_old + " " + sq_new)));
            wait_window_cond ("squashed",
                () => !session.operations.busy && git_out_quiet (tmp, "rev-list --count HEAD") == "4");
            assert (git_out (tmp, "log -1 --format=%s HEAD~2") == "r2+r3 squashed");
            assert ("r3.txt" in git_out (tmp, "show --name-only --format= HEAD~2"));
            next_message = null;

            // 6. Modify or Split HEAD~1: stops with its changes staged and its message in the
            //    commit box; committing in two parts splits it, Continue finishes the rebase.
            write_file (tmp, "extra.txt", "x\n");
            run_git (tmp, "add extra.txt");
            run_git (tmp, "commit -q -m 'two files'");
            write_file (tmp, "r5.txt", "r5 changed\n");
            run_git (tmp, "commit -q -am 'top'");
            refresh_session_now (session);
            string two_hex = git_out (tmp, "rev-parse HEAD~1");
            wait_window_cond ("graph has two-files commit", () => !g.loading && g.row_of_oid (two_hex) >= 0);
            assert (w.activate_action_variant ("repo.modify_commit", new GLib.Variant.string (two_hex)));
            wait_window_cond ("stopped with changes staged",
                () => !session.operations.busy && session.operation.kind == NoGit.Core.RepoState.REBASE_INTERACTIVE
                    && git_out_quiet (tmp, "diff --cached --name-only") == "extra.txt"
                    && std_view.commit_box_vm.message.has_prefix ("two files"));
            run_git (tmp, "commit -q -m 'split part'");
            refresh_session_now (session);
            bool continued = false;
            session.operations.continue_operation.begin ((o, r) => {
                session.operations.continue_operation.end (r);
                continued = true;
            });
            wait_window_cond ("rebase continued",
                () => continued && !session.operations.busy && session.operation.kind == NoGit.Core.RepoState.CLEAN);
            assert (git_out (tmp, "log -1 --format=%s HEAD~1") == "split part");
            assert (git_out (tmp, "log -1 --format=%s") == "top");

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("graph commit menu rewrite test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            InputDialogView.set_test_handler (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_history_context_menu_reset_revert_abort_undo_and_recyclable () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-step58-XXXXXX");
            run_git (tmp, "init -q -b main");
            run_git (tmp, "config user.name 'Step 5.8 User'");
            run_git (tmp, "config user.email 'step58@example.com'");
            string f_path = Path.build_filename (tmp, "app.txt");
            FileUtils.set_contents (f_path, "base\n");
            run_git (tmp, "add app.txt");
            run_git (tmp, "commit -q -m 'c1 base'");
            string c1_hex = git_out (tmp, "rev-parse HEAD");

            // Configure origin/main pointing to c1 so ahead == 0 disables repo.undo_commit
            run_git (tmp, "update-ref refs/remotes/origin/main HEAD");
            run_git (tmp, "config branch.main.remote origin");
            run_git (tmp, "config branch.main.merge refs/heads/main");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("step58 cli session ready",
                () => session != null && session.status != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var b = View.builder_of (win);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null && std_view.window_vm != null);
            wait_window_cond ("step58 initial graph loaded", () => std_view.graph_vm.row_count >= 1);
            drain_window (win);

            var repo_grp = View.repo_actions_of (win);
            var undo_act = repo_grp.lookup_action ("undo_commit");
            var cherry_act = repo_grp.lookup_action ("cherry_pick_commit");
            var abort_act = repo_grp.lookup_action ("abort_operation");
            var revert_act = repo_grp.lookup_action ("revert");
            var reset_act = repo_grp.lookup_action ("reset_commit");
            var view_grp = std_view.view_actions;
            var rec_act = view_grp != null ? view_grp.lookup_action ("show_recyclable") : null;
            var abort_btn = b.get_object ("standard_abort_btn") as Gtk.Button;
            assert (undo_act != null && cherry_act != null && abort_act != null && revert_act != null && reset_act != null && rec_act != null);
            assert (abort_btn != null && !abort_btn.get_visible ());
            assert (cherry_act.get_enabled ());
            assert (!undo_act.get_enabled ());   // ahead == 0 on origin/main

            // Add commit c2 and c3 (divergent edits) so ahead > 0 enables undo_commit
            FileUtils.set_contents (f_path, "side-a\n");
            run_git (tmp, "commit -q -am 'c2 side a'");
            string c2_hex = git_out (tmp, "rev-parse HEAD");
            FileUtils.set_contents (f_path, "side-b\n");
            run_git (tmp, "commit -q -am 'c3 side b'");
            bool synced_c3 = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS,
                (o, r) => { session.refresh_now.end (r); synced_c3 = true; }
            );
            wait_window_cond ("step58 c3 synced and undo enabled",
                () => synced_c3 && undo_act.get_enabled () && std_view.graph_vm.row_count == 3);

            // 1. Inspect GraphCanvas context menu items (selects row first; normal vs HEAD row differ)
            var canvas = b.get_object ("std_history_graph_canvas") as Gtk.DrawingArea;
            assert (canvas != null);
            var g_menu = canvas.get_data<GLib.Menu> ("nogit-graph-menu");
            assert (g_menu != null);
            int c2_row_init = std_view.graph_vm.row_of_oid (c2_hex);
            assert (c2_row_init >= 0);
            assert (GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, c2_row_init));
            assert (std_view.graph_vm.selected_index == c2_row_init);
            var menu_labels = new Gee.ArrayList<string> ();
            var menu_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, menu_actions, menu_labels);
            foreach (string expected in new string[] {
                "Check Out…", "Add Branch…", "Add Tag…", "Merge…", "Cherry-Pick…", "Revert…",
                "Rebase HEAD To…", "Rebase Interactive From…", "Modify or Split Commit…",
                "Reset…", "Reset Advanced…", "Push Up To…", "Edit Commit Message…", "Edit Author…",
                "Squash Commits…", "Reorder Commits", "Use Message for Commit", "Copy Message",
                "Copy ID", "Format Patch…", "Fast-Forward Merge…"
            }) {
                assert (expected in menu_labels);
            }
            assert (menu_labels.index_of ("Check Out…") < menu_labels.index_of ("Add Branch…"));
            assert (menu_actions.get ("Reset…") == "repo.reset_dialog");
            assert (menu_actions.get ("Revert…") == "repo.revert_commit");
            // Multi-commit items stay insensitive for a single commit.
            assert (menu_actions.get ("Squash Commits…") == null);
            assert (menu_actions.get ("Reorder Commits") == null);

            // HEAD row: Reset… and Revert… stay enabled; Merge… and Rebase HEAD To… do not apply
            int head_r = std_view.graph_vm.head_row ();
            assert (head_r >= 0 && GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, head_r));
            var head_labels = new Gee.ArrayList<string> ();
            var head_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, head_actions, head_labels);
            assert (head_actions.get ("Reset…") == "repo.reset_dialog");
            assert (head_actions.get ("Revert…") == "repo.revert_commit");
            assert (head_actions.get ("Merge…") == null);
            assert (head_actions.get ("Rebase HEAD To…") == null);
            assert (head_actions.get ("Fast-Forward Merge…") == null);

            // 2. Undo Last Commit preserves existing typed draft and reports commit box placement in summary
            assert (std_view.commit_box_vm != null);
            std_view.commit_box_vm.message = "Next WIP draft";
            assert (((Gtk.Widget) win).activate_action_variant ("repo.undo_commit", null));
            wait_window_cond ("undo soft-reset completed",
                () => session.head.oid != null && session.head.oid.hex == c2_hex && !session.operations.busy);
            assert (git_out (tmp, "rev-parse HEAD") == c2_hex);
            assert ("M  app.txt" in git_out (tmp, "status --short"));
            assert (std_view.commit_box_vm.message == "c3 side b\n\nNext WIP draft");
            assert ("commit box" in std_view.window_vm.activity_text);
            std_view.commit_box_vm.message = "";

            // Commit c3 back cleanly so c3 can be discarded & checked via hard reset
            run_git (tmp, "commit -q -m 'c3 re-added'");
            string c3_new_hex = git_out (tmp, "rev-parse HEAD");
            FileUtils.set_contents (f_path, "dirty-uncommitted\n");
            bool synced_dirty = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.STATUS,
                (o, r) => { session.refresh_now.end (r); synced_dirty = true; }
            );
            wait_window_cond ("dirty before hard reset",
                () => synced_dirty && std_view.graph_vm.has_working_tree_row && std_view.graph_vm.commit_count == 3);

            // 3. Hard reset via repo.reset_commit names uncommitted change count & leaving commits, logs head_before
            int rec_before = session.operations.log.records.size;
            bool saw_hard_confirm = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Hard Reset"
                    && "1 uncommitted change" in body
                    && "2 commits will leave branch 'main'" in body) {
                    saw_hard_confirm = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant (
                "repo.reset_commit", new GLib.Variant.string ("hard|" + c1_hex)
            ));
            wait_window_cond ("hard reset finished",
                () => session.head.oid != null && session.head.oid.hex == c1_hex
                   && !session.operations.busy && saw_hard_confirm);
            assert (git_out (tmp, "rev-parse HEAD") == c1_hex);
            Confirm.set_test_handler (null);
            assert (session.operations.log.records.size > rec_before);
            var last_rec = session.operations.log.records.get (session.operations.log.records.size - 1);
            assert (last_rec.head_before != null && last_rec.head_before.hex == c3_new_hex);
            assert (last_rec.head_after != null && last_rec.head_after.hex == c1_hex);

            // 4. Show Recyclable Commits (view.show_recyclable) reveals & dims reset commits, recovers via branch
            wait_window_cond ("graph hides reset commits by default",
                () => !std_view.graph_vm.loading && std_view.graph_vm.row_of_oid (c3_new_hex) < 0);
            assert (((Gtk.Widget) win).activate_action_variant ("view.show_recyclable", null));
            wait_window_cond ("show_recyclable reveals orphaned commit",
                () => std_view.graph_vm.show_recyclable
                   && !std_view.graph_vm.loading
                   && std_view.graph_vm.row_of_oid (c3_new_hex) >= 0);
            int rec_row = std_view.graph_vm.row_of_oid (c3_new_hex);
            assert (std_view.graph_vm.is_recyclable_at (rec_row));
            assert (GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, rec_row));
            var rec_labels = new Gee.ArrayList<string> ();
            var rec_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, rec_actions, rec_labels);
            assert (rec_labels.index_of ("Restore as Branch…") < rec_labels.index_of ("Check Out Detached"));

            // 5. Conflicting revert via repo.revert turns REVERTING (disables reset_commit), offers Abort Revert, restores CLEAN
            run_git (tmp, "reset --hard " + c3_new_hex);
            bool synced_reapply = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.STATUS | NoGit.Services.RefreshScope.REFS,
                (o, r) => { session.refresh_now.end (r); synced_reapply = true; }
            );
            wait_window_cond ("reapplied c3_new before conflicting revert",
                () => synced_reapply && std_view.graph_vm.row_of_oid (c2_hex) >= 0);

            int c2_row = std_view.graph_vm.row_of_oid (c2_hex);
            std_view.graph_vm.selected_index = c2_row;
            assert (revert_act.get_enabled ());
            assert (((Gtk.Widget) win).activate_action_variant ("repo.revert", null));
            wait_window_cond ("conflicting revert enters REVERTING and shows Abort Revert",
                () => session.state == NoGit.Core.RepoState.REVERTING
                   && std_view.window_vm.activity_text == "Revert in progress"
                   && abort_btn.get_visible ()
                   && abort_btn.get_label () == "Abort Revert"
                   && !undo_act.get_enabled ()
                   && !reset_act.get_enabled ());

            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                return "Abort Revert" in title;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.abort_operation", null));
            wait_window_cond ("abort_operation restores CLEAN state",
                () => session.state == NoGit.Core.RepoState.CLEAN
                   && !abort_btn.get_visible ()
                   && std_view.window_vm.activity_text != "Revert in progress"
                   && reset_act.get_enabled ()
                   && !session.operations.busy);
            Confirm.set_test_handler (null);

            // 6. Merge commit row disables Revert Commit in context menu and repo.revert action (Finding 4 & 5)
            run_git (tmp, "checkout -q -b side58 " + c1_hex);
            FileUtils.set_contents (Path.build_filename (tmp, "side58.txt"), "side\n");
            run_git (tmp, "add side58.txt");
            run_git (tmp, "commit -q -m 'side branch commit'");
            run_git (tmp, "checkout -q main");
            run_git (tmp, "merge -q --no-ff side58 -m 'Merge side58'");
            string merge_hex = git_out (tmp, "rev-parse HEAD");
            bool synced_merge = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS,
                (o, r) => { session.refresh_now.end (r); synced_merge = true; }
            );
            wait_window_cond ("merge commit loaded in graph",
                () => synced_merge && !std_view.graph_vm.loading && std_view.graph_vm.row_of_oid (merge_hex) >= 0);
            int merge_row = std_view.graph_vm.row_of_oid (merge_hex);
            assert (GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, merge_row));
            var merge_labels = new Gee.ArrayList<string> ();
            var merge_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, merge_actions, merge_labels);
            assert (merge_actions.get ("Revert…") == null);
            assert (!revert_act.get_enabled ());

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            b = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.8 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }


    private static void test_repo_settings_and_init_window () {
        string? tmp = null;
        var nav = Navigator.get_default ();
        var orig_nav_services = nav.services;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-step59-XXXXXX");
            string repo = Path.build_filename (tmp, "main-repo");
            DirUtils.create_with_parents (repo, 0755);
            run_git (repo, "init -q -b main");
            run_git (repo, "config user.name 'Seed'");
            run_git (repo, "config user.email 'seed@example.com'");
            FileUtils.set_contents (Path.build_filename (repo, "a.txt"), "hi\n");
            run_git (repo, "add a.txt");
            run_git (repo, "commit -q -m 'initial'");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("step59 cli session ready",
                () => session != null && session.config != null && !session.is_refreshing);

            // Part A: repo_settings dialog opened from repo.repo_settings action saves Identity + Remotes
            var ctx = new ViewContext (services, session, false);
            var win = nav.build_window_for ("standard_history", null, ctx);
            drain_window (win);

            Gtk.Window? settings_win = null;
            View.set_open_window_hook (win, (child) => { settings_win = child; });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.repo_settings", null));
            drain_pending ();
            assert (settings_win != null);
            var sv = View.for_window (settings_win) as RepoSettingsView;
            assert (sv != null && sv.view_model != null);
            drain_window (settings_win);

            var sb = View.builder_of (settings_win);
            assert (sb != null);
            // Tag-group and credential-helper widgets are live in Stage 8
            var cred_w = sb.get_object ("repo_settings_cred_helper_toggle") as Gtk.Widget;
            var tag_en_w = sb.get_object ("repo_settings_tag_group_enable") as Gtk.Widget;
            var tag_rel_w = sb.get_object ("repo_settings_tag_release_pattern") as Gtk.Widget;
            assert (cred_w != null && cred_w.get_sensitive ());
            assert (tag_en_w != null && tag_en_w.get_sensitive ());
            assert (tag_rel_w != null && tag_rel_w.get_sensitive ());

            // Identity tab: save user.name + user.email -> persists to .git/config and closes dialog
            var name_entry = sb.get_object ("repo_settings_user_name_entry") as Gtk.Entry;
            var email_entry = sb.get_object ("repo_settings_user_email_entry") as Gtk.Entry;
            var ok_btn = sb.get_object ("repo_settings_ok_btn") as Gtk.Button;
            name_entry.set_text ("Step59 Window");
            email_entry.set_text ("win59@example.com");
            ok_btn.clicked ();
            wait_window_cond ("repo_settings identity saved and closed",
                () => session.config.get_string ("user.name") == "Step59 Window"
                   && session.config.get_string ("user.email") == "win59@example.com"
                   && !settings_win.get_visible ());
            assert (git_out (repo, "config --local --get user.name") == "Step59 Window");

            // Re-open repo_settings -> Remotes tab: Add -> Rename & Set URL -> Remove
            settings_win = null;
            assert (((Gtk.Widget) win).activate_action_variant ("repo.repo_settings", null));
            drain_pending ();
            assert (settings_win != null);
            drain_window (settings_win);
            sb = View.builder_of (settings_win);
            var tabs_list = sb.get_object ("repo_settings_tabs_list") as Gtk.ListBox;
            tabs_list.select_row (tabs_list.get_row_at_index (3));
            drain_pending ();

            var r_add_btn = sb.get_object ("repo_settings_remote_add_btn") as Gtk.Button;
            var r_rem_btn = sb.get_object ("repo_settings_remote_remove_btn") as Gtk.Button;
            var r_name_entry = sb.get_object ("repo_settings_remote_name_entry") as Gtk.Entry;
            var r_url_entry = sb.get_object ("repo_settings_remote_url_entry") as Gtk.Entry;
            var r_apply_btn = sb.get_object ("repo_settings_remote_apply_btn") as Gtk.Button;

            r_add_btn.clicked ();
            r_name_entry.set_text ("origin");
            r_url_entry.set_text ("not a valid url");
            assert (!r_apply_btn.get_sensitive ());
            r_url_entry.set_text ("https://example.com/app59.git");
            assert (r_apply_btn.get_sensitive ());
            r_apply_btn.clicked ();
            wait_window_cond ("remote origin added",
                () => session.config.get_string ("remote.origin.url") == "https://example.com/app59.git"
                   && !session.operations.busy);
            assert ("https://example.com/app59.git" in git_out (repo, "remote -v"));

            r_name_entry.set_text ("mirror");
            r_url_entry.set_text ("git@example.com:team/app59.git");
            assert (r_apply_btn.get_sensitive ());
            r_apply_btn.clicked ();
            wait_window_cond ("remote renamed and url updated",
                () => session.config.get_string ("remote.mirror.url") == "git@example.com:team/app59.git"
                   && !session.operations.busy);

            string? remove_confirm_body = null;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                remove_confirm_body = body;
                return true;
            });
            assert (r_rem_btn.get_sensitive ());
            r_rem_btn.clicked ();
            wait_window_cond ("remote mirror removed",
                () => session.config.get_string ("remote.mirror.url") == null && !session.operations.busy);
            Confirm.set_test_handler (null);
            assert (remove_confirm_body != null && "upstream configuration" in remove_confirm_body);

            // Finding 4: unapplied remote edits warn on OK, Cancel keeps open, Apply & Close applies and closes
            var r_ok_btn = sb.get_object ("repo_settings_ok_btn") as Gtk.Button;
            r_name_entry.set_text ("unapplied");
            r_url_entry.set_text ("https://example.com/unapplied.git");
            string? unapplied_title = null;
            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, cancel_btn) => {
                unapplied_title = title;
                return cancel_btn;
            });
            r_ok_btn.clicked ();
            wait_window_cond ("unapplied remote prompt canceled", () => unapplied_title != null);
            Confirm.set_choose_test_handler (null);
            assert (unapplied_title == "Unapplied Remote Edits");
            assert (settings_win.get_visible ());
            assert (session.config.get_string ("remote.unapplied.url") == null);

            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, cancel_btn) => 0);
            r_ok_btn.clicked ();
            wait_window_cond ("unapplied remote applied and dialog closed",
                () => session.config.get_string ("remote.unapplied.url") == "https://example.com/unapplied.git"
                   && !settings_win.get_visible ());
            Confirm.set_choose_test_handler (null);
            drain_pending ();

            win.close ();
            services.shutdown ();
            drain_pending ();

            // Part B: Repository → Init… refuses a nested folder unless confirmed, offers Open for a
            // repository root, and creates & opens a fresh folder in the configured main window style.
            string nested_dir = Path.build_filename (repo, "nested-sub");
            DirUtils.create_with_parents (nested_dir, 0755);
            var init_settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            init_settings.main_window_style = NoGit.Services.MainWindowStyle.WORKING_TREE;
            var init_services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), init_settings, null, 0, false, false);
            nav.services = init_services;

            string? seen_init_title = null;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                seen_init_title = title;
                return false;
            });
            bool nested_done = false;
            NoGit.UI.RepositoryActions.init_path.begin (null, nested_dir, init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
                nested_done = true;
            });
            wait_window_cond ("nested init refused", () => nested_done);
            Confirm.set_test_handler (null);
            assert (seen_init_title == "Folder Already Inside a Repository");
            assert (!FileUtils.test (Path.build_filename (nested_dir, ".git"), FileTest.EXISTS));

            // An existing repository root: Cancel changes nothing.
            seen_init_title = null;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                seen_init_title = title;
                return false;
            });
            bool root_cancel_done = false;
            NoGit.UI.RepositoryActions.init_path.begin (null, repo + "/", init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
                root_cancel_done = true;
            });
            wait_window_cond ("existing root init prompt shown", () => root_cancel_done);
            Confirm.set_test_handler (null);
            assert (seen_init_title == "Folder Is Already a Repository");
            assert (init_services.registry.entries.get_n_items () == 0);

            // Confirming "Open Repository" opens the existing repository in a Working Tree window.
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                assert (title == "Folder Is Already a Repository");
                return true;
            });
            NoGit.UI.RepositoryActions.init_path.begin (null, repo, init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
            });
            wait_window_cond ("existing root opens in a Working Tree window", () => find_main_window_for (repo) != null);
            Confirm.set_test_handler (null);
            assert (init_services.registry.entries.get_n_items () == 1);
            drain_pending ();
            foreach (var w in Gtk.Window.list_toplevels ()) {
                if (w is Gtk.ApplicationWindow && w.get_visible ()) {
                    w.close ();
                }
            }
            drain_pending ();

            // A fresh folder outside any repository: created, registered, and opened in the main window.
            string fresh_dir = Path.build_filename (tmp, "fresh-step59");
            DirUtils.create_with_parents (fresh_dir, 0755);
            bool init_done = false;
            NoGit.UI.RepositoryActions.init_path.begin (null, fresh_dir, init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
                init_done = true;
            });
            wait_window_cond ("init opens the fresh repository in a Working Tree window", () => {
                return init_done && find_main_window_for (fresh_dir) != null;
            });
            assert (FileUtils.test (Path.build_filename (fresh_dir, ".git"), FileTest.EXISTS));
            assert (init_services.registry.entries.get_n_items () == 2);

            var opened_main = find_main_window_for (fresh_dir);
            opened_main.close ();
            init_services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.9 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            nav.services = orig_nav_services;
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }


    private static void test_log_resolve_conflict_confirm () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            // Main LogWindow resolve_conflict confirm decline vs confirm
            string dir = rb.build_empty ();
            rb.commit_file (dir, "lf.txt", "common1\norig-r0\n", "Base");
            rb.commit_file (dir, "other.txt", "base\n", "Base 2");
            rb.git (dir, { "checkout", "-b", "topic" });
            rb.write_text (dir, "lf.txt", "common1\ninc-r0\n");
            rb.write_text (dir, "other.txt", "topic\n");
            rb.git (dir, { "add", "lf.txt", "other.txt" });
            rb.git (dir, { "commit", "-m", "Topic" });
            rb.git (dir, { "checkout", "main" });
            rb.write_text (dir, "lf.txt", "common1\ncur-r0\n");
            rb.write_text (dir, "other.txt", "main\n");
            rb.git (dir, { "add", "lf.txt", "other.txt" });
            rb.git (dir, { "commit", "-m", "Main" });
            rb.git (dir, { "merge", "topic" }, null, null, true);

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { GLib.warning (e.message); }
            });
            wait_window_cond ("log resolve confirm session ready",
                () => session != null && session.state == NoGit.Core.RepoState.MERGING);

            var log_win = Navigator.get_default ().build_window_for (
                "log_window", null, new ViewContext (services, session, false)
            );
            var log_tracker = new WeakWindowTracker (log_win, View.builder_of (log_win));
            log_win.present ();
            drain_pending ();

            bool saw_resolve_confirm = false;
            Confirm.set_test_handler ((t, b, d, opt, ref chk) => {
                saw_resolve_confirm = true;
                return false;
            });
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.resolve_conflict",
                new GLib.Variant ("(ss)", "lf.txt", "use_current")));
            wait_window_cond ("resolve declined keeps conflicts", () => saw_resolve_confirm);
            assert (session.operation.conflicted_paths.size == 2);
            Confirm.set_test_handler ((t, b, d, opt, ref chk) => true);
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.resolve_conflict",
                new GLib.Variant ("(ss)", "lf.txt", "use_current")));
            wait_window_cond ("resolve confirmed clears lf.txt",
                () => session.operation.conflicted_paths.size == 1);
            Confirm.set_test_handler (null);
            rb.git (dir, { "merge", "--abort" });
            bool ref_done2 = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r); ref_done2 = true;
            });
            wait_window_cond ("clean refresh settled", () => ref_done2);
            log_win.close ();
            log_win = null;
            drain_pending ();
            log_tracker.assert_all_finalized ();

            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in log resolve conflict confirm test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_git_flow_dialog_and_menu_workflow () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string tmp = rb.build_empty ();
            rb.commit_file (tmp, "main.txt", "m\n", "Initial");

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            WeakWindowTracker log_tracker;
            WeakWindowTracker gf_tracker;
            run_git_flow_dialog_and_menu_workflow (rb, tmp, services, out log_tracker, out gf_tracker);
            services.shutdown ();
            drain_pending ();
            gf_tracker.assert_all_finalized ();
            log_tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in Git-Flow window test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        // Set by tests/meson.build to the built nogit executable.
        _cli_bin_path = Environment.get_variable ("NOGIT_CLI");


        Test.add_func ("/dialogs/commit_dialog_interactions", test_commit_dialog_interactions);
        Test.add_func ("/dialogs/add_branch_dialog_interactions", test_add_branch_dialog_interactions);
        Test.add_func ("/dialogs/new_worktree_dialog", test_new_worktree_dialog);
        Test.add_func ("/windows/new_worktree_entry_points_and_after", test_new_worktree_entry_points_and_after);
        Test.add_func ("/dialogs/dialog_weak_ref_finalization", test_dialog_weak_ref_finalization);
        Test.add_func ("/dialogs/main_window_triggers", test_main_window_triggers);
        Test.add_func ("/dialogs/credential_dialog_layouts", test_credential_dialog_layouts);
        Test.add_func ("/windows/push_dialog_and_commit_push", test_push_dialog_and_commit_push_window);
        Test.add_func ("/windows/pull_dialog_toolbar_and_sync", test_pull_dialog_toolbar_and_sync_window);
        Test.add_func ("/windows/clone_wizard_providers_and_open_repo", test_clone_wizard_providers_and_open_repo);
        Test.add_func ("/windows/remote_error_ux_actions", test_remote_error_ux_actions);
        Test.add_func ("/windows/text_tags_and_branch_swatches", test_text_tags_and_branch_swatches);
        Test.add_func ("/windows/branches_dialog_and_menu_actions",
            test_branches_dialog_and_menu_actions);
        Test.add_func ("/windows/branches_stash_and_switch_errors",
            test_branches_stash_and_switch_errors);
        Test.add_func ("/windows/tags_and_stashes_dialogs_menus_and_show_changes",
            test_tags_and_stashes_dialogs_menus_and_show_changes);
        Test.add_func ("/windows/history_context_menu_reset_revert_abort_undo_and_recyclable",
            test_history_context_menu_reset_revert_abort_undo_and_recyclable);
        Test.add_func ("/windows/graph_commit_menu_actions", test_graph_commit_menu_actions);
        Test.add_func ("/windows/graph_commit_menu_rewrites", test_graph_commit_menu_rewrites);
        Test.add_func ("/windows/repo_settings_and_init", test_repo_settings_and_init_window);
        Test.add_func ("/windows/log_resolve_conflict_confirm",
            test_log_resolve_conflict_confirm);
        Test.add_func ("/windows/git_flow_dialog_and_menu_workflow",
            test_git_flow_dialog_and_menu_workflow);

        return Test.run ();
    }
}
