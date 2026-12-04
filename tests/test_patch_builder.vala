using NoGit.Core;
using NoGit.Git;

namespace NoGit.Tests {

    public class TestPatchBuilder : GLib.Object {

        private static string bytes_str (GLib.Bytes b) {
            unowned uint8[] data = b.get_data ();
            return (data.length == 0) ? "" : ((string) data).substring (0, data.length);
        }

        private static FileDiff parse_one (string diff_text) {
            Gee.List<FileDiff> list;
            try {
                list = DiffParser.parse (diff_text);
            } catch (GLib.Error e) {
                error ("DiffParser failed: %s", e.message);
            }
            assert (list.size == 1);
            return list.get (0);
        }

        private static Gee.List<FileDiff> must_parse_bytes (GLib.Bytes b) {
            try {
                return DiffParser.parse_bytes (b);
            } catch (GLib.Error e) {
                error ("DiffParser.parse_bytes failed: %s\n%s", e.message, bytes_str (b));
            }
        }

        private static GLib.Bytes must_build (FileDiff fd, Gee.Collection<LineRef> sel, PatchDirection dir) {
            try {
                return PatchBuilder.for_lines (fd, sel, dir);
            } catch (GLib.Error e) {
                error ("PatchBuilder.for_lines failed: %s", e.message);
            }
        }

        private static Gee.HashSet<LineRef> refs (int[] lines, int hunk = 0) {
            var set = LineRef.new_set ();
            foreach (int l in lines) {
                set.add (new LineRef (hunk, l));
            }
            return set;
        }

        private static void assert_valid_patch (GLib.Bytes patch) {
            var parsed = must_parse_bytes (patch);
            assert (parsed.size == 1);
            assert (parsed.get (0).hunks.size >= 1);
        }

        private static string full_context_diff (string path, string[] lines) {
            var sb = new StringBuilder ();
            sb.append ("diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n".printf (path, path, path, path));
            int oc = 0, nc = 0;
            foreach (unowned string l in lines) {
                if (l.has_prefix (" ") || l.has_prefix ("-")) oc++;
                if (l.has_prefix (" ") || l.has_prefix ("+")) nc++;
            }
            sb.append ("@@ -%d,%d +%d,%d @@\n".printf (oc > 0 ? 1 : 0, oc, nc > 0 ? 1 : 0, nc));
            foreach (unowned string l in lines) {
                sb.append (l).append_c ('\n');
            }
            return sb.str;
        }

        // 1. Single added line
        private static void test_single_added_line () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " line1", " line2", " line3", " line4", " line5",
                "+added_a", "+added_b",
                " line6", " line7", " line8", " line9", " line10"
            }));
            var patch = must_build (fd, refs ({ 5 }), PatchDirection.STAGE);
            assert_valid_patch (patch);
            string s = bytes_str (patch);
            assert ("@@ -3,6 +3,7 @@" in s);
            assert ("+added_a\n" in s);
            assert (!("+added_b" in s));
        }

        // 2. Single removed line -> other removed line becomes context in STAGE
        private static void test_single_removed_line () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " l1", " l2", " l3", " l4",
                "-rem1", "-rem2",
                " l5", " l6", " l7", " l8"
            }));
            var patch = must_build (fd, refs ({ 4 }), PatchDirection.STAGE);
            assert_valid_patch (patch);
            string s = bytes_str (patch);
            assert ("-rem1\n" in s);
            assert (" rem2\n" in s);
            assert ("@@ -2,7 +2,6 @@" in s);
        }

        // 3. Single line unstage -> unselected '-' dropped, unselected '+' becomes context
        private static void test_single_line_unstage () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " l1", " l2", " l3", " l4",
                "-rem1", "+add1", "+add2",
                " l5", " l6", " l7", " l8"
            }));
            var patch = must_build (fd, refs ({ 6 }), PatchDirection.UNSTAGE);
            assert_valid_patch (patch);
            string s = bytes_str (patch);
            assert (!("rem1" in s));
            assert (" add1\n" in s);
            assert ("+add2\n" in s);
            assert ("@@ -3,6 +3,7 @@" in s);
        }

        // 4. Single line revert -> same reverse transform rules
        private static void test_single_line_revert () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " l1", " l2", " l3", " l4",
                "-rem1", "-rem2", "+add1",
                " l5", " l6", " l7", " l8"
            }));
            var patch = must_build (fd, refs ({ 4 }), PatchDirection.REVERT);
            assert_valid_patch (patch);
            string s = bytes_str (patch);
            assert ("-rem1\n" in s);
            assert (!("rem2" in s));
            assert (" add1\n" in s);
        }

        // 5. Block at start of file (no leading context)
        private static void test_block_at_start () {
            var fd = parse_one (full_context_diff ("a.txt", {
                "-old1", "+new1",
                " l2", " l3", " l4", " l5", " l6"
            }));
            var patch = must_build (fd, refs ({ 0, 1 }), PatchDirection.STAGE);
            assert_valid_patch (patch);
            string s = bytes_str (patch);
            assert ("@@ -1,4 +1,4 @@" in s);
            assert (!(" l5" in s));
        }

        // 6. Block at end of file (no trailing context)
        private static void test_block_at_end () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " l1", " l2", " l3", " l4", " l5",
                "-old_end", "+new_end"
            }));
            var patch = must_build (fd, refs ({ 5, 6 }), PatchDirection.STAGE);
            assert_valid_patch (patch);
            string s = bytes_str (patch);
            assert ("@@ -3,4 +3,4 @@" in s);
            assert (!(" l2\n" in s));
        }

        // 7. Adjacent blocks separated by <= 6 context lines merge into one hunk
        private static void test_adjacent_blocks_merge () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " c1", " c2", " c3",
                "+a1",
                " c4", " c5", " c6", " c7", " c8", " c9",
                "+a2",
                " c10", " c11", " c12"
            }));
            var patch = must_build (fd, refs ({ 3, 10 }), PatchDirection.STAGE);
            var parsed = must_parse_bytes (patch);
            assert (parsed.get (0).hunks.size == 1);
            string s = bytes_str (patch);
            assert ("+a1\n" in s && "+a2\n" in s);
        }

        // 8. Distant blocks separated by > 6 context lines split into two hunks
        private static void test_distant_blocks_split () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " c1", " c2", " c3",
                "+a1",
                " c4", " c5", " c6", " c7", " c8", " c9", " c10", " c11",
                "-r2", "+a2",
                " c12", " c13", " c14"
            }));
            var patch = must_build (fd, refs ({ 3, 12, 13 }), PatchDirection.STAGE);
            var parsed = must_parse_bytes (patch);
            assert (parsed.get (0).hunks.size == 2);
            var h0 = parsed.get (0).hunks.get (0);
            var h1 = parsed.get (0).hunks.get (1);
            assert (h0.old_start == 1 && h0.old_count == 6 && h0.new_start == 1 && h0.new_count == 7);
            assert (h1.old_start == 9 && h1.old_count == 7 && h1.new_start == 10 && h1.new_count == 7);
        }

        // 9. Dropped lines between distant selected blocks do not drift second hunk starts
        private static void test_multi_hunk_cum_delta () {
            var fd = parse_one (full_context_diff ("a.txt", {
                "+a1",
                " c1", " c2", " c3", " c4",
                "+dropped_add1", "+dropped_add2",
                " c5", " c6", " c7", " c8", " c9",
                "+a2",
                " c10", " c11", " c12"
            }));
            var patch = must_build (fd, refs ({ 0, 12 }), PatchDirection.STAGE);
            var parsed = must_parse_bytes (patch);
            assert (parsed.get (0).hunks.size == 2);
            var h1 = parsed.get (0).hunks.get (1);
            assert (h1.old_start == 7);
            assert (h1.new_start == 8);
        }

        // 10. Added-only file partial stage -> new file mode + /dev/null
        private static void test_added_file_partial_stage () {
            var fd = parse_one (
                "diff --git a/new.txt b/new.txt\n"
                + "new file mode 100644\n"
                + "--- /dev/null\n"
                + "+++ b/new.txt\n"
                + "@@ -0,0 +1,3 @@\n"
                + "+one\n+two\n+three\n"
            );
            var patch = must_build (fd, refs ({ 0, 2 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert ("new file mode 100644\n" in s);
            assert ("--- /dev/null\n+++ b/new.txt\n" in s);
            assert ("@@ -0,0 +1,2 @@\n+one\n+three\n" in s);
        }

        // 11. Added-only file full unstage -> retains new file mode so --reverse deletes file
        private static void test_added_file_full_unstage () {
            var fd = parse_one (
                "diff --git a/new.txt b/new.txt\n"
                + "new file mode 100644\n"
                + "--- /dev/null\n"
                + "+++ b/new.txt\n"
                + "@@ -0,0 +1,2 @@\n"
                + "+one\n+two\n"
            );
            var patch = must_build (fd, refs ({ 0, 1 }), PatchDirection.UNSTAGE);
            string s = bytes_str (patch);
            assert ("new file mode 100644\n" in s);
            assert ("--- /dev/null\n+++ b/new.txt\n" in s);
        }

        // 12. Added-only file partial unstage -> ordinary modify patch (no new file mode)
        private static void test_added_file_partial_unstage () {
            var fd = parse_one (
                "diff --git a/new.txt b/new.txt\n"
                + "new file mode 100644\n"
                + "--- /dev/null\n"
                + "+++ b/new.txt\n"
                + "@@ -0,0 +1,3 @@\n"
                + "+one\n+two\n+three\n"
            );
            var patch = must_build (fd, refs ({ 1 }), PatchDirection.UNSTAGE);
            string s = bytes_str (patch);
            assert (!("new file mode" in s));
            assert ("--- a/new.txt\n+++ b/new.txt\n" in s);
            assert (" one\n+two\n three\n" in s);
            assert ("@@ -1,2 +1,3 @@" in s);
        }

        // 13. Removed-only file full stage -> deleted file mode + /dev/null
        private static void test_removed_file_full_stage () {
            var fd = parse_one (
                "diff --git a/old.txt b/old.txt\n"
                + "deleted file mode 100644\n"
                + "--- a/old.txt\n"
                + "+++ /dev/null\n"
                + "@@ -1,2 +0,0 @@\n"
                + "-one\n-two\n"
            );
            var patch = must_build (fd, refs ({ 0, 1 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert ("deleted file mode 100644\n" in s);
            assert ("--- a/old.txt\n+++ /dev/null\n@@ -1,2 +0,0 @@\n" in s);
        }

        // 14. Removed-only file partial stage -> regular modify patch
        private static void test_removed_file_partial_stage () {
            var fd = parse_one (
                "diff --git a/old.txt b/old.txt\n"
                + "deleted file mode 100644\n"
                + "--- a/old.txt\n"
                + "+++ /dev/null\n"
                + "@@ -1,3 +0,0 @@\n"
                + "-one\n-two\n-three\n"
            );
            var patch = must_build (fd, refs ({ 1 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert (!("deleted file mode" in s));
            assert ("--- a/old.txt\n+++ b/old.txt\n" in s);
            assert (" one\n-two\n three\n" in s);
            assert ("@@ -1,3 +1,2 @@" in s);
        }

        // 15. Removed-only file partial unstage -> retains deleted file mode so --reverse recreates selected lines
        private static void test_removed_file_partial_unstage () {
            var fd = parse_one (
                "diff --git a/old.txt b/old.txt\n"
                + "deleted file mode 100644\n"
                + "--- a/old.txt\n"
                + "+++ /dev/null\n"
                + "@@ -1,3 +0,0 @@\n"
                + "-one\n-two\n-three\n"
            );
            var patch = must_build (fd, refs ({ 0, 2 }), PatchDirection.UNSTAGE);
            string s = bytes_str (patch);
            assert ("deleted file mode 100644\n" in s);
            assert ("@@ -1,2 +0,0 @@\n-one\n-three\n" in s);
        }

        // 16. Partial modified pair (STAGE): select only '-' or only '+'
        private static void test_partial_modified_pair_stage () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " head", "-old_v", "+new_v", " tail"
            }));
            var del_only = bytes_str (must_build (fd, refs ({ 1 }), PatchDirection.STAGE));
            assert ("-old_v\n" in del_only && !("new_v" in del_only));
            var add_only = bytes_str (must_build (fd, refs ({ 2 }), PatchDirection.STAGE));
            assert (" old_v\n+new_v\n" in add_only);
        }

        // 17. Partial modified pair (REVERT): select only '-' or only '+'
        private static void test_partial_modified_pair_revert () {
            var fd = parse_one (full_context_diff ("a.txt", {
                " head", "-old_v", "+new_v", " tail"
            }));
            var add_only = bytes_str (must_build (fd, refs ({ 2 }), PatchDirection.REVERT));
            assert (!("old_v" in add_only) && ("+new_v\n" in add_only));
            var del_only = bytes_str (must_build (fd, refs ({ 1 }), PatchDirection.REVERT));
            assert ("-old_v\n new_v\n" in del_only);
        }

        // 18. No newline at end of file on both sides
        private static void test_no_newline_both_sides () {
            var fd = parse_one (
                "diff --git a/nn.txt b/nn.txt\n--- a/nn.txt\n+++ b/nn.txt\n"
                + "@@ -1,2 +1,2 @@\n"
                + " same\n"
                + "-old_no_nl\n"
                + "\\ No newline at end of file\n"
                + "+new_no_nl\n"
                + "\\ No newline at end of file\n"
            );
            var patch = must_build (fd, refs ({ 1, 3 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert ("-old_no_nl\n\\ No newline at end of file\n+new_no_nl\n\\ No newline at end of file\n" in s);
        }

        // 19. No newline marker dropped when its parent line is dropped
        private static void test_no_newline_dropped_with_line () {
            var fd = parse_one (
                "diff --git a/nn.txt b/nn.txt\n--- a/nn.txt\n+++ b/nn.txt\n"
                + "@@ -1,2 +1,4 @@\n"
                + "-top_old\n+top_new\n"
                + " middle\n"
                + "+tail_no_nl\n"
                + "\\ No newline at end of file\n"
            );
            var patch = must_build (fd, refs ({ 0, 1 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert (!("No newline" in s));
        }

        // 20. CRLF lines preserved verbatim
        private static void test_crlf_preserved () {
            var fd = parse_one (
                "diff --git a/crlf.txt b/crlf.txt\n--- a/crlf.txt\n+++ b/crlf.txt\n"
                + "@@ -1,2 +1,2 @@\n"
                + " same\r\n-old\r\n+new\r\n"
            );
            var patch = must_build (fd, refs ({ 1, 2 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert (" same\r\n-old\r\n+new\r\n" in s);
        }

        // 21. Tabs preserved verbatim
        private static void test_tabs_preserved () {
            var fd = parse_one (full_context_diff ("tab.txt", {
                " \tkeep", "-\told", "+\tnew"
            }));
            var patch = must_build (fd, refs ({ 1, 2 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert (" \tkeep\n-\told\n+\tnew\n" in s);
        }

        // 22. Empty tracked file becoming non-empty
        private static void test_empty_file_to_non_empty () {
            var fd = parse_one (
                "diff --git a/empty.txt b/empty.txt\n--- a/empty.txt\n+++ b/empty.txt\n"
                + "@@ -0,0 +1,2 @@\n+hello\n+world\n"
            );
            var patch = must_build (fd, refs ({ 0 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert ("--- a/empty.txt\n+++ b/empty.txt\n@@ -0,0 +1 @@\n+hello\n" in s);
        }

        // 23. Tracked file becoming empty
        private static void test_file_becoming_empty () {
            var fd = parse_one (
                "diff --git a/empty.txt b/empty.txt\n--- a/empty.txt\n+++ b/empty.txt\n"
                + "@@ -1,2 +0,0 @@\n-hello\n-world\n"
            );
            var patch = must_build (fd, refs ({ 0, 1 }), PatchDirection.STAGE);
            string s = bytes_str (patch);
            assert ("--- a/empty.txt\n+++ b/empty.txt\n@@ -1,2 +0,0 @@\n-hello\n-world\n" in s);
        }

        // 24. Non-UTF-8 content and path bytes preserved and C-quoted cleanly
        private static void test_non_utf8_content_and_path () {
            var raw = new ByteArray ();
            raw.append ("diff --git \"a/caf\\351.txt\" \"b/caf\\351.txt\"\n--- \"a/caf\\351.txt\"\n+++ \"b/caf\\351.txt\"\n@@ -1 +1 @@\n-old".data);
            raw.append ({ 0xe9, '\n' });
            raw.append ("+new".data);
            raw.append ({ 0xe9, '\n' });
            var parsed = must_parse_bytes (ByteArray.free_to_bytes ((owned) raw));
            var fd = parsed.get (0);
            var patch = must_build (fd, refs ({ 0, 1 }), PatchDirection.STAGE);
            unowned uint8[] out_data = patch.get_data ();
            bool found_e9 = false;
            for (int i = 0; i < out_data.length; i++) {
                if (out_data[i] == 0xe9) {
                    found_e9 = true;
                    break;
                }
            }
            assert (found_e9);
            var reparsed = must_parse_bytes (patch);
            assert (reparsed.get (0).new_path_bytes != null);
        }

        // 25. Refuses binary, rename with changes, submodule, and empty selection
        private static void test_refuses_unsupported_files_and_empty_selection () {
            var bin_fd = parse_one ("diff --git a/img.png b/img.png\nBinary files a/img.png and b/img.png differ\n");
            try {
                PatchBuilder.for_lines (bin_fd, refs ({ 0 }), PatchDirection.STAGE);
                assert_not_reached ();
            } catch (GLib.Error e) {
                assert ("Binary" in e.message);
            }

            var ren_fd = parse_one (
                "diff --git a/old.txt b/new.txt\nsimilarity index 80%\nrename from old.txt\nrename to new.txt\n"
                + "--- a/old.txt\n+++ b/new.txt\n@@ -1 +1 @@\n-a\n+b\n"
            );
            try {
                PatchBuilder.for_lines (ren_fd, refs ({ 0 }), PatchDirection.STAGE);
                assert_not_reached ();
            } catch (GLib.Error e) {
                assert ("Renamed" in e.message);
            }

            var sub_fd = parse_one (
                "diff --git a/sub b/sub\nindex 1111111..2222222 160000\n--- a/sub\n+++ b/sub\n@@ -1 +1 @@\n-Subproject commit 111\n+Subproject commit 222\n"
            );
            try {
                PatchBuilder.for_lines (sub_fd, refs ({ 0 }), PatchDirection.STAGE);
                assert_not_reached ();
            } catch (GLib.Error e) {
                assert ("Submodules" in e.message);
            }

            var normal = parse_one (full_context_diff ("a.txt", { " ctx", "-a", "+b" }));
            try {
                PatchBuilder.for_lines (normal, refs ({ 0 }), PatchDirection.STAGE);
                assert_not_reached ();
            } catch (GLib.Error e) {
                assert ("No changed lines" in e.message);
            }
        }

        public static int main (string[] args) {
            Test.init (ref args);

            Test.add_func ("/patch_builder/single_added_line", test_single_added_line);
            Test.add_func ("/patch_builder/single_removed_line", test_single_removed_line);
            Test.add_func ("/patch_builder/single_line_unstage", test_single_line_unstage);
            Test.add_func ("/patch_builder/single_line_revert", test_single_line_revert);
            Test.add_func ("/patch_builder/block_at_start", test_block_at_start);
            Test.add_func ("/patch_builder/block_at_end", test_block_at_end);
            Test.add_func ("/patch_builder/adjacent_blocks_merge", test_adjacent_blocks_merge);
            Test.add_func ("/patch_builder/distant_blocks_split", test_distant_blocks_split);
            Test.add_func ("/patch_builder/multi_hunk_cum_delta", test_multi_hunk_cum_delta);
            Test.add_func ("/patch_builder/added_file_partial_stage", test_added_file_partial_stage);
            Test.add_func ("/patch_builder/added_file_full_unstage", test_added_file_full_unstage);
            Test.add_func ("/patch_builder/added_file_partial_unstage", test_added_file_partial_unstage);
            Test.add_func ("/patch_builder/removed_file_full_stage", test_removed_file_full_stage);
            Test.add_func ("/patch_builder/removed_file_partial_stage", test_removed_file_partial_stage);
            Test.add_func ("/patch_builder/removed_file_partial_unstage", test_removed_file_partial_unstage);
            Test.add_func ("/patch_builder/partial_modified_pair_stage", test_partial_modified_pair_stage);
            Test.add_func ("/patch_builder/partial_modified_pair_revert", test_partial_modified_pair_revert);
            Test.add_func ("/patch_builder/no_newline_both_sides", test_no_newline_both_sides);
            Test.add_func ("/patch_builder/no_newline_dropped_with_line", test_no_newline_dropped_with_line);
            Test.add_func ("/patch_builder/crlf_preserved", test_crlf_preserved);
            Test.add_func ("/patch_builder/tabs_preserved", test_tabs_preserved);
            Test.add_func ("/patch_builder/empty_file_to_non_empty", test_empty_file_to_non_empty);
            Test.add_func ("/patch_builder/file_becoming_empty", test_file_becoming_empty);
            Test.add_func ("/patch_builder/non_utf8_content_and_path", test_non_utf8_content_and_path);
            Test.add_func ("/patch_builder/refuses_unsupported_and_empty", test_refuses_unsupported_files_and_empty_selection);

            return Test.run ();
        }
    }
}
