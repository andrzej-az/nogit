using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git status --porcelain=v2 -z --branch --show-stash ...` output.
     */
    public class StatusV2Parser : GLib.Object {

        public static StatusSnapshot parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static StatusSnapshot parse_records (string[] records) throws GitError {
            Oid? branch_oid = null;
            string? branch_head = null;
            string? branch_upstream = null;
            int ahead = 0;
            int behind = 0;
            int stash_count = 0;
            var entries = new Gee.ArrayList<StatusEntry> ();

            int i = 0;
            while (i < records.length) {
                unowned string rec = records[i];
                i++;
                if (rec.length == 0) {
                    throw new GitError.PARSE ("Unexpected empty record in status porcelain v2");
                }

                if (rec.has_prefix ("# ")) {
                    parse_header (
                        rec,
                        ref branch_oid,
                        ref branch_head,
                        ref branch_upstream,
                        ref ahead,
                        ref behind,
                        ref stash_count
                    );
                } else if (rec.has_prefix ("1 ")) {
                    entries.add (parse_ordinary (rec));
                } else if (rec.has_prefix ("2 ")) {
                    if (i >= records.length) {
                        throw new GitError.PARSE ("Missing origPath NUL record after rename/copy status entry");
                    }
                    unowned string orig_rec = records[i];
                    i++;
                    entries.add (parse_rename_or_copy (rec, orig_rec));
                } else if (rec.has_prefix ("u ")) {
                    entries.add (parse_unmerged (rec));
                } else if (rec.has_prefix ("? ")) {
                    entries.add (parse_simple_path (rec, FileStatus.UNTRACKED));
                } else if (rec.has_prefix ("! ")) {
                    entries.add (parse_simple_path (rec, FileStatus.IGNORED));
                } else {
                    throw new GitError.PARSE ("Unknown status porcelain v2 record prefix: '%s'", rec);
                }
            }

            var branch = new BranchStatus (
                branch_oid,
                branch_head,
                branch_upstream,
                ahead,
                behind,
                stash_count
            );
            return new StatusSnapshot (branch, entries);
        }

        private static void parse_header (
            string rec,
            ref Oid? oid,
            ref string? head,
            ref string? upstream,
            ref int ahead,
            ref int behind,
            ref int stash_count
        ) throws GitError {
            if (rec.has_prefix ("# branch.oid ")) {
                string val = rec.substring ("# branch.oid ".length);
                if (val == "(initial)") {
                    oid = null;
                } else {
                    oid = ParserUtil.parse_oid_or_throw (val, "status branch.oid");
                }
            } else if (rec.has_prefix ("# branch.head ")) {
                string val = rec.substring ("# branch.head ".length);
                head = (val == "(detached)") ? null : val;
            } else if (rec.has_prefix ("# branch.upstream ")) {
                upstream = rec.substring ("# branch.upstream ".length);
            } else if (rec.has_prefix ("# branch.ab ")) {
                string val = rec.substring ("# branch.ab ".length);
                string[] parts = val.split (" ");
                if (parts.length != 2 || !parts[0].has_prefix ("+") || !parts[1].has_prefix ("-")) {
                    throw new GitError.PARSE ("Malformed branch.ab header: '%s'", rec);
                }
                ahead = ParserUtil.parse_int_or_throw (parts[0].substring (1), "status branch.ab ahead");
                behind = ParserUtil.parse_int_or_throw (parts[1].substring (1), "status branch.ab behind");
            } else if (rec.has_prefix ("# stash ")) {
                string val = rec.substring ("# stash ".length);
                stash_count = ParserUtil.parse_int_or_throw (val, "status stash count");
            }
            // Unknown '# ' headers are ignored by porcelain v2 specification for forward compatibility.
        }

        private static StatusEntry parse_ordinary (string rec) throws GitError {
            // 1 XY sub mH mI mW hH hI path (8 spaces before path)
            string[] parts = rec.split (" ", 9);
            if (parts.length != 9) {
                throw new GitError.PARSE ("Malformed ordinary status record: '%s'", rec);
            }
            FileStatus idx_st;
            FileStatus wt_st;
            parse_xy (parts[1], out idx_st, out wt_st);
            SubmoduleFlags? sub_flags;
            bool is_sub = parse_sub (parts[2], out sub_flags);

            GLib.Bytes? path_bytes;
            string path = PathUtil.decode_bytes (parts[8].data, out path_bytes);
            return new StatusEntry (
                path, null, idx_st, wt_st, ConflictKind.NONE, is_sub, -1, path_bytes, null, sub_flags
            );
        }

        private static StatusEntry parse_rename_or_copy (string rec, string orig_rec) throws GitError {
            // 2 XY sub mH mI mW hH hI Xscore path (9 spaces before path)
            string[] parts = rec.split (" ", 10);
            if (parts.length != 10) {
                throw new GitError.PARSE ("Malformed rename/copy status record: '%s'", rec);
            }
            FileStatus idx_st;
            FileStatus wt_st;
            parse_xy (parts[1], out idx_st, out wt_st);
            SubmoduleFlags? sub_flags;
            bool is_sub = parse_sub (parts[2], out sub_flags);

            string score_str = parts[8];
            if (score_str.length < 2 || (score_str[0] != 'R' && score_str[0] != 'C')) {
                throw new GitError.PARSE ("Malformed rename/copy score '%s'", score_str);
            }
            int similarity = ParserUtil.parse_int_or_throw (score_str.substring (1), "status rename score");

            GLib.Bytes? path_bytes;
            string path = PathUtil.decode_bytes (parts[9].data, out path_bytes);
            GLib.Bytes? orig_bytes;
            string orig_path = PathUtil.decode_bytes (orig_rec.data, out orig_bytes);

            return new StatusEntry (
                path, orig_path, idx_st, wt_st, ConflictKind.NONE, is_sub, similarity, path_bytes, orig_bytes, sub_flags
            );
        }

        private static StatusEntry parse_unmerged (string rec) throws GitError {
            // u XY sub m1 m2 m3 mW h1 h2 h3 path (10 spaces before path)
            string[] parts = rec.split (" ", 11);
            if (parts.length != 11) {
                throw new GitError.PARSE ("Malformed unmerged status record: '%s'", rec);
            }
            ConflictKind conflict = parse_conflict_xy (parts[1]);
            SubmoduleFlags? sub_flags;
            bool is_sub = parse_sub (parts[2], out sub_flags);

            GLib.Bytes? path_bytes;
            string path = PathUtil.decode_bytes (parts[10].data, out path_bytes);
            return new StatusEntry (
                path, null, FileStatus.UNMERGED, FileStatus.UNMERGED, conflict, is_sub, -1, path_bytes, null, sub_flags
            );
        }

        private static StatusEntry parse_simple_path (string rec, FileStatus wt_st) throws GitError {
            string raw_path = rec.substring (2);
            if (raw_path.length == 0) {
                throw new GitError.PARSE ("Empty path in status record: '%s'", rec);
            }
            GLib.Bytes? path_bytes;
            string path = PathUtil.decode_bytes (raw_path.data, out path_bytes);
            return new StatusEntry (
                path, null, FileStatus.UNMODIFIED, wt_st, ConflictKind.NONE, false, -1, path_bytes, null
            );
        }

        private static void parse_xy (string xy, out FileStatus idx_st, out FileStatus wt_st) throws GitError {
            if (xy.length != 2) {
                throw new GitError.PARSE ("Invalid XY status '%s'", xy);
            }
            idx_st = parse_status_char (xy[0]);
            wt_st = parse_status_char (xy[1]);
        }

        private static FileStatus parse_status_char (char c) throws GitError {
            switch (c) {
                case '.': return FileStatus.UNMODIFIED;
                case 'M': return FileStatus.MODIFIED;
                case 'T': return FileStatus.TYPE_CHANGED;
                case 'A': return FileStatus.ADDED;
                case 'D': return FileStatus.DELETED;
                case 'R': return FileStatus.RENAMED;
                case 'C': return FileStatus.COPIED;
                case 'U': return FileStatus.UNMERGED;
                default:
                    throw new GitError.PARSE ("Unknown status letter '%c'", c);
            }
        }

        private static ConflictKind parse_conflict_xy (string xy) throws GitError {
            switch (xy) {
                case "DD": return ConflictKind.BOTH_DELETED;
                case "AU": return ConflictKind.ADDED_BY_US;
                case "UD": return ConflictKind.DELETED_BY_THEM;
                case "UA": return ConflictKind.ADDED_BY_THEM;
                case "DU": return ConflictKind.DELETED_BY_US;
                case "AA": return ConflictKind.BOTH_ADDED;
                case "UU": return ConflictKind.BOTH_MODIFIED;
                default:
                    throw new GitError.PARSE ("Unknown unmerged XY code '%s'", xy);
            }
        }

        private static bool parse_sub (string sub, out SubmoduleFlags? flags) throws GitError {
            flags = null;
            if (sub.length != 4 || (sub[0] != 'N' && sub[0] != 'S')) {
                throw new GitError.PARSE ("Invalid submodule state '%s'", sub);
            }
            if (sub[0] == 'N') {
                return false;
            }
            bool new_commits = (sub[1] == 'C');
            bool modified = (sub[2] == 'M');
            bool untracked = (sub[3] == 'U');
            if ((sub[1] != '.' && !new_commits)
                || (sub[2] != '.' && !modified)
                || (sub[3] != '.' && !untracked)) {
                throw new GitError.PARSE ("Invalid submodule flags '%s'", sub);
            }
            flags = new SubmoduleFlags (new_commits, modified, untracked);
            return true;
        }
    }
}
