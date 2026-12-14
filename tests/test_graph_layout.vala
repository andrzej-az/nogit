using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private static Oid make_oid (int id) {
        return Oid.parse ("%040x".printf (id));
    }

    private static Commit make_commit (int id, int[] parent_ids) {
        var parents = new Gee.ArrayList<Oid?> ();
        foreach (int p in parent_ids) {
            parents.add (make_oid (p));
        }
        var dt = new GLib.DateTime.utc (2026, 12, 3, 12, 0, 0);
        var sig = new Signature ("Dev", "dev@example.com", dt);
        return new Commit (make_oid (id), parents, sig, sig, "c%d".printf (id));
    }

    private static void assert_rows_equal (Gee.List<GraphRow> a, Gee.List<GraphRow> b) {
        assert (a.size == b.size);
        for (int i = 0; i < a.size; i++) {
            var ra = a.get (i);
            var rb = b.get (i);
            assert (Oid.equal (ra.oid, rb.oid));
            assert (ra.lane == rb.lane);
            assert (ra.color == rb.color);
            assert (ra.lane_count == rb.lane_count);
            assert (ra.is_merge == rb.is_merge);
            assert (ra.is_root == rb.is_root);
            assert (ra.edges.size == rb.edges.size);
            for (int j = 0; j < ra.edges.size; j++) {
                var ea = ra.edges.get (j);
                var eb = rb.edges.get (j);
                assert (ea.from_lane == eb.from_lane);
                assert (ea.to_lane == eb.to_lane);
                assert (ea.color == eb.color);
                assert (ea.kind == eb.kind);
            }
        }
    }

    private static bool has_edge (GraphRow row, EdgeKind kind, int from_lane, int to_lane) {
        foreach (var e in row.edges) {
            if (e.kind == kind && e.from_lane == from_lane && e.to_lane == to_lane) {
                return true;
            }
        }
        return false;
    }

    private static void test_linear_history () {
        var commits = new Gee.ArrayList<Commit> ();
        commits.add (make_commit (3, { 2 }));
        commits.add (make_commit (2, { 1 }));
        commits.add (make_commit (1, {}));

        var layout = new GraphLayout ();
        var rows = layout.add (commits);
        assert (rows.size == 3);
        foreach (var r in rows) {
            assert (r.lane == 0);
            assert (r.lane_count == 1);
            assert (!r.is_merge);
        }
        assert (!rows.get (0).is_root);
        assert (rows.get (2).is_root);
        assert (has_edge (rows.get (0), EdgeKind.FROM_NODE, 0, 0));
        assert (has_edge (rows.get (1), EdgeKind.INTO_NODE, 0, 0));
        assert (has_edge (rows.get (2), EdgeKind.INTO_NODE, 0, 0));
    }

    private static void test_branch_and_merge_and_join () {
        // 4 (merge of 3 and 2) -> 3 (parent 1) -> 2 (parent 1) -> 1 (root)
        var commits = new Gee.ArrayList<Commit> ();
        commits.add (make_commit (4, { 3, 2 }));
        commits.add (make_commit (3, { 1 }));
        commits.add (make_commit (2, { 1 }));
        commits.add (make_commit (1, {}));

        var layout = new GraphLayout ();
        var rows = layout.add (commits);
        assert (rows.size == 4);
        assert (rows.get (0).is_merge);
        assert (rows.get (0).lane == 0);
        assert (has_edge (rows.get (0), EdgeKind.FROM_NODE, 0, 0));
        assert (has_edge (rows.get (0), EdgeKind.FROM_NODE, 0, 1));
        assert (rows.get (1).lane == 0);
        assert (has_edge (rows.get (1), EdgeKind.PASS_THROUGH, 1, 1));
        assert (rows.get (2).lane == 1);
        // 2's first parent (1) is already waited on by lane 0, so lane 1 joins lane 0
        assert (has_edge (rows.get (2), EdgeKind.FROM_NODE, 1, 0));
        assert (rows.get (3).lane == 0);
        assert (rows.get (3).is_root);

        // Two children reaching same parent (parent reached by two children without merge)
        var fork_join = new Gee.ArrayList<Commit> ();
        fork_join.add (make_commit (12, { 10 }));
        fork_join.add (make_commit (11, { 10 }));
        fork_join.add (make_commit (10, {}));
        layout.reset ();
        var fj_rows = layout.add (fork_join);
        assert (fj_rows.get (0).lane == 0);
        assert (fj_rows.get (1).lane == 1);
        assert (has_edge (fj_rows.get (1), EdgeKind.FROM_NODE, 1, 0));
        assert (fj_rows.get (2).lane == 0);
    }

    private static void test_parallel_octopus_crisscross_roots () {
        // Two parallel branches + octopus merge (3 parents) + second root (orphan)
        var commits = new Gee.ArrayList<Commit> ();
        commits.add (make_commit (100, { 90, 80, 70 })); // octopus merge
        commits.add (make_commit (90, { 10 }));
        commits.add (make_commit (80, { 10 }));
        commits.add (make_commit (70, { 10 }));
        commits.add (make_commit (200, { 20 }));           // parallel orphan branch tip
        commits.add (make_commit (10, {}));              // root 1
        commits.add (make_commit (20, {}));              // root 2

        var layout = new GraphLayout ();
        var rows = layout.add (commits);
        assert (rows.size == 7);
        assert (rows.get (0).is_merge);
        assert (has_edge (rows.get (0), EdgeKind.FROM_NODE, 0, 0));
        assert (has_edge (rows.get (0), EdgeKind.FROM_NODE, 0, 1));
        assert (has_edge (rows.get (0), EdgeKind.FROM_NODE, 0, 2));
        assert (rows.get (5).is_root);
        assert (rows.get (6).is_root);

        // Criss-cross merge + merge whose second parent is already waiting
        var cc = new Gee.ArrayList<Commit> ();
        cc.add (make_commit (5, { 4, 2 })); // tip A
        cc.add (make_commit (4, { 2, 3 })); // second parent 3
        cc.add (make_commit (6, { 3, 2 })); // tip B whose parents 3 and 2 are already waiting!
        cc.add (make_commit (3, { 1 }));
        cc.add (make_commit (2, { 1 }));
        cc.add (make_commit (1, {}));
        layout.reset ();
        var cc_rows = layout.add (cc);
        assert (cc_rows.size == 6);
        assert (cc_rows.get (2).is_merge);
        assert (cc_rows.get (5).is_root);
    }

    private static void test_hole_reuse_50_lanes_shallow_and_batches () {
        // Long-lived lane reused after a hole:
        // lane 0 -> parent 10
        // lane 1 -> root (frees lane 1 -> hole while lane 2 is still active)
        // lane 2 -> parent 30
        // new tip -> reuses hole at lane 1!
        var hole_seq = new Gee.ArrayList<Commit> ();
        hole_seq.add (make_commit (100, { 10, 20, 30 })); // opens lanes 0, 1, 2
        hole_seq.add (make_commit (20, {}));              // lane 1 becomes root -> hole!
        hole_seq.add (make_commit (40, { 10 }));          // new tip takes hole at lane 1!
        hole_seq.add (make_commit (30, { 10 }));
        hole_seq.add (make_commit (10, {}));

        var layout = new GraphLayout ();
        var hole_rows = layout.add (hole_seq);
        assert (hole_rows.get (1).lane == 1);
        assert (hole_rows.get (2).lane == 1); // hole reused!

        // 50 concurrent lanes + shallow dangling parents
        var wide = new Gee.ArrayList<Commit> ();
        for (int i = 0; i < 50; i++) {
            // Each tip points to a parent not in the stream (shallow/limited log)
            wide.add (make_commit (1000 + i, { 2000 + i }));
        }
        layout.reset ();
        var wide_rows = layout.add (wide);
        assert (wide_rows.size == 50);
        assert (wide_rows.get (49).lane == 49);
        assert (wide_rows.get (49).lane_count == 50);

        // Determinism + batching (all at once vs batches of 1 vs batches of 7)
        var complex = new Gee.ArrayList<Commit> ();
        complex.add (make_commit (50, { 40, 30 }));
        complex.add (make_commit (45, { 40, 35 }));
        complex.add (make_commit (40, { 20, 10 }));
        complex.add (make_commit (35, { 15 }));
        complex.add (make_commit (30, { 10 }));
        complex.add (make_commit (20, { 5 }));
        complex.add (make_commit (15, { 5 }));
        complex.add (make_commit (10, { 1 }));
        complex.add (make_commit (5, { 1 }));
        complex.add (make_commit (1, {}));

        var l_all = new GraphLayout ();
        var r_all = l_all.add (complex);

        var l_one = new GraphLayout ();
        var r_one = new Gee.ArrayList<GraphRow> ();
        foreach (var c in complex) {
            var single = new Gee.ArrayList<Commit> ();
            single.add (c);
            r_one.add_all (l_one.add (single));
        }
        assert_rows_equal (r_all, r_one);

        var l_seven = new GraphLayout ();
        var r_seven = new Gee.ArrayList<GraphRow> ();
        for (int start = 0; start < complex.size; start += 7) {
            var chunk = new Gee.ArrayList<Commit> ();
            for (int k = start; k < int.min (start + 7, complex.size); k++) {
                chunk.add (complex.get (k));
            }
            r_seven.add_all (l_seven.add (chunk));
        }
        assert_rows_equal (r_all, r_seven);
    }

    private static void test_performance_100k () {
        int count = 100000;
        var dt = new GLib.DateTime.utc (2026, 12, 3, 12, 0, 0);
        var sig = new Signature ("Dev", "dev@example.com", dt);

        // Build 100k commits with periodic branches & merges (~3 active lanes).
        var commits = new Gee.ArrayList<Commit> ();
        var oids = new Oid[count];
        for (int i = 0; i < count; i++) {
            oids[i] = Oid.parse ("%040x".printf (count - i));
        }
        for (int i = 0; i < count; i++) {
            var parents = new Gee.ArrayList<Oid?> ();
            if (i + 1 < count) {
                parents.add (oids[i + 1]);
            }
            if (i % 50 == 0 && i + 5 < count) {
                parents.add (oids[i + 5]);
            }
            commits.add (new Commit (oids[i], parents, sig, sig, "commit"));
        }

        var layout = new GraphLayout ();
        int64 t0 = GLib.get_monotonic_time ();
        var rows = layout.add (commits);
        int64 elapsed_ms = (GLib.get_monotonic_time () - t0) / 1000;
        assert (rows.size == count);
        GLib.message ("GraphLayout 100k commits took %lld ms", elapsed_ms);
        // 10x sanity guard; tight 300 ms budget runs in tests/test_perf_budgets.vala (/perf/graph_layout_100k).
        assert (elapsed_ms < 3000);
    }

    /* Regression: when a merge's first parent joins another lane, its own lane is free and
       must be reused for the second parent instead of opening a new column. */
    private static void test_merge_reuses_freed_node_lane () {
        var layout = new GraphLayout ();
        var commits = new Gee.ArrayList<Commit> ();
        commits.add (make_commit (1, { 3 }));      // lane 0 waits for 3
        commits.add (make_commit (2, { 3, 4 }));   // merge tip: p0 already waited for in lane 0
        commits.add (make_commit (4, { 3 }));
        commits.add (make_commit (3, {}));
        var rows = layout.add (commits);
        var merge = rows.get (1);
        assert (merge.lane == 1);
        assert (has_edge (merge, EdgeKind.FROM_NODE, 1, 0));
        assert (has_edge (merge, EdgeKind.FROM_NODE, 1, 1));
        assert (merge.lane_count == 2);
        assert (rows.get (2).lane == 1);
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/graph_layout/merge_reuses_freed_node_lane", test_merge_reuses_freed_node_lane);

        Test.add_func ("/graph_layout/linear", test_linear_history);
        Test.add_func ("/graph_layout/branch_merge_join", test_branch_and_merge_and_join);
        Test.add_func ("/graph_layout/parallel_octopus_crisscross_roots", test_parallel_octopus_crisscross_roots);
        Test.add_func ("/graph_layout/hole_50lanes_shallow_batches", test_hole_reuse_50_lanes_shallow_and_batches);
        Test.add_func ("/graph_layout/perf_100k", test_performance_100k);

        return Test.run ();
    }
}
