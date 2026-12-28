using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private static GLib.Bytes bytes_from_parts (string[] parts, uint8 sep = 0, bool trailing_sep = true) {
        var ba = new GLib.ByteArray ();
        for (int i = 0; i < parts.length; i++) {
            ba.append (parts[i].data);
            if (i + 1 < parts.length || trailing_sep) {
                ba.append ({ sep });
            }
        }
        return GLib.ByteArray.free_to_bytes ((owned) ba);
    }

    private static void test_repo_info_parser () {
        try {
            var info = RepoInfoParser.parse (
                "/repo/.git\n/repo/.git\nfalse\nsha1\n",
                File.new_for_path ("/repo")
            );
            assert (!info.is_bare);
            assert (!info.is_worktree);
            assert (info.object_format == "sha1");
            // Compared as files: Windows spells "/repo" as "\repo".
            assert (info.work_tree.equal (File.new_for_path ("/repo")));
            assert (info.git_dir.equal (File.new_for_path ("/repo/.git")));

            var wt_info = RepoInfoParser.parse (
                "/repo/.git/worktrees/wt1\n/repo/.git\nfalse\nsha256\n",
                File.new_for_path ("/wt1")
            );
            assert (wt_info.is_worktree);
            assert (wt_info.object_format == "sha256");

            var bare_info = RepoInfoParser.parse (
                "/bare.git\n/bare.git\ntrue\nsha1\n",
                null
            );
            assert (bare_info.is_bare);
            assert (bare_info.work_tree == null);

            string oid_hex = string.nfill (40, 'a');
            var h_branch = RepoInfoParser.parse_head ("refs/heads/feature/x\n", oid_hex + "\n");
            assert (!h_branch.detached && !h_branch.unborn);
            assert (h_branch.branch == "feature/x");
            assert (h_branch.oid.hex == oid_hex);

            var h_det = RepoInfoParser.parse_head (null, oid_hex + "\n");
            assert (h_det.detached && !h_det.unborn && h_det.branch == null);

            var h_unborn = RepoInfoParser.parse_head ("refs/heads/main\n", null);
            assert (!h_unborn.detached && h_unborn.unborn && h_unborn.branch == "main" && h_unborn.oid == null);
        } catch (GLib.Error e) {
            error ("RepoInfoParser failed: %s", e.message);
        }

        // Malformed
        try {
            RepoInfoParser.parse ("only_one_line\n", null);
            error ("Expected PARSE");
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }
    }

    private static void test_status_v2_parser () {
        string oid = string.nfill (40, '1');
        string h1 = string.nfill (40, '2');
        string h2 = string.nfill (40, '3');
        var ba = new GLib.ByteArray ();
        string[] recs = {
            "# branch.oid " + oid,
            "# branch.head main",
            "# branch.upstream origin/main",
            "# branch.ab +3 -1",
            "# stash 2",
            "1 M. N... 100644 100644 100644 " + h1 + " " + h2 + " src/file with spaces.vala",
            "2 R. N... 100644 100644 100644 " + h1 + " " + h2 + " R100 new/name.txt",
            "old/name.txt",
            "u UU N... 100644 100644 100644 100644 " + h1 + " " + h2 + " " + h1 + " README.md",
            "1 .M S... 160000 160000 160000 " + h1 + " " + h1 + " sub/mod",
            "? untracked.txt",
            "! ignored.log"
        };
        foreach (string r in recs) {
            ba.append (r.data);
            ba.append ({ 0 });
        }
        // Append a non-UTF8 path entry
        ba.append ("? caf".data);
        ba.append ({ 0xe9, 0 });

        try {
            var snap = StatusV2Parser.parse_bytes (GLib.ByteArray.free_to_bytes ((owned) ba));
            assert (snap.branch.oid.hex == oid);
            assert (snap.branch.head == "main");
            assert (snap.branch.upstream == "origin/main");
            assert (snap.branch.ahead == 3);
            assert (snap.branch.behind == 1);
            assert (snap.branch.stash_count == 2);
            assert (snap.entries.size == 7);

            var e0 = snap.entries.get (0);
            assert (e0.path == "src/file with spaces.vala");
            assert (e0.index_status == FileStatus.MODIFIED);
            assert (e0.worktree_status == FileStatus.UNMODIFIED);
            assert (e0.staged && !e0.unstaged);

            var e1 = snap.entries.get (1);
            assert (e1.index_status == FileStatus.RENAMED);
            assert (e1.path == "new/name.txt");
            assert (e1.orig_path == "old/name.txt");
            assert (e1.similarity == 100);

            var e2 = snap.entries.get (2);
            assert (e2.conflict == ConflictKind.BOTH_MODIFIED);
            assert (e2.index_status == FileStatus.UNMERGED);
            assert (!e2.staged && e2.unstaged);

            var e3 = snap.entries.get (3);
            assert (e3.is_submodule);

            var e4 = snap.entries.get (4);
            assert (e4.worktree_status == FileStatus.UNTRACKED && e4.unstaged);

            var e5 = snap.entries.get (5);
            assert (e5.worktree_status == FileStatus.IGNORED && !e5.unstaged);

            var e6 = snap.entries.get (6);
            assert (e6.path_bytes != null);
            assert (e6.path.validate ());
        } catch (GLib.Error e) {
            error ("StatusV2Parser failed: %s", e.message);
        }

        // Malformed rename missing origPath
        try {
            StatusV2Parser.parse_records ({ "2 R. N... 100644 100644 100644 " + h1 + " " + h2 + " R100 new.txt" });
            error ("Expected PARSE");
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }
    }

    private static void append_nul_line (GLib.ByteArray ba, string[] fields) {
        for (int j = 0; j < fields.length; j++) {
            ba.append (fields[j].data);
            if (j + 1 < fields.length) {
                ba.append ({ 0 });
            }
        }
        ba.append ({ (uint8) '\n' });
    }

    private static void test_refs_parser () {
        string c1 = string.nfill (40, 'a');
        string t1 = string.nfill (40, 'b');
        string c2 = string.nfill (40, 'c');

        var ba = new GLib.ByteArray ();
        append_nul_line (ba, { "refs/heads/main", c1, "commit", "", "refs/remotes/origin/main", "ahead 2, behind 1", "*", "" });
        append_nul_line (ba, { "refs/remotes/origin/main", c2, "commit", "", "", "", " ", "" });
        append_nul_line (ba, { "refs/remotes/origin/HEAD", c2, "commit", "", "", "", " ", "refs/remotes/origin/main" });
        append_nul_line (ba, { "refs/tags/v1.0", t1, "tag", c1, "", "", " ", "" });
        append_nul_line (ba, { "refs/heads/old", c1, "commit", "", "refs/remotes/origin/old", "gone", " ", "" });
        append_nul_line (ba, { "refs/notes/commits", c1, "commit", "", "", "", " ", "" });

        try {
            var refs = RefsParser.parse_bytes (GLib.ByteArray.free_to_bytes ((owned) ba));
            assert (refs.size == 6);
            assert (refs.get (0).kind == RefKind.LOCAL_BRANCH);
            assert (refs.get (0).short_name == "main");
            assert (refs.get (0).is_head);
            assert (refs.get (0).upstream.ahead == 2);
            assert (refs.get (0).upstream.behind == 1);
            assert (!refs.get (0).upstream.gone);

            assert (refs.get (1).kind == RefKind.REMOTE_BRANCH);
            assert (refs.get (1).remote_name == "origin");
            assert (refs.get (1).short_name == "origin/main");

            assert (refs.get (2).symref_target == "refs/remotes/origin/main");

            assert (refs.get (3).kind == RefKind.TAG);
            assert (refs.get (3).target.hex == t1);
            assert (refs.get (3).peeled.hex == c1);

            assert (refs.get (4).upstream.gone);
            assert (refs.get (5).kind == RefKind.NOTE);
        } catch (GLib.Error e) {
            error ("RefsParser failed: %s", e.message);
        }

        // Malformed field count
        try {
            RefsParser.parse_bytes (new GLib.Bytes ("refs/heads/main\0abc\n".data));
            error ("Expected PARSE");
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }
    }

    private static void test_config_stash_reflog_conflicts () {
        try {
            // Config
            var cfg_bytes = bytes_from_parts ({
                "global", "file:/home/u/.gitconfig", "user.name\nAlice",
                "local", "file:.git/config", "core.bare\nfalse",
                "local", "file:.git/config", "flag.only"
            });
            var cfg = ConfigParser.parse_bytes (cfg_bytes);
            assert (cfg.entries.size == 3);
            assert (cfg.entries.get (0).scope == ConfigScope.GLOBAL);
            assert (cfg.get_string ("user.name") == "Alice");
            assert (cfg.get_bool ("core.bare", true) == false);
            assert (cfg.get_bool ("flag.only", false) == true);

            // Stash
            string s1 = string.nfill (40, '1');
            string s2 = string.nfill (40, '2');
            var stash_bytes = bytes_from_parts ({
                "stash@{0}", s1, "WIP on main: wip", "1700000100",
                "stash@{1}", s2, "On main: saved", "1700000000"
            });
            var stashes = StashParser.parse_bytes (stash_bytes);
            assert (stashes.size == 2);
            assert (stashes.get (0).index == 0 && stashes.get (0).oid.hex == s1);
            assert (stashes.get (1).index == 1 && stashes.get (1).message == "On main: saved");

            // Reflog
            var reflog_bytes = bytes_from_parts ({
                s1, "HEAD@{0}", "commit: second", "Alice", "a@b.c", "1700000200",
                s2, "HEAD@{1}", "commit (initial): first", "Alice", "a@b.c", "1700000100"
            });
            var reflog = ReflogParser.parse_bytes (reflog_bytes);
            assert (reflog.size == 2);
            assert (reflog.get (0).new_oid.hex == s1);
            assert (reflog.get (0).old_oid.hex == s2);
            assert (reflog.get (1).new_oid.hex == s2);
            assert (reflog.get (1).old_oid == null);

            // Conflicts
            var conf_bytes = bytes_from_parts ({
                "100644 " + s1 + " 1\tREADME.md",
                "100644 " + s2 + " 2\tREADME.md",
                "100644 " + s1 + " 3\tREADME.md"
            });
            var conflicts = ConflictParser.parse_bytes (conf_bytes);
            assert (conflicts.entries.size == 1);
            var ce = conflicts.entries.get (0);
            assert (ce.path == "README.md");
            assert (ce.base_entry.oid.hex == s1);
            assert (ce.ours.oid.hex == s2);
            assert (ce.theirs.oid.hex == s1);
        } catch (GLib.Error e) {
            error ("Config/Stash/Reflog/Conflict parser failed: %s", e.message);
        }

        // Malformed config
        try {
            ConfigParser.parse_records ({ "local", "file:.git/config" });
            error ("Expected PARSE");
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }
    }

    private class TestCommitCollector : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> all = new Gee.ArrayList<Commit> ();
        public int calls = 0;

        public void commits (Gee.List<Commit> batch) {
            calls++;
            all.add_all (batch);
        }
    }

    private static void test_log_and_diff_tree_parsers () {
        string c1 = string.nfill (40, 'a');
        string c2 = string.nfill (40, 'b');
        string c3 = string.nfill (40, 'c');

        try {
            string[] tokens = {
                c1, c2 + " " + c3, "Alice", "alice@example.com", "1700000100", "2023-11-14T22:15:00+02:00",
                "Bob", "bob@example.com", "1700000200", "Merge topic",
                c2, "", "Alice", "alice@example.com", "1700000000", "2023-11-14T22:13:20+00:00",
                "Alice", "alice@example.com", "1700000000", "Initial commit"
            };
            var commits = LogParser.parse_records (tokens);
            assert (commits.size == 2);
            assert (commits.get (0).is_merge);
            assert (commits.get (0).parents.size == 2);
            assert (commits.get (0).author.when.get_utc_offset () == 2 * GLib.TimeSpan.HOUR);
            assert (!commits.get (1).is_merge);
            assert (commits.get (1).parents.size == 0);

            // StreamAdapter across split batch boundaries (7 + 13 tokens)
            var collector = new TestCommitCollector ();
            var adapter = new LogParser.StreamAdapter (collector);
            adapter.records (tokens[0:7]);
            assert (collector.all.size == 0);
            adapter.records (tokens[7:20]);
            adapter.finish ();
            assert (collector.all.size == 2);

            // Show header
            var show_bytes = bytes_from_parts ({
                c1, c2, "Alice", "alice@example.com", "1700000100", "2023-11-14T22:15:00+02:00",
                "Alice", "alice@example.com", "1700000100", "Subject line",
                "Subject line\n\nBody paragraph 1.\n"
            });
            Commit show_c;
            string msg;
            string body;
            LogParser.parse_show_header (show_bytes, out show_c, out msg, out body);
            assert (show_c.oid.hex == c1);
            assert (msg == "Subject line\n\nBody paragraph 1.\n");
            assert (body == "Body paragraph 1.");

            // DiffTree raw + numstat
            var dt_bytes = bytes_from_parts ({
                ":100644 100644 " + c1 + " " + c2 + " R095", "old/a.txt", "new/a.txt",
                ":000000 100644 " + string.nfill (40, '0') + " " + c3 + " A", "img.png",
                "12\t3\t", "old/a.txt", "new/a.txt",
                "-\t-\timg.png"
            });
            var changes = DiffTreeParser.parse_bytes (dt_bytes);
            assert (changes.size == 2);
            assert (changes.get (0).kind == ChangeKind.RENAMED);
            assert (changes.get (0).similarity == 95);
            assert (changes.get (0).old_path == "old/a.txt");
            assert (changes.get (0).path == "new/a.txt");
            assert (changes.get (0).additions == 12 && changes.get (0).deletions == 3);
            assert (changes.get (1).kind == ChangeKind.ADDED);
            assert (changes.get (1).binary);
            assert (changes.get (1).additions == -1 && changes.get (1).deletions == -1);
        } catch (GLib.Error e) {
            error ("Log/DiffTree parser failed: %s", e.message);
        }

        // Incomplete stream fails on finish()
        try {
            var collector = new TestCommitCollector ();
            var adapter = new LogParser.StreamAdapter (collector);
            adapter.records ({ c1, "", "Alice" });
            adapter.finish ();
            error ("Expected PARSE");
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }
    }

    private static GLib.Bytes bytes_of (string text_with_latin1_marker) {
        // '~' in the input stands for the Latin-1 byte 0xE9 (invalid as UTF-8).
        var arr = new GLib.ByteArray ();
        for (int i = 0; i < text_with_latin1_marker.length; i++) {
            uint8 c = (uint8) text_with_latin1_marker[i];
            arr.append ({ c == '~' ? (uint8) 0xe9 : c });
        }
        return GLib.ByteArray.free_to_bytes ((owned) arr);
    }

    /* Regression: diff/blame used to be parsed from text with invalid bytes replaced. */
    private static void test_diff_and_blame_raw_bytes () {
        try {
            var diffs = DiffParser.parse_bytes (bytes_of (
                "diff --git a/caf~.txt b/caf~.txt\n" +
                "index 1111111..2222222 100644\n" +
                "--- a/caf~.txt\n" +
                "+++ b/caf~.txt\n" +
                "@@ -1 +1 @@ ctx caf~\n" +
                "-plain\n" +
                "+caf~ au lait\n"
            ));
            assert (diffs.size == 1);
            var fd = diffs.get (0);
            assert (fd.new_path.validate () && fd.new_path_bytes != null);
            unowned uint8[] pb = fd.new_path_bytes.get_data ();
            assert (pb.length == 8 && pb[3] == 0xe9);
            assert (fd.old_path_bytes != null);
            assert (fd.hunks.get (0).header.validate ());
            var removed = fd.hunks.get (0).lines.get (0);
            var added = fd.hunks.get (0).lines.get (1);
            assert (removed.text == "plain" && removed.text_bytes == null);
            assert (added.text.validate () && added.text_bytes != null);
            unowned uint8[] tb = added.text_bytes.get_data ();
            assert (tb.length == 12 && tb[3] == 0xe9);
            assert (!fd.truncated);

            // Truncated output: the incomplete last line is dropped, the last file is marked.
            var cut = DiffParser.parse_bytes (bytes_of (
                "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b\n" +
                "diff --git a/b.txt b/b.txt\n--- a/b.txt\n+++ b/b.txt\n@@ -1,2 +1,2 @@\n-x\n+partial-li"
            ), true);
            assert (cut.size == 2);
            assert (!cut.get (0).truncated && cut.get (1).truncated);
            assert (cut.get (1).hunks.get (0).lines.size == 1);

            var blame = BlameParser.parse_bytes (bytes_of (
                "%s 1 1 1\n".printf (string.nfill (40, 'a')) +
                "author Jos~\nauthor-mail <j@x>\nauthor-time 1700000000\nauthor-tz +0100\n" +
                "committer Jos~\ncommitter-mail <j@x>\ncommitter-time 1700000000\ncommitter-tz +0100\n" +
                "summary Caf~ fix\nfilename caf~.txt\n\tline caf~\n"
            ));
            assert (blame.lines.size == 1 && blame.lines.get (0).validate ());
            var bc = blame.hunks.get (0).commit;
            assert (bc.author.name.validate () && bc.summary.validate ());
            assert (blame.hunks.get (0).orig_path.validate ());
        } catch (GLib.Error e) {
            error ("raw byte parsing failed: %s", e.message);
        }
    }

    private static void test_diff_and_blame_parsers () {
        string sample_diff =
            "diff --git \"a/tab\\there.txt\" \"b/tab\\there.txt\"\n" +
            "old mode 100644\n" +
            "new mode 100755\n" +
            "index 1111111..2222222\n" +
            "--- \"a/tab\\there.txt\"\n" +
            "+++ \"b/tab\\there.txt\"\n" +
            "@@ -1 +1,2 @@ header\n" +
            "-old\r\n" +
            "\\ No newline at end of file\n" +
            "+new\r\n" +
            "+second\n" +
            "diff --git a/bin.png b/bin.png\n" +
            "new file mode 100644\n" +
            "Binary files /dev/null and b/bin.png differ\n" +
            "diff --git a/old_name.txt b/new_name.txt\n" +
            "similarity index 100%\n" +
            "rename from old_name.txt\n" +
            "rename to new_name.txt\n";

        try {
            var diffs = DiffParser.parse (sample_diff);
            assert (diffs.size == 3);

            var d0 = diffs.get (0);
            assert (d0.old_path == "tab\there.txt");
            assert (d0.new_path == "tab\there.txt");
            assert (d0.old_mode == "100644");
            assert (d0.new_mode == "100755");
            assert (d0.hunks.size == 1);
            var h0 = d0.hunks.get (0);
            assert (h0.old_start == 1 && h0.old_count == 1);
            assert (h0.new_start == 1 && h0.new_count == 2);
            assert (h0.header == "header");
            assert (h0.lines.size == 4);
            assert (h0.lines.get (0).kind == DiffLineKind.REMOVED);
            assert (h0.lines.get (0).text == "old\r");
            assert (h0.lines.get (1).kind == DiffLineKind.NO_NEWLINE_MARKER);
            assert (h0.lines.get (2).kind == DiffLineKind.ADDED);
            assert (h0.lines.get (2).text == "new\r");

            var d1 = diffs.get (1);
            assert (d1.binary);
            assert (d1.kind == ChangeKind.ADDED);

            var d2 = diffs.get (2);
            assert (d2.kind == ChangeKind.RENAMED);
            assert (d2.similarity == 100);
            assert (d2.old_path == "old_name.txt");
            assert (d2.new_path == "new_name.txt");
        } catch (GLib.Error e) {
            error ("DiffParser failed: %s", e.message);
        }

        // Malformed diff
        try {
            DiffParser.parse ("diff --git a/a b/a\n@@ bad hunk @@\n");
            error ("Expected PARSE");
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }

        // Blame porcelain
        string b1 = string.nfill (40, 'a');
        string b2 = string.nfill (40, 'b');
        string sample_blame =
            b1 + " 1 1 2\n" +
            "author Alice\n" +
            "author-mail <alice@example.com>\n" +
            "author-time 1700000100\n" +
            "author-tz +0100\n" +
            "committer Alice\n" +
            "committer-mail <alice@example.com>\n" +
            "committer-time 1700000100\n" +
            "committer-tz +0100\n" +
            "summary Initial\n" +
            "boundary\n" +
            "filename file.txt\n" +
            "\tline one\n" +
            b1 + " 2 2\n" +
            "\tline two\n" +
            b2 + " 5 3 1\n" +
            "author Bob\n" +
            "author-mail <bob@example.com>\n" +
            "author-time 1700000200\n" +
            "author-tz -0500\n" +
            "committer Bob\n" +
            "committer-mail <bob@example.com>\n" +
            "committer-time 1700000200\n" +
            "committer-tz -0500\n" +
            "summary Move block\n" +
            "previous " + b1 + " other.txt\n" +
            "filename file.txt\n" +
            "\tline three\n";

        try {
            var blame = BlameParser.parse (sample_blame);
            assert (blame.lines.size == 3);
            assert (blame.lines.get (0) == "line one");
            assert (blame.lines.get (2) == "line three");
            assert (blame.hunks.size == 2);
            assert (blame.hunks.get (0).line_count == 2);
            assert (blame.hunks.get (0).commit.boundary);
            assert (blame.hunks.get (0).commit.author.email == "alice@example.com");
            assert (blame.hunks.get (1).commit.previous_path == "other.txt");
            assert (blame.hunks.get (1).commit.previous_oid.hex == b1);
        } catch (GLib.Error e) {
            error ("BlameParser failed: %s", e.message);
        }

        // Malformed blame
        try {
            BlameParser.parse ("not-an-oid 1 1\n");
            error ("Expected PARSE");
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }
    }

    private static void test_progress_and_push_parsers () {
        // Fetch progress weighting: receiving 0..80%, resolving 80..100%, remote: lines
        var fetch_p = new ProgressParser (ProgressOpKind.FETCH);
        var u1 = fetch_p.parse_line ("remote: Counting objects:  50% (5/10)");
        assert (u1 != null && !u1.is_server_message && u1.phase == "Remote: Counting objects" && u1.fraction < 0.0);
        var u_srv = fetch_p.parse_line ("remote: Create a merge request for feature/x");
        assert (u_srv != null && u_srv.is_server_message && u_srv.server_message == "Create a merge request for feature/x");
        var u2 = fetch_p.parse_line ("Receiving objects:  50% (50/100), 1.2 MiB | 2.1 MiB/s");
        assert (u2 != null && u2.phase == "Receiving objects" && Math.fabs (u2.fraction - 0.4) < 0.001);
        assert ("(50/100)" in u2.detail && "2.1 MiB/s" in u2.detail);
        var u3 = fetch_p.parse_line ("Resolving deltas:  50% (10/20)");
        assert (u3 != null && u3.phase == "Resolving deltas" && Math.fabs (u3.fraction - 0.9) < 0.001);
        assert (fetch_p.parse_line ("remote: Total 10 (delta 2), reused 0") == null);
        assert (fetch_p.parse_line ("From file:///tmp/bare") == null);

        // Clone progress weighting: receiving 0..70%, resolving 70..85%, updating 85..100%
        var clone_p = new ProgressParser (ProgressOpKind.CLONE);
        var c1 = clone_p.parse_line ("Cloning into '/tmp/w'...");
        assert (c1 != null && c1.phase == "Cloning");
        var c2 = clone_p.parse_line ("Receiving objects: 100% (10/10), done.");
        assert (c2 != null && Math.fabs (c2.fraction - 0.7) < 0.001);
        var c3 = clone_p.parse_line ("Updating files:  50% (5/10)");
        assert (c3 != null && Math.fabs (c3.fraction - 0.925) < 0.001);

        // Push progress weighting
        var push_p = new ProgressParser (ProgressOpKind.PUSH);
        var p1 = push_p.parse_line ("Counting objects: 100% (5/5), done.");
        assert (p1 != null && Math.fabs (p1.fraction - 0.1) < 0.001);
        var p2 = push_p.parse_line ("Writing objects:  50% (2/4), 1.0 KiB | 1.0 KiB/s");
        assert (p2 != null && Math.fabs (p2.fraction - 0.65) < 0.001);

        // Rebase progress
        var rb_p = new ProgressParser (ProgressOpKind.REBASE);
        var r1 = rb_p.parse_line ("Rebasing (123/500)");
        assert (r1 != null && r1.phase == "Rebasing" && r1.detail == "123/500");
        assert (Math.fabs (r1.fraction - (123.0 / 500.0)) < 0.001);
        var r2 = rb_p.parse_line ("Rebasing (500/500)");
        assert (r2 != null && Math.fabs (r2.fraction - 1.0) < 0.001);

        // Push porcelain parser
        string porcelain =
            "To /tmp/bare.git\n" +
            "*\tHEAD:refs/heads/feat\t[new branch]\n" +
            " \trefs/heads/main:refs/heads/main\tabc1234..def5678\n" +
            "+\trefs/heads/force:refs/heads/force\tabc1234...9999999\n" +
            "-\t:refs/heads/old\t[deleted]\n" +
            "=\trefs/heads/same:refs/heads/same\t[up to date]\n" +
            "!\tHEAD:refs/heads/rej\t[rejected] (fetch first)\n" +
            "!\t:refs/heads/prot\t[remote rejected] (protected branch)\n" +
            "Done\n";
        var srv_msgs = new Gee.ArrayList<string> ();
        srv_msgs.add ("MR link");
        var pr = PushParser.parse (porcelain, srv_msgs);
        assert (pr.refs.size == 7);
        assert (pr.refs.get (0).flag == PushRefFlag.NEW && pr.refs.get (0).dst == "refs/heads/feat");
        assert (pr.refs.get (1).flag == PushRefFlag.FAST_FORWARD);
        assert (pr.refs.get (2).flag == PushRefFlag.FORCED);
        assert (pr.refs.get (3).flag == PushRefFlag.DELETED);
        assert (pr.refs.get (4).flag == PushRefFlag.UP_TO_DATE);
        assert (pr.refs.get (5).flag == PushRefFlag.REJECTED && pr.refs.get (5).is_non_ff);
        assert (pr.refs.get (6).flag == PushRefFlag.REJECTED && pr.refs.get (6).is_remote_rejected);
        assert (pr.refs.get (6).reason == "protected branch");
        assert (pr.has_rejected ());
        assert (pr.server_messages.size == 1);
    }

    private static void test_conflict_region_parser () {
        // 1. merge style
        string m = "top\n<<<<<<< HEAD\nours line\n=======\ntheirs line\n>>>>>>> topic\nbottom\n";
        var p_m = ConflictRegionParser.parse_bytes (new GLib.Bytes (m.data), 7);
        assert (!p_m.malformed);
        assert (p_m.conflict_count == 1);
        assert (p_m.line_ending == "\n" && p_m.trailing_newline);
        assert (p_m.segments.size == 3);
        var seg_m = p_m.segments.get (1);
        assert (seg_m.kind == ConflictSegmentKind.CONFLICT);
        assert (seg_m.current_label == "HEAD" && seg_m.incoming_label == "topic");
        assert (seg_m.current_lines.size == 1 && seg_m.current_lines.get (0) == "ours line");
        assert (seg_m.base_lines == null);
        assert (seg_m.incoming_lines.size == 1 && seg_m.incoming_lines.get (0) == "theirs line");

        // 2. diff3 + zdiff3 + CRLF + missing final newline
        string d3 = "a\r\n<<<<<<< ours\r\no1\r\no2\r\n||||||| base\r\nb1\r\n=======\r\nt1\r\n>>>>>>> theirs";
        var p_d3 = ConflictRegionParser.parse_bytes (new GLib.Bytes (d3.data), 7);
        assert (!p_d3.malformed && p_d3.line_ending == "\r\n" && !p_d3.trailing_newline);
        assert (p_d3.conflict_count == 1);
        var seg_d3 = p_d3.segments.get (1);
        assert (seg_d3.base_lines != null && seg_d3.base_lines.size == 1 && seg_d3.base_lines.get (0) == "b1");

        // 3. marker size 9 + nested-looking text inside region
        string s9 = "<<<<<<<<< HEAD\n  <<<<<<<<< indented\n=======\n========\n=========\ninc line\n>>>>>>>>> topic\n";
        var p_s9 = ConflictRegionParser.parse_bytes (new GLib.Bytes (s9.data), 9);
        assert (!p_s9.malformed && p_s9.conflict_count == 1);
        var seg_s9 = p_s9.segments.get (0);
        assert (seg_s9.current_lines.size == 3 && seg_s9.current_lines.get (1) == "=======" && seg_s9.current_lines.get (2) == "========");
        assert (seg_s9.incoming_lines.size == 1 && seg_s9.incoming_lines.get (0) == "inc line");

        // 4. malformed markers (unclosed and stray =======)
        string bad1 = "<<<<<<< HEAD\no1\n=======\nt1\n";
        assert (ConflictRegionParser.parse_bytes (new GLib.Bytes (bad1.data), 7).malformed);
        string bad2 = "line\n=======\nother\n";
        assert (ConflictRegionParser.parse_bytes (new GLib.Bytes (bad2.data), 7).malformed);

        // 5. binary check
        uint8[] bin = { 'a', 'b', 0x00, 'c' };
        assert (ConflictRegionParser.is_binary_bytes (new GLib.Bytes (bin)));
        assert (!ConflictRegionParser.is_binary_bytes (new GLib.Bytes ("plain utf8".data)));

        // 6. 10 000 line file
        var big = new GLib.StringBuilder ();
        for (int i = 0; i < 10000; i++) {
            if (i % 100 == 50) {
                big.append ("<<<<<<< H\no\n=======\nt\n>>>>>>> T\n");
            } else {
                big.append_printf ("line %d\n", i);
            }
        }
        var p_big = ConflictRegionParser.parse_bytes (new GLib.Bytes (big.str.data), 7);
        assert (!p_big.malformed && p_big.conflict_count == 100);

        // 7. Non-UTF-8 bytes -> valid_utf8 == false
        uint8[] non_utf8 = { 't', 'o', 'p', '\n', 0xFF, 0xFE, '\n' };
        var p_nu = ConflictRegionParser.parse_bytes (new GLib.Bytes (non_utf8), 7);
        assert (!p_nu.valid_utf8);

        // 8. Mixed EOLs -> prefers common NORMAL lines' EOL and flags has_mixed_line_endings
        string mixed = "top\nline2\n<<<<<<< H\r\no1\r\no2\r\no3\r\n=======\r\ni1\r\ni2\r\ni3\r\n>>>>>>> T\r\nend\n";
        var p_mix = ConflictRegionParser.parse_bytes (new GLib.Bytes (mixed.data), 7);
        assert (p_mix.valid_utf8 && !p_mix.malformed);
        assert (p_mix.has_mixed_line_endings);
        assert (p_mix.line_ending == "\n");
    }

    private static void test_repo_info_sequencer_and_squash_state () {
        // 1. SQUASH_MSG + has_staged without AUTO_MERGE (git < 2.42) -> SQUASH_MERGING
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-parser-rev-XXXXXX");
            string git_d = GLib.Path.build_filename (tmp, ".git");
            GLib.DirUtils.create_with_parents (git_d, 0700);
            GLib.FileUtils.set_contents (GLib.Path.build_filename (git_d, "SQUASH_MSG"), "Squashed commit of topic\n");
            var staged_snap = StatusV2Parser.parse_bytes (bytes_from_parts ({
                "1 M. N... 100644 100644 100644 " + string.nfill (40, 'a') + " " + string.nfill (40, 'b') + " f.txt"
            }));
            var op_sq = RepoInfoParser.detect_operation (GLib.File.new_for_path (git_d), staged_snap);
            assert (op_sq.kind == RepoState.SQUASH_MERGING);
            assert (op_sq.can_abort && op_sq.needs_commit);

            // 2. Terminal sequencer (no nogit-sequencer-total): unknown done -> step=0/total=0;
            //    with exact seq_done_count -> exact step & total
            string seq_d = GLib.Path.build_filename (git_d, "sequencer");
            GLib.DirUtils.create_with_parents (seq_d, 0700);
            GLib.FileUtils.set_contents (GLib.Path.build_filename (git_d, "CHERRY_PICK_HEAD"),
                string.nfill (40, 'c') + "\n");
            GLib.FileUtils.set_contents (GLib.Path.build_filename (seq_d, "todo"),
                "pick " + string.nfill (40, 'd') + " Second\npick " + string.nfill (40, 'e') + " Third\n");
            var gd_file = GLib.File.new_for_path (git_d);
            var op_unk = RepoInfoParser.detect_operation (gd_file, null, -1);
            assert (op_unk.kind == RepoState.CHERRY_PICKING && op_unk.step == 0 && op_unk.total == 0);
            var op_known = RepoInfoParser.detect_operation (gd_file, null, 1);
            assert (op_known.kind == RepoState.CHERRY_PICKING && op_known.step == 2 && op_known.total == 3);
            GLib.FileUtils.unlink (GLib.Path.build_filename (git_d, "CHERRY_PICK_HEAD"));
            GLib.FileUtils.set_contents (GLib.Path.build_filename (seq_d, "todo"),
                "pick " + string.nfill (40, 'c') + " First\npick " + string.nfill (40, 'd')
                + " Second\npick " + string.nfill (40, 'e') + " Third\n");
            var op_commit_wait = RepoInfoParser.detect_operation (gd_file, null, 1);
            assert (op_commit_wait.kind == RepoState.CHERRY_PICKING
                && op_commit_wait.stop_reason == OperationStopReason.COMMITTED_AWAITING_CONTINUE
                && op_commit_wait.step == 1 && op_commit_wait.total == 3);
        } catch (GLib.Error e) {
            error ("Unexpected error in sequencer/squash parser test: %s", e.message);
        } finally {
            if (tmp != null) {
                try {
                    GLib.Process.spawn_command_line_sync ("rm -rf " + GLib.Shell.quote (tmp));
                } catch (GLib.Error e) {}
            }
        }
    }

    private static void test_worktree_admin_ids () {
        string tmp = "";
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-wt-admin-XXXXXX");
            string admin = Path.build_filename (tmp, "common", "worktrees");
            GLib.DirUtils.create_with_parents (Path.build_filename (admin, "wt1"), 0755);
            GLib.DirUtils.create_with_parents (Path.build_filename (admin, "wt22"), 0755);
            GLib.DirUtils.create_with_parents (Path.build_filename (admin, "empty"), 0755);
            // absolute gitdir, as git writes by default
            GLib.FileUtils.set_contents (Path.build_filename (admin, "wt1", "gitdir"), "/repo/wt1/.git\n");
            // relative gitdir (worktree.useRelativePaths): ../../../wt2/.git from common/worktrees/wt22
            GLib.FileUtils.set_contents (Path.build_filename (admin, "wt22", "gitdir"), "../../../wt2/.git\n");
            GLib.FileUtils.set_contents (Path.build_filename (admin, "stray-file"), "x");

            var ids = WorktreeParser.admin_ids_from (GLib.File.new_for_path (Path.build_filename (tmp, "common")));
            string wt2 = Path.build_filename (tmp, "wt2");
            assert (ids.size == 2);
            assert (ids.get ("/repo/wt1") == "wt1");
            assert (ids.get (wt2) == "wt22");

            var ba = new GLib.ByteArray ();
            string[] tokens = {
                "worktree /repo", "HEAD 1111111111111111111111111111111111111111", "branch refs/heads/main", "",
                "worktree /repo/wt1", "HEAD 2222222222222222222222222222222222222222", "branch refs/heads/a", "",
                "worktree " + wt2, "HEAD 3333333333333333333333333333333333333333", "detached", "",
                "worktree /elsewhere", "HEAD 4444444444444444444444444444444444444444", "detached", ""
            };
            foreach (unowned string t in tokens) {
                ba.append (t.data);
                ba.append ({ 0 });
            }
            var wts = WorktreeParser.parse_bytes (new GLib.Bytes (ba.data), ids);
            assert (wts.size == 4);
            assert (wts.get (0).admin_id == "");
            assert (wts.get (1).admin_id == "wt1");
            assert (wts.get (2).admin_id == "wt22");
            assert (wts.get (3).admin_id == "");
            // no map: every id is empty
            foreach (var w in WorktreeParser.parse_bytes (new GLib.Bytes (ba.data))) {
                assert (w.admin_id == "");
            }
            // no worktrees folder at all
            assert (WorktreeParser.admin_ids_from (GLib.File.new_for_path (Path.build_filename (tmp, "nothing"))).size == 0);
        } catch (GLib.Error e) {
            error ("test_worktree_admin_ids: %s", e.message);
        } finally {
            if (tmp != "") {
                try {
                    GLib.Process.spawn_command_line_sync ("rm -rf " + GLib.Shell.quote (tmp));
                } catch (GLib.SpawnError se) {
                    // best effort
                }
            }
        }
    }

    private static string join_args (string[] a) {
        return string.joinv (" ", a);
    }

    private static void test_worktree_add_args_and_preview () {
        var p = GLib.File.new_for_path ("/w/my wt");
        try {
            assert (join_args (WorktreeCommands.add_args (new WorktreeAddRequest.new_branch (p, "feature/x")))
                == "worktree add -b feature/x -- /w/my wt");
            assert (join_args (WorktreeCommands.add_args (new WorktreeAddRequest.new_branch (p, " feature/x ", "main")))
                == "worktree add -b feature/x -- /w/my wt main");
            assert (join_args (WorktreeCommands.add_args (new WorktreeAddRequest.new_branch (p, "x", "origin/x", true)))
                == "worktree add --track -b x -- /w/my wt origin/x");
            assert (join_args (WorktreeCommands.add_args (new WorktreeAddRequest.existing_branch (p, "release/0.9")))
                == "worktree add -- /w/my wt release/0.9");
            assert (join_args (WorktreeCommands.add_args (new WorktreeAddRequest.detached (p, "v0.9.7")))
                == "worktree add --detach -- /w/my wt v0.9.7");
        } catch (GitError e) {
            error ("add_args: %s", e.message);
        }

        // Invalid requests throw, and the preview is then empty
        WorktreeAddRequest[] bad = {
            new WorktreeAddRequest.new_branch (p, ""),
            new WorktreeAddRequest.new_branch (p, "bad..name"),
            new WorktreeAddRequest.new_branch (p, "x", "--upload-pack=evil"),
            new WorktreeAddRequest.new_branch (p, "x", null, true),
            new WorktreeAddRequest.existing_branch (p, "-x"),
            new WorktreeAddRequest.detached (p, ""),
            new WorktreeAddRequest.detached (p, "-q")
        };
        foreach (var req in bad) {
            bool threw = false;
            try {
                WorktreeCommands.add_args (req);
            } catch (GitError e) {
                threw = true;
            }
            assert (threw);
            assert (WorktreeCommands.preview (req) == "");
        }
        var no_path = new WorktreeAddRequest ();
        no_path.branch = "x";
        assert (WorktreeCommands.preview (no_path) == "");

        // The preview quotes only what needs it
        assert (WorktreeCommands.preview (new WorktreeAddRequest.new_branch (p, "feature/x", "main"))
            == "git worktree add -b feature/x -- '/w/my wt' main");
        assert (WorktreeCommands.preview (new WorktreeAddRequest.detached (GLib.File.new_for_path ("/w/plain"), "v1.0"))
            == "git worktree add --detach -- /w/plain v1.0");
        assert (WorktreeCommands.command_line ({ "worktree", "lock", "--reason", "it's mine", "--", "/w" })
            == "git worktree lock --reason 'it'\\''s mine' -- /w");
    }

    private static void test_worktree_reflog_pickaxe_and_agent_branch () {
        // WorktreeParser
        var ba = new GLib.ByteArray ();
        string[] wt_tokens = {
            "worktree /repo/main", "HEAD 1111111111111111111111111111111111111111", "branch refs/heads/main", "",
            "worktree /repo/wt1", "HEAD 2222222222222222222222222222222222222222", "detached", "locked user reason", "",
            "worktree /repo/wt2", "HEAD 3333333333333333333333333333333333333333", "branch refs/heads/nogit/agent/t-1", "prunable gitdir file points to non-existent location", ""
        };
        foreach (unowned string t in wt_tokens) {
            ba.append (t.data);
            ba.append ({ 0 });
        }
        var wts = WorktreeParser.parse_bytes (new GLib.Bytes (ba.data));
        assert (wts.size == 3);
        assert (wts.get (0).is_main && wts.get (0).branch == "main");
        assert (!wts.get (1).is_main && wts.get (1).is_detached && wts.get (1).is_locked && wts.get (1).lock_reason == "user reason");
        assert (wts.get (2).branch == "nogit/agent/t-1" && wts.get (2).is_prunable);

        // LogParser reflog records (12 NUL fields)
        string[] reflog_rec = {
            "4444444444444444444444444444444444444444",
            "3333333333333333333333333333333333333333",
            "Alice", "alice@example.com", "1700000000", "2023-11-14T22:13:20+00:00",
            "Alice", "alice@example.com", "1700000000",
            "Add widget",
            "HEAD@{1}",
            "commit: Add widget"
        };
        try {
            var rcommits = LogParser.parse_records (reflog_rec, LogParser.REFLOG_FIELDS_PER_COMMIT);
            assert (rcommits.size == 1);
            assert (rcommits.get (0).reflog_selector == "HEAD@{1}");
            assert (rcommits.get (0).reflog_message == "commit: Add widget");
        } catch (GLib.Error e) {
            assert_not_reached ();
        }

        // LogParser.parse_pickaxe_records with leading \n on filename token (git 2.56 behavior)
        var pa = new GLib.ByteArray ();
        pa.append ({ 0x1e });
        string[] pk_fields = {
            "5555555555555555555555555555555555555555",
            "",
            "Bob", "bob@example.com", "1700000000", "2023-11-14T22:13:20+00:00",
            "Bob", "bob@example.com", "1700000000",
            "Touch file",
            "\nsrc/hello.vala",
            "src/world.vala"
        };
        foreach (unowned string f in pk_fields) {
            pa.append (f.data);
            pa.append ({ 0 });
        }
        try {
            var pks = LogParser.parse_pickaxe_records (new GLib.Bytes (pa.data));
            assert (pks.size == 1);
            assert (pks.get (0).changes.size == 2);
            assert (pks.get (0).changes.get (0).path == "src/hello.vala");
            assert (pks.get (0).changes.get (1).path == "src/world.vala");
        } catch (GLib.Error e) {
            assert_not_reached ();
        }

        // RefNameRules.agent_branch_name
        string bname = RefNameRules.agent_branch_name ("Fix: crash on \"weird\" path..name!", "a1b2c3d4-e5f6");
        assert (bname.has_prefix ("nogit/agent/"));
        assert (RefNameRules.validate_branch_name (bname) == null);
    }

    private static void test_submodule_status_and_porcelain_flags () {
        // Real git 2.56.1 porcelain v2 fixtures for S.M., S..U, SC.., SCMU, and u UU S...
        string h1 = "baa00378fc790b8eab6d0366f2e42ce37679a7a0";
        string h2 = "9916cc5a7e08ed54522146a0edc42e72f8f8ade3";
        string h3 = "dc6ca7df54e87f42f5764236bccf2a37f8353559";
        string h4 = "ddb83f2cfbe4c370fae79d478e7925a768fc6103";
        string[] st_recs = {
            "# branch.oid " + h1,
            "# branch.head main",
            "1 .M S.M. 160000 160000 160000 " + h1 + " " + h1 + " libs/mod",
            "1 .M S..U 160000 160000 160000 " + h1 + " " + h1 + " libs/untr",
            "1 .M SC.. 160000 160000 160000 " + h1 + " " + h1 + " libs/newc",
            "1 .M SCMU 160000 160000 160000 " + h1 + " " + h1 + " libs/sub one",
            "u UU S... 160000 160000 160000 160000 " + h2 + " " + h3 + " " + h4 + " sub",
            "u UU SC.. 160000 160000 160000 160000 " + h2 + " " + h3 + " " + h4 + " sub2"
        };
        try {
            var snap = StatusV2Parser.parse_records (st_recs);
            assert (snap.entries.size == 6);
            var sm0 = snap.entries.get (0);
            assert (sm0.is_submodule && sm0.submodule_flags != null);
            assert (!sm0.submodule_flags.new_commits && sm0.submodule_flags.modified && !sm0.submodule_flags.untracked);
            assert (sm0.submodule_flags.dirty);

            var sm1 = snap.entries.get (1);
            assert (!sm1.submodule_flags.new_commits && !sm1.submodule_flags.modified && sm1.submodule_flags.untracked);

            var sm2 = snap.entries.get (2);
            assert (sm2.submodule_flags.new_commits && !sm2.submodule_flags.modified && !sm2.submodule_flags.untracked);
            assert (!sm2.submodule_flags.dirty);

            var sm3 = snap.entries.get (3);
            assert (sm3.path == "libs/sub one");
            assert (sm3.submodule_flags.new_commits && sm3.submodule_flags.modified && sm3.submodule_flags.untracked);

            var sm5 = snap.entries.get (5);
            assert (sm5.conflict == ConflictKind.BOTH_MODIFIED && sm5.is_submodule && sm5.submodule_flags.new_commits);
        } catch (GLib.Error e) {
            error (e.message);
        }

        // SubmoduleStatusParser: real git 2.56.1 lines (' ', '+', '-', 'U'), spaces/parens, and SHA-256
        string sha256_hex = string.nfill (64, 'a');
        string raw_sm =
            " %s libs/sub one (heads/main)\n".printf (h1) +
            " %s libs/sub one/nested (v2.8.0)\n".printf (h2) +
            "+%s vendor/my lib\n".printf (h3) +
            "-0000000000000000000000000000000000000000 vendor/uninit\n" +
            "U0000000000000000000000000000000000000000 sub\n" +
            " %s vendor/my (special) lib (tags/v1)\n".printf (sha256_hex);
        var known = new Gee.HashSet<string> ();
        known.add ("vendor/my lib");
        try {
            var list = SubmoduleStatusParser.parse_text (raw_sm, known);
            assert (list.size == 6);
            assert (list.get (0).prefix == ' ' && list.get (0).path == "libs/sub one" && list.get (0).describe_label == "heads/main");
            assert (list.get (1).prefix == ' ' && list.get (1).path == "libs/sub one/nested" && list.get (1).describe_label == "v2.8.0");
            assert (list.get (2).prefix == '+' && list.get (2).path == "vendor/my lib" && list.get (2).describe_label == null);
            assert (list.get (3).prefix == '-' && list.get (3).path == "vendor/uninit" && list.get (3).oid.is_null ());
            assert (list.get (4).prefix == 'U' && list.get (4).path == "sub" && list.get (4).oid.is_null ());
            assert (list.get (5).oid.hex == sha256_hex && list.get (5).path == "vendor/my (special) lib" && list.get (5).describe_label == "tags/v1");
        } catch (GLib.Error e) {
            error (e.message);
        }
        try {
            SubmoduleStatusParser.parse_text ("?1234 invalid");
            assert_not_reached ();
        } catch (GitError e) {
            assert (e is GitError.PARSE);
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/parsers/repo_info", test_repo_info_parser);
        Test.add_func ("/parsers/status_v2", test_status_v2_parser);
        Test.add_func ("/parsers/refs", test_refs_parser);
        Test.add_func ("/parsers/config_stash_reflog_conflicts", test_config_stash_reflog_conflicts);
        Test.add_func ("/parsers/log_and_diff_tree", test_log_and_diff_tree_parsers);
        Test.add_func ("/parsers/diff_and_blame", test_diff_and_blame_parsers);
        Test.add_func ("/parsers/diff_and_blame_raw_bytes", test_diff_and_blame_raw_bytes);
        Test.add_func ("/parsers/progress_and_push", test_progress_and_push_parsers);
        Test.add_func ("/parsers/conflict_region", test_conflict_region_parser);
        Test.add_func ("/parsers/repo_info_sequencer_and_squash_state", test_repo_info_sequencer_and_squash_state);
        Test.add_func ("/parsers/worktree_reflog_pickaxe_and_agent_branch", test_worktree_reflog_pickaxe_and_agent_branch);
        Test.add_func ("/parsers/worktree_admin_ids", test_worktree_admin_ids);
        Test.add_func ("/parsers/worktree_add_args_and_preview", test_worktree_add_args_and_preview);
        Test.add_func ("/parsers/submodule_status_and_porcelain_flags", test_submodule_status_and_porcelain_flags);

        return Test.run ();
    }
}
