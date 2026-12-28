using NoGit.Core;

namespace NoGit.ViewModels {

    /**
     * One item of the graph's commit context menu. `action` is a `repo.*` action name with an
     * optional string `target`; a disabled entry is shown greyed out.
     */
    public class CommitMenuEntry : GLib.Object {
        public string id { get; construct; }
        public string label { get; construct; }
        public string? action { get; construct; }
        public string? target { get; construct; }
        public bool enabled { get; construct; }

        public CommitMenuEntry (string id, string label, string? action, string? target, bool enabled) {
            Object (id: id, label: label, action: action, target: target, enabled: enabled);
        }
    }

    /**
     * What the commit menu needs to know about one commit relative to HEAD, from whichever view
     * shows it (the graph or the journal). Drives which single-commit items are enabled.
     */
    public class CommitMenuFacts : GLib.Object {
        public bool is_head { get; set; default = false; }
        /** Whether the commit is in HEAD's history. */
        public Ancestry in_head { get; set; default = Ancestry.UNKNOWN; }
        /** Whether HEAD is in the commit's history (a fast-forward to it is possible). */
        public Ancestry head_is_ancestor { get; set; default = Ancestry.UNKNOWN; }
        /** HEAD is on a local branch (not detached). */
        public bool on_branch { get; set; default = false; }
        /** The commit is in HEAD's history but not yet on HEAD's upstream. */
        public bool can_push_up_to { get; set; default = false; }
        /** Unreachable commit (shown from the recycle bin): offers Restore as Branch first. */
        public bool recyclable { get; set; default = false; }
        /** The view can run the history-rewriting actions (they need the window's graph). */
        public bool rewrite_supported { get; set; default = true; }
    }

    /**
     * Builds the right-click menu of a commit row in the graph: which items show, in which
     * sections, with which action target, and which are enabled for the current selection.
     * GTK-free; the canvas turns the sections into a menu model.
     */
    public class CommitMenuModel : GLib.Object {

        /**
         * Sections for a right-click on `row`. Selects the row first unless it is part of a
         * multi-selection. Returns an empty list for rows the menu does not cover. When the
         * click hit a tag pill, `tag_name` names it and Push Tag and Rename/Delete Tag sections come first.
         */
        public static Gee.List<Gee.List<CommitMenuEntry>> build (GraphPanelViewModel v, int row, string? tag_name = null) {
            var sections = build_commit (v, row);
            if (tag_name != null && tag_name != "" && sections.size > 0 && !v.is_working_tree_at (row)) {
                sections.insert (0, list_of ({
                    entry ("push_tag", _("Push Tag '%s'").printf (tag_name), "repo.push_tag", tag_name, true)
                }));
                sections.insert (1, list_of ({
                    entry ("rename_tag", _("Rename Tag '%s'…").printf (tag_name), "repo.rename_tag", tag_name, true),
                    entry ("delete_tag", _("Delete Tag '%s'…").printf (tag_name), "repo.delete_tag", tag_name, true),
                    entry ("delete_remote_tag", _("Delete Tag '%s' on Remote…").printf (tag_name), "repo.delete_remote_tag", tag_name, true)
                }));
            }
            return sections;
        }

        private static Gee.List<Gee.List<CommitMenuEntry>> build_commit (GraphPanelViewModel v, int row) {
            var sections = new Gee.ArrayList<Gee.List<CommitMenuEntry>> ();
            if (row < 0 || row >= v.row_count) {
                return sections;
            }
            bool multi = !v.is_working_tree_at (row) && v.selected_row_count () > 1 && v.is_row_selected (row);
            if (!multi) {
                v.select_single (row);
            }
            if (v.is_working_tree_at (row)) {
                sections.add (list_of ({
                    entry ("commit", _("Commit…"), "repo.commit", null, true),
                    entry ("save_stash", _("Save Stash…"), "repo.save_stash", null, true)
                }));
                sections.add (list_of ({
                    entry ("open_wt", _("Working Tree Window"), "app.open_wt", null, true)
                }));
                return sections;
            }
            if (multi) {
                build_multi (v, sections);
                return sections;
            }
            var cm = v.selected_commit;
            if (cm == null) {
                return sections;
            }
            if (v.reflog_ref != null && v.reflog_ref != "") {
                build_reflog (cm, sections);
            } else {
                build_single (v, row, cm, sections);
            }
            return sections;
        }

        private static void build_single (
            GraphPanelViewModel v, int row, Commit cm, Gee.List<Gee.List<CommitMenuEntry>> sections
        ) {
            var head_branch = v.head_branch_ref ();
            var f = new CommitMenuFacts () {
                is_head = (row == v.head_row ()),
                in_head = v.is_ancestor_of_head (row),
                on_branch = head_branch != null,
                recyclable = v.is_recyclable_at (row)
            };
            if (f.on_branch && head_branch.upstream != null && !head_branch.upstream.gone && f.in_head != Ancestry.NO) {
                f.can_push_up_to = v.reachable_from_ref (row, head_branch.upstream.upstream_ref) != Ancestry.YES;
            }
            // Only asked when it can matter, as it walks the loaded history.
            f.head_is_ancestor = (f.on_branch && !f.is_head) ? v.head_is_ancestor_of (row) : Ancestry.NO;
            add_single_sections (cm, f, sections);
        }

        /**
         * Sections for a right-click on journal row `row`. The journal knows each commit's side
         * (outgoing, incoming or shared) and holds no selection, so it always gets the
         * single-commit menu. `rewrite_supported` is false in windows without a graph.
         */
        public static Gee.List<Gee.List<CommitMenuEntry>> build_for_journal (
            JournalPanelViewModel jv, int row, bool rewrite_supported
        ) {
            var sections = new Gee.ArrayList<Gee.List<CommitMenuEntry>> ();
            if (row < 0 || row >= (int) jv.rows.get_n_items ()) {
                return sections;
            }
            var jr = (JournalRow) jv.rows.get_item ((uint) row);
            add_single_sections (jr.commit, journal_facts (jv, jr, rewrite_supported), sections);
            return sections;
        }

        /** The menu facts of a journal row, from its side relative to HEAD and its upstream. */
        public static CommitMenuFacts journal_facts (JournalPanelViewModel jv, JournalRow jr, bool rewrite_supported) {
            var head_branch = jv.head_branch_ref ();
            bool incoming = jr.state == "incoming";
            var f = new CommitMenuFacts () {
                is_head = jr.is_head,
                // Outgoing and shared commits are in HEAD's history; incoming ones are not.
                in_head = incoming ? Ancestry.NO : Ancestry.YES,
                on_branch = head_branch != null,
                rewrite_supported = rewrite_supported
            };
            if (jr.is_head) {
                f.head_is_ancestor = Ancestry.YES;
            } else if (!incoming) {
                // HEAD descends from every other commit in its own history.
                f.head_is_ancestor = Ancestry.NO;
            } else {
                // With outgoing commits nothing on the upstream side descends from HEAD; without
                // them HEAD is behind the upstream tip, but maybe not behind every incoming commit.
                f.head_is_ancestor = (jv.ahead > 0) ? Ancestry.NO : Ancestry.UNKNOWN;
            }
            f.can_push_up_to = f.on_branch && head_branch.upstream != null && !head_branch.upstream.gone
                && jr.state == "ahead";
            return f;
        }

        private static void add_single_sections (
            Commit cm, CommitMenuFacts f, Gee.List<Gee.List<CommitMenuEntry>> sections
        ) {
            string hex = cm.oid.hex;
            bool is_head = f.is_head;
            int n_parents = cm.parents.size;
            bool is_merge = n_parents > 1;
            bool on_branch = f.on_branch;
            Ancestry in_head = f.in_head;
            bool maybe_in_head = in_head != Ancestry.NO;
            bool can_rewrite = f.rewrite_supported && maybe_in_head && (is_head || n_parents == 1);
            bool can_modify = f.rewrite_supported && n_parents == 1 && maybe_in_head;
            string? parent_hex = null;
            if (n_parents == 1) {
                Oid p0 = cm.parents.get (0);
                parent_hex = p0.hex;
            }

            var s1 = new Gee.ArrayList<CommitMenuEntry> ();
            if (f.recyclable) {
                s1.add (entry ("add_branch", _("Restore as Branch…"), "repo.create_branch_at",
                    "%s|%s".printf (hex, cm.oid.short_hex ()), true));
                s1.add (entry ("new_worktree", _("New Worktree from Here…"), "repo.new_worktree_at", hex, true));
                s1.add (entry ("checkout", _("Check Out Detached"), "repo.checkout_commit", hex, true));
                s1.add (entry ("add_tag", _("Add Tag…"), "repo.create_tag_at", hex, true));
            } else {
                s1.add (entry ("checkout", _("Check Out…"), "repo.checkout_commit", hex, true));
                s1.add (entry ("add_branch", _("Add Branch…"), "repo.create_branch_at",
                    "%s|%s".printf (hex, cm.oid.short_hex ()), true));
                s1.add (entry ("new_worktree", _("New Worktree from Here…"), "repo.new_worktree_at", hex, true));
                s1.add (entry ("add_tag", _("Add Tag…"), "repo.create_tag_at", hex, true));
            }
            sections.add (s1);

            sections.add (list_of ({
                entry ("merge", _("Merge…"), "repo.merge_commit", hex, !is_head && in_head != Ancestry.YES),
                entry ("cherry_pick", _("Cherry-Pick…"), "repo.cherry_pick_commit", hex, in_head != Ancestry.YES),
                entry ("revert", _("Revert…"), "repo.revert_commit", hex, !is_merge && maybe_in_head),
                entry ("rebase_head_to", _("Rebase HEAD To…"), "repo.rebase_head_to", hex,
                    on_branch && !is_head && in_head != Ancestry.YES),
                entry ("rebase_interactive", _("Rebase Interactive From…"), "repo.interactive_rebase_commit",
                    parent_hex, n_parents == 1 && maybe_in_head),
                entry ("modify_commit", _("Modify or Split Commit…"), "repo.modify_commit", hex, can_modify)
            }));

            bool can_push_up_to = f.can_push_up_to;
            sections.add (list_of ({
                entry ("reset", _("Reset…"), "repo.reset_dialog", hex, true),
                entry ("reset_advanced", _("Reset Advanced…"), "repo.reset_advanced", hex, true),
                entry ("push_up_to", _("Push Up To…"), "repo.push_up_to", hex, can_push_up_to)
            }));

            sections.add (list_of ({
                entry ("edit_message", _("Edit Commit Message…"), "repo.edit_commit_message", hex, can_rewrite),
                entry ("edit_author", _("Edit Author…"), "repo.edit_commit_author", hex, can_rewrite),
                entry ("squash", _("Squash Commits…"), "repo.squash_commits", null, false),
                entry ("reorder", _("Reorder Commits"), "repo.reorder_commits", null, false)
            }));

            sections.add (list_of ({
                entry ("use_message", _("Use Message for Commit"), "repo.use_commit_message", hex, true),
                entry ("copy_message", _("Copy Message"), "repo.copy_commit_message", hex, true),
                entry ("copy_id", _("Copy ID"), "repo.copy_ref_name", hex, true)
            }));

            sections.add (list_of ({
                entry ("format_patch", _("Format Patch…"), "repo.format_patch", hex, true),
                entry ("ff_merge", _("Fast-Forward Merge…"), "repo.ff_merge_commit", hex,
                    on_branch && !is_head && f.head_is_ancestor != Ancestry.NO)
            }));
        }

        private static void build_multi (GraphPanelViewModel v, Gee.List<Gee.List<CommitMenuEntry>> sections) {
            var commits = v.selected_commits_oldest_first ();
            int count = commits.size;
            string ids = join_ids (commits, " ");
            bool any_in_head = false;
            bool all_maybe_in_head = true;
            foreach (var c in commits) {
                int r = v.row_of_oid (c.oid.hex);
                Ancestry a = v.is_ancestor_of_head (r);
                any_in_head = any_in_head || a == Ancestry.YES;
                all_maybe_in_head = all_maybe_in_head && a != Ancestry.NO;
            }
            bool chain = v.selection_is_linear_chain ();
            bool chain_in_head = chain && all_maybe_in_head && commits.get (0).parents.size == 1;

            sections.add (list_of ({
                entry ("checkout", _("Check Out…"), "repo.checkout_commit", null, false),
                entry ("add_branch", _("Add Branch…"), "repo.create_branch_at", null, false),
                entry ("new_worktree", _("New Worktree from Here…"), "repo.new_worktree_at", null, false),
                entry ("add_tag", _("Add Tag…"), "repo.create_tag_at", null, false)
            }));
            sections.add (list_of ({
                entry ("merge", _("Merge…"), "repo.merge_commit", null, false),
                entry ("cherry_pick",
                    ngettext ("Cherry-Pick %d Commit…", "Cherry-Pick %d Commits…", (ulong) count).printf (count),
                    "repo.cherry_pick_selection", null, v.can_cherry_pick_selection && !any_in_head),
                entry ("revert",
                    ngettext ("Revert %d Commit…", "Revert %d Commits…", (ulong) count).printf (count),
                    "repo.revert", null, v.can_revert_selection && all_maybe_in_head),
                entry ("rebase_head_to", _("Rebase HEAD To…"), "repo.rebase_head_to", null, false),
                entry ("rebase_interactive", _("Rebase Interactive From…"), "repo.interactive_rebase_commit", null, false),
                entry ("modify_commit", _("Modify or Split Commit…"), "repo.modify_commit", null, false)
            }));
            sections.add (list_of ({
                entry ("reset", _("Reset…"), "repo.reset_dialog", null, false),
                entry ("reset_advanced", _("Reset Advanced…"), "repo.reset_advanced", null, false),
                entry ("push_up_to", _("Push Up To…"), "repo.push_up_to", null, false)
            }));
            sections.add (list_of ({
                entry ("edit_message", _("Edit Commit Message…"), "repo.edit_commit_message", null, false),
                entry ("edit_author", _("Edit Author…"), "repo.edit_commit_author", null, false),
                entry ("squash", _("Squash Commits…"), "repo.squash_commits", ids, chain_in_head),
                entry ("reorder", _("Reorder Commits"), "repo.reorder_commits", ids, chain_in_head)
            }));
            sections.add (list_of ({
                entry ("use_message", _("Use Message for Commit"), "repo.use_commit_message", null, false),
                entry ("copy_message", _("Copy Message"), "repo.copy_commit_message", null, false),
                entry ("copy_id", _("Copy ID"), "repo.copy_ref_name", join_ids (commits, "\n"), true)
            }));
            sections.add (list_of ({
                entry ("format_patch", _("Format Patch…"), "repo.format_patch", ids, true),
                entry ("ff_merge", _("Fast-Forward Merge…"), "repo.ff_merge_commit", null, false)
            }));
        }

        private static void build_reflog (Commit cm, Gee.List<Gee.List<CommitMenuEntry>> sections) {
            string hex = cm.oid.hex;
            sections.add (list_of ({
                entry ("add_branch", _("Restore as Branch…"), "repo.create_branch_at",
                    "%s|%s".printf (hex, cm.reflog_selector ?? cm.oid.short_hex ()), true),
                entry ("checkout", _("Check Out Detached"), "repo.checkout_commit", hex, true),
                entry ("cherry_pick", _("Cherry-Pick…"), "repo.cherry_pick_commit", hex, true)
            }));
            sections.add (list_of ({
                entry ("copy_id", _("Copy ID"), "repo.copy_ref_name", hex, true),
                entry ("copy_message", _("Copy Message"), "repo.copy_commit_message", hex, true)
            }));
        }

        /** Space- or newline-separated full ids, oldest first. */
        private static string join_ids (Gee.List<Commit> commits, string sep) {
            var sb = new GLib.StringBuilder ();
            foreach (var c in commits) {
                if (sb.len > 0) {
                    sb.append (sep);
                }
                sb.append (c.oid.hex);
            }
            return sb.str;
        }

        private static CommitMenuEntry entry (string id, string label, string? action, string? target, bool enabled) {
            return new CommitMenuEntry (id, label, action, target, enabled && action != null);
        }

        private static Gee.List<CommitMenuEntry> list_of (CommitMenuEntry[] entries) {
            var list = new Gee.ArrayList<CommitMenuEntry> ();
            foreach (var e in entries) {
                list.add (e);
            }
            return list;
        }

        /** Finds an entry by id in built sections (tests and keyboard helpers). */
        public static CommitMenuEntry? find (Gee.List<Gee.List<CommitMenuEntry>> sections, string id) {
            foreach (var s in sections) {
                foreach (var e in s) {
                    if (e.id == id) {
                        return e;
                    }
                }
            }
            return null;
        }
    }
}
