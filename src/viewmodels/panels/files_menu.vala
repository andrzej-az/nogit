using NoGit.Core;

namespace NoGit.ViewModels {

    /**
     * One item of the working-tree file context menu. `action` is a detailed action name
     * (`repo.stage`) with an optional `target`; an entry with `children` is a submenu. A disabled
     * entry is shown greyed out.
     */
    public class FileMenuEntry : GLib.Object {
        public string id { get; construct; }
        public string label { get; construct; }
        public string? action { get; construct; }
        public GLib.Variant? target { get; construct; }
        public bool enabled { get; construct; }
        public Gee.List<FileMenuEntry>? children { get; construct; }

        public FileMenuEntry (string id, string label, string? action, GLib.Variant? target, bool enabled,
                              Gee.List<FileMenuEntry>? children = null) {
            Object (id: id, label: label, action: action, target: target, enabled: enabled, children: children);
        }
    }

    /** A group of menu entries, drawn between separators; `label` is an optional heading. */
    public class FileMenuSection : GLib.Object {
        public string? label { get; construct; }
        public Gee.List<FileMenuEntry> entries { get; construct; }

        public FileMenuSection (string? label, Gee.List<FileMenuEntry> entries) {
            Object (label: label, entries: entries);
        }
    }

    /**
     * Builds the right-click menu of the Working Tree file lists from the current selection of a
     * {@link WorkingTreeViewModel}: which items show, in which sections, and which are enabled.
     * Items backed by an action whose own enabled state already follows the selection (Stage,
     * Unstage, Discard, Delete, Commit) are always emitted enabled and let the action decide.
     * GTK-free; the file lists turn the sections into a menu model.
     */
    public class FilesMenuModel : GLib.Object {

        public static Gee.List<FileMenuSection> build (WorkingTreeViewModel vm) {
            var rows = vm.selected_rows ();
            int n = rows.size;
            WorkingFileRow? one = n == 1 ? rows.get (0) : null;

            bool any_submodule = false;
            foreach (var r in rows) {
                any_submodule = any_submodule || r.is_submodule;
            }
            bool on_disk = one != null && one.entry.worktree_status != FileStatus.DELETED
                && !(one.staged && one.entry.index_status == FileStatus.DELETED);
            bool regular = one != null && !one.is_submodule;
            bool tracked = regular && !one.is_untracked;
            bool conflict = one != null && one.is_conflict && !one.is_submodule;
            bool has_tree = vm.session.info.work_tree != null;

            var sections = new Gee.ArrayList<FileMenuSection> ();
            sections.add (new FileMenuSection (_("Open from Working Tree"), list_of ({
                entry ("open_file", _("Open File"), "repo.open_file", on_disk && has_tree),
                entry ("reveal_file", _("Reveal in Files"), "repo.reveal_file", one != null && has_tree)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("edit_file", _("Edit File"), "repo.edit_file", on_disk && regular && has_tree),
                entry ("show_changes", _("Show Changes"), "repo.compare", regular),
                entry ("log", _("Log"), "repo.scoped_log", tracked),
                entry ("blame", _("Blame"), "repo.blame", tracked && on_disk),
                entry ("investigate", _("Investigate"), "repo.investigate", tracked && on_disk)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("commit", _("Commit…"), "repo.commit", true),
                entry ("stash_selection", _("Stash Selection…"), "repo.stash_selection", n > 0 && !any_submodule)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("stage", _("Stage"), "repo.stage", true),
                entry ("unstage", _("Unstage"), "repo.unstage", true),
                entry ("index_editor", _("Index Editor"), "repo.index_editor", tracked && !conflict),
                entry ("rename", _("Rename…"), "repo.rename_file", on_disk && regular && !conflict)
            })));

            var resolve = new Gee.ArrayList<FileMenuEntry> ();
            if (conflict) {
                resolve.add (entry ("use_current", _("Use Current (Ours)"), "repo.resolve_conflict", true,
                                    new GLib.Variant ("(ss)", one.path, "use_current")));
                resolve.add (entry ("use_incoming", _("Use Incoming (Theirs)"), "repo.resolve_conflict", true,
                                    new GLib.Variant ("(ss)", one.path, "use_incoming")));
                resolve.add (entry ("mark_resolved", _("Mark as Resolved"), "repo.stage", true));
            }
            sections.add (new FileMenuSection (null, list_of ({
                entry ("conflict_solver", _("Conflict Solver"), "repo.file_conflict_solver", conflict),
                new FileMenuEntry ("resolve", _("Resolve"), null, null, conflict, resolve)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("ignore", _("Ignore…"), "repo.ignore_files", has_tree && vm.selection_all_untracked ()),
                entry ("discard", _("Discard…"), "repo.discard", true),
                entry ("remove", _("Remove…"), "repo.remove_files", vm.removable_paths ().size > 0),
                entry ("delete", _("Delete…"), "repo.delete_files", true)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("copy_name", _("Copy Name"), "repo.copy_name", n > 0),
                entry ("copy_path", _("Copy Path"), "repo.copy_absolute_path", n > 0 && has_tree),
                entry ("copy_relative_path", _("Copy Relative Path"), "repo.copy_path", n > 0)
            })));
            return sections;
        }

        /**
         * The same menu for files of a commit (Log window, History): the items for the working
         * tree's state (stage, discard, ...) are greyed; open, edit and copy act on the files'
         * paths in the working tree, through the Files list's own `files.*` actions; the tools
         * open on the focused file. `has_tree`: the repository has a working tree.
         */
        public static Gee.List<FileMenuSection> build_for_commit (FilesPanelViewModel f, bool has_tree) {
            var rows = f.selected_rows ();
            int n = rows.size;
            FileRow? one = n == 1 ? rows.get (0) : null;
            bool regular = one != null && !one.is_submodule;
            // Blame and Investigate need the file in that commit: not deleted by it.
            bool exists = regular && one.change.kind != ChangeKind.DELETED;

            var sections = new Gee.ArrayList<FileMenuSection> ();
            sections.add (new FileMenuSection (_("Open from Working Tree"), list_of ({
                entry ("open_file", _("Open File"), "files.open_commit_file", regular && has_tree),
                entry ("reveal_file", _("Reveal in Files"), "files.reveal_commit_file", one != null && has_tree)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("edit_file", _("Edit File"), "files.edit_commit_file", regular && has_tree),
                entry ("show_changes", _("Show Changes"), "repo.compare", regular),
                entry ("log", _("Log"), "repo.scoped_log", regular),
                entry ("blame", _("Blame"), "repo.blame", exists),
                entry ("investigate", _("Investigate"), "repo.investigate", exists)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("commit", _("Commit…"), "repo.commit", false),
                entry ("stash_selection", _("Stash Selection…"), "repo.stash_selection", false)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("stage", _("Stage"), "repo.stage", false),
                entry ("unstage", _("Unstage"), "repo.unstage", false),
                entry ("index_editor", _("Index Editor"), "repo.index_editor", false),
                entry ("rename", _("Rename…"), "repo.rename_file", false)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("conflict_solver", _("Conflict Solver"), "repo.file_conflict_solver", false),
                new FileMenuEntry ("resolve", _("Resolve"), null, null, false, new Gee.ArrayList<FileMenuEntry> ())
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("ignore", _("Ignore…"), "repo.ignore_files", false),
                entry ("discard", _("Discard…"), "repo.discard", false),
                entry ("remove", _("Remove…"), "repo.remove_files", false),
                entry ("delete", _("Delete…"), "repo.delete_files", false)
            })));
            sections.add (new FileMenuSection (null, list_of ({
                entry ("copy_name", _("Copy Name"), "files.copy_commit_name", n > 0),
                entry ("copy_path", _("Copy Path"), "files.copy_commit_absolute_path", n > 0 && has_tree),
                entry ("copy_relative_path", _("Copy Relative Path"), "files.copy_commit_path", n > 0)
            })));
            return sections;
        }

        /** The entry with `id` (searching submenus too), or null. */
        public static FileMenuEntry? find (Gee.List<FileMenuSection> sections, string id) {
            foreach (var sec in sections) {
                foreach (var e in sec.entries) {
                    if (e.id == id) {
                        return e;
                    }
                    if (e.children != null) {
                        foreach (var c in e.children) {
                            if (c.id == id) {
                                return c;
                            }
                        }
                    }
                }
            }
            return null;
        }

        private static FileMenuEntry entry (string id, string label, string action, bool enabled,
                                            GLib.Variant? target = null) {
            return new FileMenuEntry (id, label, action, target, enabled);
        }

        private static Gee.List<FileMenuEntry> list_of (FileMenuEntry[] items) {
            var l = new Gee.ArrayList<FileMenuEntry> ();
            foreach (var e in items) {
                l.add (e);
            }
            return l;
        }
    }
}
