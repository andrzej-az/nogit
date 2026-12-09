using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One commit in a submodule pointer range (`brings_in` or `drops`). */
    public class SubmoduleCommitRow : GLib.Object {
        public Commit commit { get; construct; }

        public string short_id { owned get { return commit.oid.short_hex (7); } }
        public string subject { owned get { return commit.subject; } }
        public string author_date {
            owned get {
                string who = commit.author.name;
                string when = Format.relative_date (commit.author.when);
                return (who != "" && when != "") ? "%s · %s".printf (who, when) : (who != "" ? who : when);
            }
        }

        public SubmoduleCommitRow (Commit commit) {
            Object (commit: commit);
        }
    }

    /**
     * Rich summary card shown in ChangesPanel / CommitDetails when a changed entry is a
     * submodule pointer (mode 160000) or dirty submodule working tree.
     */
    public class SubmoduleChangeViewModel : GLib.Object {
        public const int MAX_COMMITS = 100;

        public RepositorySession session { get; construct; }
        public string path { get; construct; }
        public bool is_working_tree { get; construct; default = false; }
        public bool is_staged { get; construct; default = false; }

        public Oid? from_oid { get; private set; default = null; }
        public Oid? to_oid { get; private set; default = null; }
        public string from_short { get; private set; default = ""; }
        public string to_short { get; private set; default = ""; }
        public string from_label { get; private set; default = ""; }
        public string to_label { get; private set; default = ""; }
        public string header_text { get; private set; default = ""; }
        public string detail_text { get; private set; default = ""; }
        public string range_spec { get; private set; default = ""; }
        public string? missing_hint { get; private set; default = null; }

        public bool is_added { get; private set; default = false; }
        public bool is_removed { get; private set; default = false; }
        public bool has_dirty_content { get; private set; default = false; }
        public bool has_untracked_content { get; private set; default = false; }
        public bool is_uninitialised { get; private set; default = false; }
        public bool is_missing { get; private set; default = false; }
        public bool objects_missing { get; private set; default = false; }
        public bool can_open { get; private set; default = false; }
        public bool can_initialise { get; private set; default = false; }
        public bool can_fetch { get; private set; default = false; }
        public bool can_update_to_recorded { get; private set; default = false; }
        public string? submodule_worktree_path { get; private set; default = null; }

        public GLib.ListStore brings_in { get; private set; }
        public int brings_in_count { get; private set; default = 0; }
        public bool brings_in_capped { get; private set; default = false; }
        public GLib.ListStore drops { get; private set; }
        public int drops_count { get; private set; default = 0; }
        public bool drops_capped { get; private set; default = false; }

        public signal void updated ();

        public SubmoduleChangeViewModel (
            RepositorySession session,
            string path,
            bool is_working_tree = false,
            bool is_staged = false
        ) {
            Object (
                session: session,
                path: path,
                is_working_tree: is_working_tree,
                is_staged: is_staged
            );
        }

        construct {
            brings_in = new GLib.ListStore (typeof (SubmoduleCommitRow));
            drops = new GLib.ListStore (typeof (SubmoduleCommitRow));
        }

        public async void load (
            FileDiff? fd,
            WorkingFileRow? working,
            FileRow? file,
            GLib.Cancellable? cancel = null
        ) {
            Oid? parsed_old = null;
            Oid? parsed_new = null;
            bool diff_dirty = false;

            if (fd != null) {
                foreach (var h in fd.hunks) {
                    foreach (var line in h.lines) {
                        Oid? oid;
                        bool line_dirty;
                        if (parse_subproject_line (line.text, out oid, out line_dirty)) {
                            if (line_dirty) {
                                diff_dirty = true;
                            }
                            if (line.kind == DiffLineKind.REMOVED) {
                                parsed_old = oid;
                            } else if (line.kind == DiffLineKind.ADDED) {
                                parsed_new = oid;
                            }
                        }
                    }
                }
                if (fd.kind == ChangeKind.ADDED) {
                    is_added = true;
                } else if (fd.kind == ChangeKind.DELETED) {
                    is_removed = true;
                }
            }
            if (file != null) {
                if (file.change.kind == ChangeKind.ADDED) {
                    is_added = true;
                } else if (file.change.kind == ChangeKind.DELETED) {
                    is_removed = true;
                }
            }

            SubmoduleInfo? sub = find_submodule (session.submodules, path);
            if (sub != null) {
                is_uninitialised = (sub.state == SubmoduleState.UNINITIALIZED);
                is_missing = (sub.state == SubmoduleState.MISSING);
                if (sub.flags.modified) {
                    has_dirty_content = true;
                }
                if (sub.flags.untracked) {
                    has_untracked_content = true;
                }
                if (is_working_tree && !is_staged) {
                    if (parsed_old == null && sub.recorded_oid != null) {
                        parsed_old = sub.recorded_oid;
                    }
                    if (parsed_new == null && sub.head_oid != null) {
                        parsed_new = sub.head_oid;
                    }
                }
            }
            if (working != null && working.entry.submodule_flags != null) {
                if (working.entry.submodule_flags.modified) {
                    has_dirty_content = true;
                }
                if (working.entry.submodule_flags.untracked) {
                    has_untracked_content = true;
                }
            }
            if (diff_dirty) {
                has_dirty_content = true;
            }

            from_oid = parsed_old;
            to_oid = parsed_new;
            from_short = parsed_old != null ? ((Oid) parsed_old).short_hex (7) : "";
            to_short = parsed_new != null ? ((Oid) parsed_new).short_hex (7) : "";
            from_label = from_short;
            to_label = to_short;
            if (sub != null && sub.head_oid != null && to_oid != null && Oid.equal ((Oid) sub.head_oid, (Oid) to_oid)) {
                if (sub.on_branch != null && sub.on_branch != "") {
                    to_label = "%s (%s)".printf (to_short, sub.on_branch);
                } else if (sub.head_label != "" && sub.head_label != to_short) {
                    to_label = sub.head_label;
                }
            }

            if (from_oid != null && to_oid != null) {
                range_spec = "%s..%s".printf (((Oid) from_oid).hex, ((Oid) to_oid).hex);
            } else if (to_oid != null) {
                range_spec = ((Oid) to_oid).hex;
            } else if (from_oid != null) {
                range_spec = ((Oid) from_oid).hex;
            } else {
                range_spec = "";
            }

            if (session.info.work_tree != null) {
                submodule_worktree_path = GLib.Path.build_filename (session.info.work_tree.get_path () ?? "", path);
            }
            can_initialise = is_uninitialised || is_missing;
            can_open = !is_uninitialised && !is_missing && submodule_worktree_path != null;
            bool pointer_moved = from_oid != null && to_oid != null && !Oid.equal ((Oid) from_oid, (Oid) to_oid);
            can_update_to_recorded = is_working_tree && !is_staged && pointer_moved && !is_uninitialised && !is_missing;

            brings_in.remove_all ();
            drops.remove_all ();
            brings_in_count = 0;
            brings_in_capped = false;
            drops_count = 0;
            drops_capped = false;
            objects_missing = false;
            missing_hint = null;
            can_fetch = false;

            if (is_uninitialised) {
                missing_hint = _("Submodule is not initialised. Initialise it to inspect its commits.");
            } else if (is_missing) {
                missing_hint = _("Submodule working directory is missing on disk. Restore it to inspect commits.");
            } else if (pointer_moved || (is_added && to_oid != null)) {
                try {
                    if (to_oid != null) {
                        var fwd = yield session.backend.submodule_commit_log (
                            session.info, path, from_oid, to_oid, MAX_COMMITS + 1, cancel
                        );
                        if (cancel != null && cancel.is_cancelled ()) {
                            return;
                        }
                        if (fwd.size > MAX_COMMITS) {
                            brings_in_capped = true;
                        }
                        int limit = int.min (fwd.size, MAX_COMMITS);
                        var rows = new Gee.ArrayList<GLib.Object> ();
                        for (int i = 0; i < limit; i++) {
                            rows.add (new SubmoduleCommitRow (fwd.get (i)));
                        }
                        brings_in.splice (0, 0, rows.to_array ());
                        brings_in_count = limit;
                    }
                    if (from_oid != null && to_oid != null && !is_added && !is_removed) {
                        var rev = yield session.backend.submodule_commit_log (
                            session.info, path, to_oid, from_oid, MAX_COMMITS + 1, cancel
                        );
                        if (cancel != null && cancel.is_cancelled ()) {
                            return;
                        }
                        if (rev.size > MAX_COMMITS) {
                            drops_capped = true;
                        }
                        int rlimit = int.min (rev.size, MAX_COMMITS);
                        var drows = new Gee.ArrayList<GLib.Object> ();
                        for (int i = 0; i < rlimit; i++) {
                            drows.add (new SubmoduleCommitRow (rev.get (i)));
                        }
                        drops.splice (0, 0, drows.to_array ());
                        drops_count = rlimit;
                    }
                } catch (GLib.IOError.CANCELLED e) {
                    return;
                } catch (GLib.Error e) {
                    objects_missing = true;
                    can_fetch = can_open;
                    missing_hint = _("Submodule commit objects aren't fetched locally yet. Fetch inside the submodule to view the commit list.");
                }
            }

            build_summary_text (pointer_moved);
            updated ();
        }

        private void build_summary_text (bool pointer_moved) {
            if (is_added || (from_oid == null && to_oid != null)) {
                header_text = to_short != ""
                    ? _("Submodule added at %s").printf (to_short)
                    : _("Submodule added");
            } else if (is_removed || (from_oid != null && to_oid == null)) {
                header_text = from_short != ""
                    ? _("Submodule removed (was %s)").printf (from_short)
                    : _("Submodule removed");
            } else if (pointer_moved) {
                header_text = _("%s → %s").printf (from_short, to_short);
            } else {
                header_text = to_short != ""
                    ? _("Submodule at %s (no pointer change)").printf (to_short)
                    : _("Submodule working tree changes");
            }

            var notes = new Gee.ArrayList<string> ();
            if (is_uninitialised) {
                notes.add (_("not initialised"));
            } else if (is_missing) {
                notes.add (_("missing on disk"));
            }
            if (brings_in_count > 0) {
                notes.add (brings_in_capped
                    ? _("brings in 100+ commits")
                    : ngettext ("brings in %d commit", "brings in %d commits", (ulong) brings_in_count).printf (brings_in_count));
            }
            if (drops_count > 0) {
                notes.add (drops_capped
                    ? _("drops 100+ commits")
                    : ngettext ("drops %d commit", "drops %d commits", (ulong) drops_count).printf (drops_count));
            }
            if (has_dirty_content) {
                notes.add (_("modified content inside submodule"));
            }
            if (has_untracked_content) {
                notes.add (_("untracked files inside submodule"));
            }
            detail_text = string.joinv (" · ", notes.to_array ());
        }

        private static bool parse_subproject_line (string text, out Oid? oid, out bool dirty) {
            oid = null;
            dirty = false;
            string s = text.strip ();
            if (!s.has_prefix ("Subproject commit ")) {
                return false;
            }
            string rest = s.substring ("Subproject commit ".length).strip ();
            if (rest.has_suffix ("-dirty")) {
                dirty = true;
                rest = rest.substring (0, rest.length - "-dirty".length);
            }
            oid = Oid.parse (rest);
            return oid != null;
        }

        private static SubmoduleInfo? find_submodule (Gee.List<SubmoduleInfo>? list, string target_path) {
            if (list == null) {
                return null;
            }
            foreach (var sm in list) {
                if (sm.path == target_path) {
                    return sm;
                }
                var nested = find_submodule (sm.children, target_path);
                if (nested != null) {
                    return nested;
                }
            }
            return null;
        }

        public async OpOutcome init_submodule () {
            return yield SubmoduleCommands.run_init_update (
                session, { path }, true, true, SubmoduleUpdateMode.RECORDED
            );
        }
    }
}
