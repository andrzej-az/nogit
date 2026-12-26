using NoGit.Core;

namespace NoGit.Git {

    /**
     * Incremental lane assignment for a topological commit stream.
     * Complexity is O(commits * active_lanes) with zero per-row map allocations.
     */
    public class GraphLayout : GLib.Object {
        public const int PALETTE_SIZE = 16;

        private string?[] lanes = {};
        private int[] lane_colors = {};
        private int active_len = 0;

        private int[] color_last_used = new int[PALETTE_SIZE];
        private int use_tick = 0;

        public GraphLayout () {
            reset ();
        }

        public void reset () {
            for (int i = 0; i < active_len; i++) {
                lanes[i] = null;
                lane_colors[i] = -1;
            }
            active_len = 0;
            use_tick = 0;
            for (int i = 0; i < PALETTE_SIZE; i++) {
                color_last_used[i] = 0;
            }
        }

        public Gee.List<GraphRow> add (Gee.List<Commit> batch) {
            var rows = new Gee.ArrayList<GraphRow> ();
            for (int i = 0; i < batch.size; i++) {
                rows.add (process_commit (batch.get (i)));
            }
            return rows;
        }

        /** Lays out one commit (the next in the stream). */
        public GraphRow add_one (Commit c) {
            return process_commit (c);
        }

        private GraphEdge[] edge_buf = new GraphEdge[32];

        public void process_raw (
            string oid_hex,
            string[] parent_hexes,
            int n_parents,
            out int out_lane,
            out int out_color,
            out int out_lane_count,
            out bool out_is_merge,
            out bool out_is_root,
            out unowned GraphEdge[] out_edges,
            out int out_n_edges
        ) {
            unowned string hex = oid_hex;
            int n_edges = 0;
            int pre_len = active_len;

            // Step 1: locate all lanes waiting for this commit.
            int node_lane = -1;
            int node_color = 0;
            int max_lane_used = 0;

            for (int i = 0; i < pre_len; i++) {
                unowned string? waiting = lanes[i];
                if (waiting != null && waiting == hex) {
                    if (node_lane < 0) {
                        node_lane = i;
                        node_color = lane_colors[i];
                    }
                    append_edge (ref n_edges, GraphEdge (i, node_lane, lane_colors[i], EdgeKind.INTO_NODE));
                    if (i > max_lane_used) {
                        max_lane_used = i;
                    }
                    lanes[i] = null;
                    lane_colors[i] = -1;
                }
            }

            if (node_lane < 0) {
                // Branch tip: pick leftmost empty lane, or append.
                node_lane = find_empty_lane (0);
                node_color = alloc_color ();
            }
            if (node_lane > max_lane_used) {
                max_lane_used = node_lane;
            }

            // Step 4 (pre-step): every other active lane that existed at top of row passes through.
            for (int i = 0; i < pre_len; i++) {
                if (lanes[i] != null) {
                    append_edge (ref n_edges, GraphEdge (i, i, lane_colors[i], EdgeKind.PASS_THROUGH));
                    if (i > max_lane_used) {
                        max_lane_used = i;
                    }
                }
            }

            // Step 2 & 3 & 6: parents.
            bool is_root = (n_parents == 0);
            bool is_merge = (n_parents > 1);

            if (n_parents >= 1) {
                unowned string p0 = parent_hexes[0];
                int existing = find_waiting_lane (p0);
                if (existing >= 0) {
                    append_edge (ref n_edges, GraphEdge (node_lane, existing, node_color, EdgeKind.FROM_NODE));
                    if (existing > max_lane_used) {
                        max_lane_used = existing;
                    }
                    // node_lane stays freed (merged into existing line).
                } else {
                    lanes[node_lane] = p0;
                    lane_colors[node_lane] = node_color;
                    append_edge (ref n_edges, GraphEdge (node_lane, node_lane, node_color, EdgeKind.FROM_NODE));
                }

                for (int p_idx = 1; p_idx < n_parents; p_idx++) {
                    unowned string pi = parent_hexes[p_idx];
                    int ex = find_waiting_lane (pi);
                    if (ex >= 0) {
                        append_edge (ref n_edges, GraphEdge (node_lane, ex, lane_colors[ex], EdgeKind.FROM_NODE));
                        if (ex > max_lane_used) {
                            max_lane_used = ex;
                        }
                    } else {
                        int target = find_empty_lane_for_merge (node_lane);
                        int col = alloc_color ();
                        lanes[target] = pi;
                        lane_colors[target] = col;
                        append_edge (ref n_edges, GraphEdge (node_lane, target, col, EdgeKind.FROM_NODE));
                        if (target > max_lane_used) {
                            max_lane_used = target;
                        }
                    }
                }
            }

            // Step 5: trim trailing empty lanes.
            while (active_len > 0 && lanes[active_len - 1] == null) {
                active_len--;
            }

            out_lane = node_lane;
            out_color = node_color;
            out_lane_count = int.max (active_len, max_lane_used + 1);
            out_is_merge = is_merge;
            out_is_root = is_root;
            out_edges = edge_buf;
            out_n_edges = n_edges;
        }

        private string[] tmp_parents = new string[16];

        private GraphRow process_commit (Commit c) {
            int n_parents = c.parent_count;
            if (n_parents > tmp_parents.length) {
                tmp_parents.resize (n_parents);
            }
            for (int i = 0; i < n_parents; i++) {
                tmp_parents[i] = c.parent_hex (i);
            }
            int node_lane;
            int node_color;
            int lane_count;
            bool is_merge;
            bool is_root;
            unowned GraphEdge[] buf;
            int n_edges;
            process_raw (
                c.oid.hex, tmp_parents, n_parents,
                out node_lane, out node_color, out lane_count, out is_merge, out is_root, out buf, out n_edges
            );
            var out_edges = new GraphEdge[n_edges];
            for (int i = 0; i < n_edges; i++) {
                out_edges[i] = buf[i];
            }
            return new GraphRow (c.oid, node_lane, node_color, (owned) out_edges, lane_count, is_merge, is_root);
        }

        private inline void append_edge (ref int n_edges, GraphEdge edge) {
            if (n_edges >= edge_buf.length) {
                edge_buf.resize (edge_buf.length * 2);
            }
            edge_buf[n_edges++] = edge;
        }

        private int find_waiting_lane (string hex) {
            for (int i = 0; i < active_len; i++) {
                if (lanes[i] != null && lanes[i] == hex) {
                    return i;
                }
            }
            return -1;
        }

        /*
         * Lane for a merge's extra parent: the node's own lane when the first parent joined
         * another lane (it is free and keeps the line straight), else the first free lane to
         * the right, then to the left, else a new lane.
         */
        private int find_empty_lane_for_merge (int node_lane) {
            if (node_lane < active_len && lanes[node_lane] == null) {
                return node_lane;
            }
            for (int i = node_lane + 1; i < active_len; i++) {
                if (lanes[i] == null) {
                    return i;
                }
            }
            for (int i = 0; i < node_lane; i++) {
                if (lanes[i] == null) {
                    return i;
                }
            }
            return append_empty_lane ();
        }

        private int find_empty_lane (int start_from) {
            for (int i = start_from; i < active_len; i++) {
                if (lanes[i] == null) {
                    return i;
                }
            }
            return append_empty_lane ();
        }

        private int append_empty_lane () {
            int idx = active_len;
            ensure_capacity (idx + 1);
            active_len = idx + 1;
            lanes[idx] = null;
            lane_colors[idx] = -1;
            return idx;
        }

        private void ensure_capacity (int needed) {
            if (needed <= lanes.length) {
                return;
            }
            int new_cap = (lanes.length == 0) ? 16 : lanes.length * 2;
            while (new_cap < needed) {
                new_cap *= 2;
            }
            lanes.resize (new_cap);
            lane_colors.resize (new_cap);
        }

        private int alloc_color () {
            int best = 0;
            int best_tick = color_last_used[0];
            for (int i = 1; i < PALETTE_SIZE; i++) {
                if (color_last_used[i] < best_tick) {
                    best_tick = color_last_used[i];
                    best = i;
                }
            }
            color_last_used[best] = ++use_tick;
            return best;
        }
    }
}
