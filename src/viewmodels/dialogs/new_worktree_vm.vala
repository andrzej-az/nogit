using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** What the New Worktree dialog does once the worktree exists. */
    public enum WorktreeAfterCreate {
        /** Show the new worktree in this window. */
        SWITCH_HERE,
        NEW_WINDOW,
        STAY
    }

    /**
     * One entry of the New Worktree dialog's branch list: a local branch, or a remote branch
     * that becomes a new local branch tracking it. A branch open in a worktree is listed but
     * cannot be chosen; `reason` says where it is open.
     */
    public class WorktreeBranchChoice : GLib.Object {
        /** As shown and typed: "feature/x" or "origin/feature/x". */
        public string name { get; construct; }
        public bool is_remote { get; construct; }
        /** The local branch the worktree will have: `name`, or the remote branch without its remote. */
        public string local_name { get; construct; }
        public bool selectable { get; construct; }
        public string reason { get; construct; }

        public WorktreeBranchChoice (string name, bool is_remote, string local_name, bool selectable, string reason) {
            Object (name: name, is_remote: is_remote, local_name: local_name, selectable: selectable, reason: reason);
        }
    }

    /**
     * The New Worktree dialog: a new branch, an existing (or remote) branch, or a detached
     * commit; the folder, which follows the suggested one until the user edits it; color,
     * submodules, local files to copy, and what to do afterwards. `validation_message` says why
     * Create is off (empty while typing a name).
     */
    public class NewWorktreeViewModel : RepositoryViewModel {
        public WorktreeAddMode mode { get; set; default = WorktreeAddMode.NEW_BRANCH; }
        /** NEW_BRANCH: the branch to create. */
        public string branch_name { get; set; default = ""; }
        /** NEW_BRANCH: where it starts ("HEAD", a branch or a commit id). */
        public string start_point { get; set; default = "HEAD"; }
        /** EXISTING_BRANCH: a local branch, or a remote branch ("origin/x") to track. */
        public string existing_branch { get; set; default = ""; }
        /** EXISTING_BRANCH with a remote branch: a new local branch tracking it is made. */
        public bool track_remote { get; private set; default = false; }
        /** DETACHED: the commit, tag or branch to check out. */
        public string commitish { get; set; default = ""; }

        public string path { get; set; default = ""; }
        /** The user typed or picked a folder; it no longer follows the branch name. */
        public bool path_edited { get; private set; default = false; }

        public string color { get; set; default = "teal"; }
        public bool has_submodules { get; private set; default = false; }
        public bool init_submodules { get; set; default = false; }
        /** The repository has `nogit.worktree.copyFiles` patterns (else the option is hidden). */
        public bool show_copy_files { get; private set; default = false; }
        public bool copy_files { get; set; default = true; }
        public WorktreeAfterCreate after { get; set; default = WorktreeAfterCreate.SWITCH_HERE; }

        /** "git worktree add …" for the current choices; "" when they are not valid. */
        public string command_preview { get; private set; default = ""; }
        /** Why Create is off; "" when it is on. */
        public string validation_message { get; private set; default = ""; }
        /** Which field `validation_message` is about: "choice" (branch or commit), "folder", or "". */
        public string validation_target { get; private set; default = ""; }
        /** The message only asks to fill in an empty field (shown as a hint, not an error). */
        public bool validation_is_prompt { get; private set; default = false; }
        public bool can_create { get; private set; default = false; }

        /** WorktreeBranchChoice items: local branches, then remote branches. */
        public GLib.ListStore branch_choices { get; private set; }

        private RepositoryOperations? ops = null;
        private ulong busy_sig = 0;
        private bool setting_path = false;
        private bool listening = false;
        /* Creating or created: the folder no longer follows suggestions (it would move to "-2"). */
        private bool created = false;

        public NewWorktreeViewModel (RepositorySession session) {
            Object (session: session);
        }

        /** Preset: check out the existing local branch `name`. */
        public static NewWorktreeViewModel for_branch (RepositorySession session, string name) {
            var vm = new NewWorktreeViewModel (session);
            vm.existing_branch = name;
            vm.mode = WorktreeAddMode.EXISTING_BRANCH;
            return vm;
        }

        /** Preset: a new local branch tracking remote branch `name` ("origin/x"). */
        public static NewWorktreeViewModel for_remote (RepositorySession session, string name) {
            return for_branch (session, name);
        }

        /** Preset: a new branch starting at `commit` (Detached is one click away). */
        public static NewWorktreeViewModel for_commit (RepositorySession session, Oid commit) {
            var vm = new NewWorktreeViewModel (session);
            vm.start_point = commit.hex;
            vm.commitish = commit.hex;
            return vm;
        }

        construct {
            branch_choices = new GLib.ListStore (typeof (WorktreeBranchChoice));
            ops = session.operations;
            if (ops != null) {
                busy_sig = ops.notify["busy"].connect (on_busy_changed);
            }
            var svc = session.worktrees;
            color = svc.next_color ();
            var prefs = svc.settings;
            if (prefs != null) {
                after = (WorktreeAfterCreate) prefs.worktree_after_create;
            }
            show_copy_files = svc.copy_patterns ().size > 0;
            has_submodules = (session.submodules != null && session.submodules.size > 0) || gitmodules_present ();
            init_submodules = has_submodules;
            svc.changed.connect (on_worktrees_changed);
            notify.connect (on_property_changed);
            listening = true;
            svc.start ();
            rebuild_choices ();
            follow_path ();
            revalidate ();
        }

        public override void dispose_vm () {
            if (listening) {
                session.worktrees.changed.disconnect (on_worktrees_changed);
                notify.disconnect (on_property_changed);
                listening = false;
            }
            if (ops != null && busy_sig != 0) {
                ops.disconnect (busy_sig);
                busy_sig = 0;
            }
            base.dispose_vm ();
        }

        protected override void on_refs_changed () {
            rebuild_choices ();
            revalidate ();
        }

        private void on_worktrees_changed () {
            if (!show_copy_files && session.worktrees.copy_patterns ().size > 0) {
                show_copy_files = true;
            }
            rebuild_choices ();
            follow_path ();
            revalidate ();
        }

        private void on_busy_changed () {
            busy = ops != null && ops.busy;
            revalidate ();
        }

        private void on_property_changed (GLib.ParamSpec p) {
            switch (p.name) {
                case "path":
                    if (!setting_path) {
                        path_edited = true;
                    }
                    revalidate ();
                    break;
                case "mode":
                    if (mode == WorktreeAddMode.EXISTING_BRANCH && existing_branch.strip () == "") {
                        // Start on the first branch that can be chosen; follow_path runs from that notify.
                        var first = first_selectable ();
                        if (first != null) {
                            existing_branch = first.name;
                            break;
                        }
                    }
                    follow_path ();
                    revalidate ();
                    break;
                case "branch-name":
                case "existing-branch":
                case "commitish":
                    follow_path ();
                    revalidate ();
                    break;
                case "start-point":
                    revalidate ();
                    break;
                default:
                    break;
            }
        }

        /** Go back to the suggested folder, following the branch name again. */
        public void follow_suggested_path () {
            path_edited = false;
            follow_path ();
            revalidate ();
        }

        private void follow_path () {
            if (path_edited || created) {
                return;
            }
            string label = path_label ();
            string suggested = label != "" ? (session.worktrees.suggest_path (label).get_path () ?? "") : "";
            if (suggested != path) {
                setting_path = true;
                path = suggested;
                setting_path = false;
            }
        }

        /* The name the folder is made from. */
        private string path_label () {
            switch (mode) {
                case WorktreeAddMode.EXISTING_BRANCH:
                    var ch = choice_for (existing_branch.strip ());
                    return ch != null ? ch.local_name : existing_branch.strip ();
                case WorktreeAddMode.DETACHED:
                    string c = commitish.strip ();
                    return (c.length == 40 && Oid.parse (c) != null) ? c.substring (0, 8) : c;
                default:
                    return branch_name.strip ();
            }
        }

        private bool gitmodules_present () {
            var wt = session.info.work_tree;
            return wt != null && wt.get_child (".gitmodules").query_exists (null);
        }

        private void rebuild_choices () {
            var items = new Gee.ArrayList<WorktreeBranchChoice> ();
            var remotes = new Gee.ArrayList<WorktreeBranchChoice> ();
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH) {
                        var open_in = session.worktrees.find_by_branch (rf.short_name);
                        string reason = "";
                        if (open_in != null) {
                            /* TRANSLATORS: why a branch cannot be picked for a new worktree; %s is a folder name. */
                            reason = _("Open in %s").printf (open_in.display_name);
                        }
                        items.add (new WorktreeBranchChoice (rf.short_name, false, rf.short_name, open_in == null, reason));
                    } else if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null) {
                        int slash = rf.short_name.index_of_char ('/');
                        string local = slash > 0 ? rf.short_name.substring (slash + 1) : rf.short_name;
                        remotes.add (new WorktreeBranchChoice (rf.short_name, true, local, true, ""));
                    }
                }
            }
            items.sort ((a, b) => GLib.strcmp (a.name, b.name));
            remotes.sort ((a, b) => GLib.strcmp (a.name, b.name));
            items.add_all (remotes);
            branch_choices.splice (0, branch_choices.get_n_items (), items.to_array ());
        }

        /** The first local branch that is not open in a worktree, else the first remote branch, or null. */
        public WorktreeBranchChoice? first_selectable () {
            for (uint i = 0; i < branch_choices.get_n_items (); i++) {
                var ch = (WorktreeBranchChoice) branch_choices.get_item (i);
                if (ch.selectable) {
                    return ch;
                }
            }
            return null;
        }

        /** The listed branch called `name` (locals win over a remote of the same name), or null. */
        public WorktreeBranchChoice? choice_for (string name) {
            WorktreeBranchChoice? remote = null;
            for (uint i = 0; i < branch_choices.get_n_items (); i++) {
                var ch = (WorktreeBranchChoice) branch_choices.get_item (i);
                if (ch.name == name) {
                    if (!ch.is_remote) {
                        return ch;
                    }
                    remote = ch;
                }
            }
            return remote;
        }

        private bool local_branch_exists (string name) {
            var ch = choice_for (name);
            return ch != null && !ch.is_remote;
        }

        /** The request for the current choices, or null when they are not complete. */
        public WorktreeAddRequest? build_request () {
            string p = path.strip ();
            if (p == "") {
                return null;
            }
            var file = GLib.File.new_for_path (p);
            switch (mode) {
                case WorktreeAddMode.NEW_BRANCH:
                    string b = branch_name.strip ();
                    if (b == "") {
                        return null;
                    }
                    string sp = start_point.strip ();
                    return new WorktreeAddRequest.new_branch (file, b, (sp == "" || sp == "HEAD") ? null : sp);
                case WorktreeAddMode.EXISTING_BRANCH:
                    var ch = choice_for (existing_branch.strip ());
                    if (ch == null) {
                        return null;
                    }
                    if (ch.is_remote) {
                        return new WorktreeAddRequest.new_branch (file, ch.local_name, ch.name, true);
                    }
                    return new WorktreeAddRequest.existing_branch (file, ch.name);
                case WorktreeAddMode.DETACHED:
                    string c = commitish.strip ();
                    return c != "" ? new WorktreeAddRequest.detached (file, c) : null;
                default:
                    return null;
            }
        }

        private void revalidate () {
            var ch = mode == WorktreeAddMode.EXISTING_BRANCH ? choice_for (existing_branch.strip ()) : null;
            bool tracking = ch != null && ch.is_remote;
            if (track_remote != tracking) {
                track_remote = tracking;
            }
            string msg = choice_problem (ch);
            string target = msg != "" ? "choice" : "";
            if (msg == "") {
                msg = folder_problem ();
                target = msg != "" ? "folder" : "";
            }
            bool prompt = (target == "choice" && empty_choice ()) || (target == "folder" && path.strip () == "");
            var req = msg == "" ? build_request () : null;
            string preview = req != null ? WorktreeCommands.preview (req) : "";
            if (msg == "" && req != null && preview == "") {
                // Something git would refuse (e.g. an option-like commit).
                msg = _("Git cannot use these settings.");
            }
            if (msg == "") {
                target = "";
                prompt = false;
            }
            // Target and prompt first: a view styles the message when it changes.
            validation_target = target;
            validation_is_prompt = prompt;
            validation_message = msg;
            command_preview = msg == "" ? preview : "";
            can_create = msg == "" && req != null && !(ops != null && ops.busy);
        }

        /* The branch or commit field of the current mode is empty. */
        private bool empty_choice () {
            switch (mode) {
                case WorktreeAddMode.EXISTING_BRANCH:
                    return existing_branch.strip () == "";
                case WorktreeAddMode.DETACHED:
                    return commitish.strip () == "";
                default:
                    return branch_name.strip () == "";
            }
        }

        /**
         * Browse… picked `folder`: an empty or new folder is used as is; for a folder that has
         * files (usually the parent the user meant), the worktree goes into a new subfolder
         * named like the suggested one.
         */
        public void use_browsed_folder (string folder) {
            string chosen = folder;
            if (GLib.FileUtils.test (folder, GLib.FileTest.IS_DIR) && !dir_is_empty (folder)) {
                string label = path_label ();
                string name = label != "" ? (session.worktrees.suggest_path (label).get_basename () ?? "") : "";
                if (name == "") {
                    name = GLib.Path.get_basename (session.info.work_tree != null
                        ? (session.info.work_tree.get_path () ?? "worktree") : "worktree") + "-worktree";
                }
                chosen = GLib.Path.build_filename (folder, name);
            }
            path = chosen;
        }

        /* "" when the branch or commit part is fine. */
        private string choice_problem (WorktreeBranchChoice? ch) {
            switch (mode) {
                case WorktreeAddMode.NEW_BRANCH: {
                    string b = branch_name.strip ();
                    if (b == "") {
                        return _("Enter a name for the new branch.");
                    }
                    string? err = AddBranchViewModel.validate_new_branch_name (session, b);
                    return err ?? "";
                }
                case WorktreeAddMode.EXISTING_BRANCH: {
                    string b = existing_branch.strip ();
                    if (b == "") {
                        return _("Choose a branch.");
                    }
                    if (ch == null) {
                        return _("There is no branch named “%s”.").printf (b);
                    }
                    if (!ch.selectable) {
                        var open_in = session.worktrees.find_by_branch (ch.name);
                        return _("“%s” is already checked out in %s. A branch can be open in only one worktree.")
                            .printf (ch.name, open_in != null ? open_in.display_name : "?");
                    }
                    if (ch.is_remote && local_branch_exists (ch.local_name)) {
                        return _("A local branch “%s” already exists. Choose it instead of %s.").printf (ch.local_name, ch.name);
                    }
                    return "";
                }
                case WorktreeAddMode.DETACHED: {
                    string c = commitish.strip ();
                    if (c == "") {
                        return _("Enter a commit, tag or branch.");
                    }
                    return "";
                }
                default:
                    return "";
            }
        }

        /* "" when the folder can be used: it does not exist yet, or is an empty folder. */
        private string folder_problem () {
            string p = path.strip ();
            if (p == "") {
                return _("Choose a folder for the worktree.");
            }
            if (!GLib.Path.is_absolute (p)) {
                return _("Enter the full path of the folder.");
            }
            if (!GLib.FileUtils.test (p, GLib.FileTest.EXISTS)) {
                return "";
            }
            if (!GLib.FileUtils.test (p, GLib.FileTest.IS_DIR) || !dir_is_empty (p)) {
                return _("“%s” already exists and is not an empty folder.").printf (p);
            }
            return "";
        }

        private static bool dir_is_empty (string p) {
            try {
                var d = GLib.Dir.open (p);
                return d.read_name () == null;
            } catch (GLib.FileError e) {
                return false;
            }
        }

        /** Creates the worktree; the dialog then acts on `after`. Null when Create is off. */
        public async OpOutcome? create () {
            revalidate ();
            var req = build_request ();
            if (!can_create || req == null || ops == null) {
                return null;
            }
            Gee.List<string>? patterns = (show_copy_files && copy_files) ? session.worktrees.copy_patterns () : null;
            created = true;     // the list may refresh before the op returns
            var outcome = yield ops.worktree_add (req, patterns, color, has_submodules && init_submodules);
            created = outcome.ok;
            if (outcome.ok) {
                yield session.worktrees.refresh ();
            } else {
                error_message = outcome.error != null ? outcome.error.message : _("Could not create the worktree.");
            }
            return outcome;
        }
    }
}
