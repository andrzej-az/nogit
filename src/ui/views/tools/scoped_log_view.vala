using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Log scoped to a single file (`git log -- path`, optionally `--follow`): graph,
     * branches, commit details, files and diff bound to view models; the file stays selected
     * across commits.
     */
    public class ScopedLogView : View {
        public GraphPanelViewModel? graph_vm { get; private set; }
        public BranchesPanelViewModel? branches_vm { get; private set; }
        public CommitDetailsViewModel? details_vm { get; private set; }
        public FilesPanelViewModel? files_vm { get; private set; }
        public ChangesPanelViewModel? changes_vm { get; private set; }

        protected override void configure () {
            var session = context.session;
            var settings = context.services.settings;
            var target = context.target;
            string? rlog = (target != null && target.reflog_ref != null && target.reflog_ref != "")
                ? target.reflog_ref
                : null;
            string? scope = (rlog == null && target != null) ? target.path : null;
            graph_vm = new GraphPanelViewModel (session, settings, scope, rlog);
            branches_vm = new BranchesPanelViewModel (session);
            details_vm = new CommitDetailsViewModel (session);
            files_vm = new FilesPanelViewModel ();
            files_vm.preferred_path = scope;
            changes_vm = new ChangesPanelViewModel (session, settings);
            settings.bind_property (
                "diff-compact", changes_vm, "compact",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
            );
            var act_ctx = new ActionContext () {
                window = window,
                session = session,
                settings = settings,
                graph = graph_vm,
                branches = branches_vm
            };
            BranchActions.install (act_ctx, repo_actions);
            TagAndStashActions.install (act_ctx, repo_actions);
            HistoryActions.install (act_ctx, repo_actions, view_actions);
            CommitActions.install (act_ctx, repo_actions);
            install_tools (window, repo_actions, graph_vm, scope);
            if (session.operations != null) {
                OperationFeedback.attach (window, session.operations);
            }
            bind (builder, window, scope, rlog, graph_vm, branches_vm, details_vm, files_vm, changes_vm);
            CommitPanels.attach_files_menu (builder.get_object ("scoped_log_files_list") as Gtk.ListView,
                                            files_vm, window, session, context.services, settings);
        }

        protected override void cleanup () {
            ViewModel?[] vms = { graph_vm, branches_vm, details_vm, files_vm, changes_vm };
            foreach (var vm in vms) {
                if (vm != null) {
                    vm.dispose_vm ();
                }
            }
            graph_vm = null;
            branches_vm = null;
            details_vm = null;
            files_vm = null;
            changes_vm = null;
        }

        private static void bind (Gtk.Builder builder, Gtk.Window window, string? scope, string? reflog_ref,
                                  GraphPanelViewModel graph, BranchesPanelViewModel branches,
                                  CommitDetailsViewModel details, FilesPanelViewModel files,
                                  ChangesPanelViewModel changes) {
            PanelRows.bind_local_branches (builder.get_object ("scoped_log_branches_list") as Gtk.ListView, branches, true);
            MainWindowView.link_branch_visibility (branches, graph);
            var canvas = builder.get_object ("scoped_log_graph_canvas") as Gtk.DrawingArea;
            if (canvas != null) {
                GraphCanvas.attach (canvas, graph);
            }
            GraphCanvas.bind_toolbar (builder.get_object ("scoped_log_filter_entry") as Gtk.SearchEntry, null, graph);
            CommitPanels.bind (graph, details, files, changes,
                               builder.get_object ("scoped_log_commit_header") as Gtk.Box,
                               builder.get_object ("scoped_log_files_list") as Gtk.ListView, null, true, null,
                               builder.get_object ("scoped_log_files_hidden_label") as Gtk.Label);
            var left = builder.get_object ("scoped_log_diff_left") as Gtk.TextView;
            var right = builder.get_object ("scoped_log_diff_right") as Gtk.TextView;
            if (left != null && right != null) {
                DiffPanes.attach (left, right, builder.get_object ("scoped_log_diff_ribbon") as Gtk.DrawingArea, changes);
            }
            DiffPanes.bind_toolbar (changes,
                                    builder.get_object ("scoped_log_changes_title_label") as Gtk.Label,
                                    builder.get_object ("scoped_log_diff_unified") as Gtk.ToggleButton,
                                    builder.get_object ("scoped_log_diff_side") as Gtk.ToggleButton,
                                    null, null, null);
            var follow = builder.get_object ("scoped_log_follow_renames_btn") as Gtk.ToggleButton;
            if (follow != null) {
                graph.bind_property ("follow", follow, "active",
                                     GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }

            if (reflog_ref != null && reflog_ref != "") {
                string short_ref = reflog_ref.has_prefix ("refs/heads/")
                    ? reflog_ref.substring ("refs/heads/".length)
                    : reflog_ref;
                /* TRANSLATORS: %s is a branch or ref name. */
                window.set_title (_("Reflog — %s").printf (short_ref));
                CompareEditorView.set_text (builder, "scoped_log_title_label", window.get_title ());
                /* TRANSLATORS: %s is a full ref path. */
                CompareEditorView.set_text (builder, "scoped_log_scope_label", _("Reflog: %s").printf (reflog_ref));
                CompareEditorView.set_text (builder, "scoped_log_graph_file_label", short_ref);
                /* TRANSLATORS: %s is a full ref path. */
                CompareEditorView.set_text (builder, "scoped_log_status_path_label", _("Reflog: %s").printf (reflog_ref));
                if (follow != null) follow.set_visible (false);
                var bl = builder.get_object ("scoped_log_blame_btn") as Gtk.Widget;
                if (bl != null) bl.set_visible (false);
                var inv = builder.get_object ("scoped_log_investigate_btn") as Gtk.Widget;
                if (inv != null) inv.set_visible (false);
            } else {
                string name = scope != null ? GLib.Path.get_basename (scope) : "";
                /* TRANSLATORS: %s is a file or folder basename. */
                window.set_title (scope != null ? _("Log — %s").printf (name) : _("Log"));
                CompareEditorView.set_text (builder, "scoped_log_title_label", window.get_title ());
                /* TRANSLATORS: %s is the scoped file or directory path. */
                CompareEditorView.set_text (builder, "scoped_log_scope_label", scope != null ? _("Scope: %s").printf (scope) : _("No file selected"));
                CompareEditorView.set_text (builder, "scoped_log_graph_file_label", name);
                /* TRANSLATORS: %s is the scoped file or directory path. */
                CompareEditorView.set_text (builder, "scoped_log_status_path_label", scope != null ? _("Scoped File Log: %s").printf (scope) : "");
            }
            CompareEditorView.hide (builder, "scoped_log_graph_mapped_label");
            CompareEditorView.hide (builder, "scoped_log_changes_selected_label");
            foreach (unowned string id in new string[] { "scoped_log_count_label", "scoped_log_status_right_label" }) {
                var label = builder.get_object (id) as Gtk.Label;
                if (label != null) {
                    graph.bind_property ("commit-count", label, "label", GLib.BindingFlags.SYNC_CREATE, commits_text);
                }
            }
            var files_count = builder.get_object ("scoped_log_files_count_label") as Gtk.Label;
            if (files_count != null) {
                files.bind_property ("total-count", files_count, "label", GLib.BindingFlags.SYNC_CREATE, entries_text);
            }

            // Blame the file at the selected commit; "Repository Log" opens the full Log window.
            var win_ref = new WeakWindowRef (window);
            var g_ref = new WeakObjectRef (graph);
            var blame = builder.get_object ("scoped_log_blame_btn") as Gtk.Button;
            if (blame != null && scope != null) {
                string path = scope;
                blame.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var g = g_ref.get_obj () as GraphPanelViewModel;
                    if (w != null && g != null) {
                        var c = g.selected_commit;
                        NoGit.Core.Oid? at = null;
                        if (c != null) {
                            at = c.oid;
                        }
                        ToolActions.open (w, "blame", new FileTarget (path, null, at));
                    }
                });
            }
            var inv = builder.get_object ("scoped_log_investigate_btn") as Gtk.Button;
            if (inv != null && scope != null) {
                string path = scope;
                inv.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var g = g_ref.get_obj () as GraphPanelViewModel;
                    if (w != null && g != null) {
                        var c = g.selected_commit;
                        NoGit.Core.Oid? at = null;
                        if (c != null) {
                            at = c.oid;
                        }
                        ToolActions.open (w, "investigate", new FileTarget (path, null, at));
                    }
                });
            }
            var full = builder.get_object ("scoped_log_open_full_btn") as Gtk.Button;
            if (full != null) {
                full.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "log_window", false);
                    }
                });
            }
        }

        private static void install_tools (Gtk.Window window, GLib.SimpleActionGroup repo_actions,
                                           GraphPanelViewModel graph_vm, string? scope) {
            var g_act_ref = new WeakObjectRef (graph_vm);
            ToolActions.install (window, repo_actions, () => {
                var g = g_act_ref.get_obj () as GraphPanelViewModel;
                if (scope == null || g == null) {
                    return null;
                }
                var c = g.selected_commit;
                NoGit.Core.Oid? at = null;
                if (c != null) {
                    at = c.oid;
                }
                return new FileTarget (scope, null, at);
            });
        }

        private static bool commits_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            int n = src.get_int ();
            dst.set_string (ngettext ("%d commit", "%d commits", (ulong) n).printf (n));
            return true;
        }

        private static bool entries_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            uint n = src.get_uint ();
            dst.set_string (ngettext ("%u entry", "%u entries", (ulong) n).printf (n));
            return true;
        }
    }
}
