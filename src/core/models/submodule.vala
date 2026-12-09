namespace NoGit.Core {

    public enum SubmoduleState {
        SYNCED,
        MODIFIED,
        OUT_OF_DATE,
        UNINITIALIZED,
        MISSING,
        CONFLICT,
        SPARSE_EXCLUDED
    }

    public enum SubmoduleUpdateMode {
        RECORDED,
        REMOTE_CHECKOUT,
        REMOTE_MERGE,
        REMOTE_REBASE,
        INIT_ONLY
    }

    /**
     * Metadata and working-tree status for one registered git submodule in a repository.
     */
    public class SubmoduleInfo : GLib.Object {
        public string name { get; construct; }
        public string path { get; construct; }
        public string parent_key { get; set; default = ""; }
        public string url { get; construct; default = ""; }
        public string active_url { get; set; default = ""; }
        public string? branch { get; construct; default = null; }
        public Oid? recorded_oid { get; private set; default = null; }
        public Oid? head_oid { get; private set; default = null; }
        public Oid? checked_out_oid { get { return head_oid; } }
        public SubmoduleState state { get; construct; default = SubmoduleState.SYNCED; }
        public bool has_embedded_git_dir { get; construct; default = false; }
        public SubmoduleFlags flags { get; set; default = new SubmoduleFlags (); }
        public string head_label { get; set; default = ""; }
        public string? on_branch { get; set; default = null; }
        public string? describe_label { get; set; default = null; }
        public Gee.List<SubmoduleInfo> children { get; private set; default = new Gee.ArrayList<SubmoduleInfo> (); }

        public bool dirty {
            get { return flags.dirty || children_dirty (); }
        }

        public bool url_out_of_sync {
            get { return active_url != "" && url != "" && active_url != url; }
        }

        public SubmoduleInfo (
            string name,
            string path,
            string url,
            string? branch,
            Oid? recorded_oid,
            Oid? head_oid,
            SubmoduleState state,
            bool has_embedded_git_dir = false
        ) {
            Object (
                name: name,
                path: path,
                url: url,
                branch: branch,
                state: state,
                has_embedded_git_dir: has_embedded_git_dir
            );
            this.recorded_oid = recorded_oid;
            this.head_oid = head_oid;
            this.active_url = url;
            if (head_label == "") {
                if (state == SubmoduleState.UNINITIALIZED) {
                    head_label = "not initialised";
                } else if (state == SubmoduleState.MISSING) {
                    head_label = "missing";
                } else if (state == SubmoduleState.SPARSE_EXCLUDED) {
                    head_label = "sparse-excluded";
                } else if (head_oid != null) {
                    head_label = head_oid.short_hex ();
                }
            }
        }

        public bool children_dirty () {
            foreach (var child in children) {
                if (child.dirty) {
                    return true;
                }
            }
            return false;
        }

        /** Flattens this submodule and all nested descendants into {@link out_list} depth-first. */
        public void collect_recursive (Gee.List<SubmoduleInfo> out_list) {
            out_list.add (this);
            foreach (var child in children) {
                child.collect_recursive (out_list);
            }
        }

        public string state_label () {
            switch (state) {
                case SubmoduleState.MISSING:
                    return "MISSING";
                case SubmoduleState.UNINITIALIZED:
                    return "Not initialized";
                case SubmoduleState.OUT_OF_DATE:
                    return "Out of date";
                case SubmoduleState.MODIFIED:
                    return "Modified";
                case SubmoduleState.CONFLICT:
                    return "Conflict";
                case SubmoduleState.SPARSE_EXCLUDED:
                    return "Sparse-excluded";
                case SubmoduleState.SYNCED:
                default:
                    return has_embedded_git_dir ? "Embedded .git" : "In sync";
            }
        }
    }

    /**
     * Uncommitted work or commits only reachable from a detached HEAD found before moving or
     * removing a submodule.
     */
    public class SubmoduleRisk : GLib.Object {
        public string name { get; construct; }
        public string path { get; construct; }
        public string? work_tree_path { get; construct; default = null; }
        public uint modified_count { get; construct; default = 0; }
        public uint untracked_count { get; construct; default = 0; }
        public Gee.List<string> detached_commits { get; private set; default = new Gee.ArrayList<string> (); }
        public uint detached_commit_count { get; set; default = 0; }

        public bool has_uncommitted { get { return modified_count > 0 || untracked_count > 0; } }
        public bool has_detached_commits { get { return detached_commit_count > 0 || detached_commits.size > 0; } }
        public bool has_risk { get { return has_uncommitted || has_detached_commits; } }

        public SubmoduleRisk (
            string name,
            string path,
            string? work_tree_path,
            uint modified_count = 0,
            uint untracked_count = 0,
            uint detached_commit_count = 0,
            Gee.List<string>? detached_commits = null
        ) {
            Object (
                name: name,
                path: path,
                work_tree_path: work_tree_path,
                modified_count: modified_count,
                untracked_count: untracked_count
            );
            this.detached_commit_count = detached_commit_count;
            if (detached_commits != null) {
                this.detached_commits.add_all (detached_commits);
            }
        }
    }

    /**
     * Parsed Git LFS pointer metadata (`version https://git-lfs.github.com/spec/v1`,
     * `oid sha256:...`, `size ...`) for blobs under 1 KB.
     */
    public class LfsPointerInfo : GLib.Object {
        public const int MAX_POINTER_BYTES = 1024;
        public const string SPEC_PREFIX = "version https://git-lfs.github.com/spec/v1";

        public string oid { get; construct; }
        public uint64 size_bytes { get; construct; }

        public LfsPointerInfo (string oid, uint64 size_bytes) {
            Object (oid: oid, size_bytes: size_bytes);
        }

        public string short_oid () {
            string clean = oid.has_prefix ("sha256:") ? oid.substring (7) : oid;
            return clean.length > 8 ? clean.substring (0, 8) : clean;
        }

        public string format_card () {
            return "Git LFS object (%s, oid %s…)".printf (
                ByteSizeFormat.format (size_bytes),
                short_oid ()
            );
        }

        public static LfsPointerInfo? parse_bytes (GLib.Bytes? bytes) {
            if (bytes == null || bytes.get_size () == 0 || bytes.get_size () > MAX_POINTER_BYTES) {
                return null;
            }
            unowned uint8[] data = bytes.get_data ();
            for (int i = 0; i < data.length; i++) {
                if (data[i] == 0) {
                    return null;
                }
            }
            string text = ((string) data).make_valid ((ssize_t) data.length);
            return parse_text (text);
        }

        public static LfsPointerInfo? parse_text (string text) {
            if (text.length == 0 || text.length > MAX_POINTER_BYTES) {
                return null;
            }
            string[] lines = text.split ("\n");
            if (lines.length < 3) {
                return null;
            }
            if (lines[0].chomp () != SPEC_PREFIX) {
                return null;
            }
            string? found_oid = null;
            uint64 found_size = 0;
            bool has_size = false;
            for (int i = 1; i < lines.length; i++) {
                string line = lines[i].chomp ();
                if (line == "") {
                    continue;
                }
                if (line.has_prefix ("oid ")) {
                    found_oid = line.substring (4).strip ();
                } else if (line.has_prefix ("size ")) {
                    uint64 parsed = 0;
                    if (uint64.try_parse (line.substring (5).strip (), out parsed)) {
                        found_size = parsed;
                        has_size = true;
                    }
                }
            }
            if (found_oid == null || found_oid == "" || !has_size) {
                return null;
            }
            return new LfsPointerInfo (found_oid, found_size);
        }

        /**
         * Inspects a single-hunk diff for an added/removed/updated LFS pointer (under 1 KB).
         * Returns the new pointer when present (or old pointer for deletions).
         */
        public static LfsPointerInfo? from_diff (FileDiff? fd, out LfsPointerInfo? old_ptr = null) {
            old_ptr = null;
            if (fd == null || fd.binary || fd.hunks.size != 1) {
                return null;
            }
            var hunk = fd.hunks.get (0);
            if (hunk.lines.size > 12) {
                return null;
            }
            var old_sb = new GLib.StringBuilder ();
            var new_sb = new GLib.StringBuilder ();
            foreach (var line in hunk.lines) {
                if (line.kind == DiffLineKind.CONTEXT) {
                    old_sb.append (line.text).append_c ('\n');
                    new_sb.append (line.text).append_c ('\n');
                } else if (line.kind == DiffLineKind.REMOVED) {
                    old_sb.append (line.text).append_c ('\n');
                } else if (line.kind == DiffLineKind.ADDED) {
                    new_sb.append (line.text).append_c ('\n');
                }
            }
            old_ptr = parse_text (old_sb.str);
            var new_ptr = parse_text (new_sb.str);
            return new_ptr ?? old_ptr;
        }
    }

    /** Human-readable binary/file size formatting shared across Core/ViewModels/UI. */
    public class ByteSizeFormat : GLib.Object {
        public static string format (uint64 bytes) {
            if (bytes >= 1024UL * 1024UL * 1024UL) {
                return format_unit (bytes, 1024UL * 1024UL * 1024UL, "GB");
            }
            if (bytes >= 1024UL * 1024UL) {
                return format_unit (bytes, 1024UL * 1024UL, "MB");
            }
            if (bytes >= 1024UL) {
                return format_unit (bytes, 1024UL, "KB");
            }
            return "%llu B".printf (bytes);
        }

        private static string format_unit (uint64 bytes, uint64 denom, string unit) {
            uint64 tenths = (bytes * 10 + denom / 2) / denom;
            uint64 whole = tenths / 10;
            uint64 frac = tenths % 10;
            if (frac == 0 || whole >= 10) {
                return "%llu %s".printf (whole, unit);
            }
            return "%llu.%llu %s".printf (whole, frac, unit);
        }
    }
}
