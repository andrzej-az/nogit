using NoGit.Fixtures;

namespace NoGit.UI {

    /** Workflow dialogs sharing dialogs_workflow.ui: clone, repository settings, stage view, interactive rebase, merge/rebase/cherry-pick and credential helper. */
    public class WorkflowDialogView : View {

        protected override void configure () {
            configure_dialog_workflow (builder, screen_id, window);
        }

        internal static void configure_dialog_workflow (
            Gtk.Builder builder,
            string screen_id,
            Gtk.Window window
        ) {
            if (screen_id == "clone_wizard") {
                var repos = SampleData.repositories ();
                var clone_list = builder.get_object ("clone_repos_list") as Gtk.ListBox;
                if (clone_list != null) {
                    Widgets.clear_listbox (clone_list);
                    for (int idx = 0; idx < int.min (4, repos.size); idx++) {
                        var repo = repos.get (idx);
                        var row = new Gtk.ListBoxRow ();
                        if (idx % 2 == 1) {
                            row.add_css_class ("sg-row-alt");
                        }
                        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                        var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
                        img.set_pixel_size (15);
                        box.append (img);
                        box.append (Widgets.make_label (
                            "nogit-examples/%s".printf (repo.name),
                            null,
                            0.0f,
                            true,
                            Pango.EllipsizeMode.END
                        ));
                        box.append (Widgets.make_pill (repo.group, "sg-pill-remote"));
                        box.append (Widgets.make_pill (repo.branch, "sg-pill-local"));
                        row.set_child (box);
                        clone_list.append (row);
                    }
                    Widgets.select_row (clone_list, 0);
                }
                ViewHelpers.wire_close_button (builder, "clone_cancel_btn", window);
            } else if (screen_id == "repo_settings") {
                Widgets.select_row (builder.get_object ("repo_settings_tabs_list") as Gtk.ListBox, 2);
                ViewHelpers.wire_close_button (builder, "repo_settings_cancel_btn", window);
                ViewHelpers.wire_close_button (builder, "repo_settings_ok_btn", window);
            } else if (screen_id == "interactive_rebase") {
                var graph_commits = SampleData.graph_commits ();
                var rebase_list = builder.get_object ("rebase_commits_list") as Gtk.ListBox;
                if (rebase_list != null) {
                    Widgets.clear_listbox (rebase_list);
                    string[] actions = { "Pick", "Squash", "Reword", "Edit", "Drop" };
                    string[] action_css = {
                        "sg-badge-pass",
                        "sg-badge-ahead",
                        "sg-pill-local",
                        "sg-pill-tag",
                        "sg-badge-conflict"
                    };
                    int[] indices = { 0, 3, 6, 2, 7 };
                    for (int idx = 0; idx < actions.length; idx++) {
                        var commit = graph_commits.get (indices[idx]);
                        var row = new Gtk.ListBoxRow ();
                        if (idx % 2 == 1) {
                            row.add_css_class ("sg-row-alt");
                        }
                        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                        box.append (Widgets.make_pill (actions[idx], action_css[idx], 80));
                        box.append (Widgets.make_label (commit.sha, "sg-secondary", 0.0f, false, null, false, 74));
                        box.append (Widgets.make_label (commit.subject, null, 0.0f, true, Pango.EllipsizeMode.END));
                        box.append (Widgets.make_label (commit.author, "sg-muted", 0.0f, false, Pango.EllipsizeMode.END, false, 130));
                        row.set_child (box);
                        rebase_list.append (row);
                    }
                    Widgets.select_row (rebase_list, 0);
                }

                var msg_tv = builder.get_object ("rebase_message_view") as Gtk.TextView;
                if (msg_tv != null) {
                    msg_tv.get_buffer ().set_text (
                        "Bind Ctrl+Shift+P to propulsion preset & shortcut tooltips\n\n" +
                        "Adds keyboard command shortcuts for stage ignition presets and overlay tooltips on the throttle slider.\n\n" +
                        "Co-authored-by: Clara Lindqvist <clara@orbital.example>",
                        -1
                    );
                }
                ViewHelpers.wire_close_button (builder, "rebase_cancel_btn", window);
            } else if (screen_id == "merge_rebase_cherrypick") {
                ViewHelpers.wire_close_button (builder, "mrc_cancel_btn", window);
                var cs_btn = builder.get_object ("mrc_conflict_solver_btn") as Gtk.Button;
                if (cs_btn != null) {
                    var win_ref = new WeakWindowRef (window);
                    cs_btn.clicked.connect (() => {
                        var w = win_ref.get_window ();
                        if (w != null) {
                            View.open_from (w, "conflict_solver", false, false);
                        }
                    });
                }
            } else if (screen_id == "credential_helper") {
                ViewHelpers.wire_close_button (builder, "cred_cancel_btn", window);
            }
        }
    }
}
