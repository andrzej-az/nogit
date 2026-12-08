using NoGit.Core;

namespace NoGit.Git {

    public enum EdgeKind {
        PASS_THROUGH,
        INTO_NODE,
        FROM_NODE
    }

    public struct GraphEdge {
        public int from_lane;
        public int to_lane;
        public int color;
        public EdgeKind kind;

        public GraphEdge (int from_lane, int to_lane, int color, EdgeKind kind) {
            this.from_lane = from_lane;
            this.to_lane = to_lane;
            this.color = color;
            this.kind = kind;
        }
    }

    public class GraphRow : GLib.Object {
        private Oid _oid;
        private int _lane;
        private int _color;
        private int _lane_count;
        private bool _is_merge;
        private bool _is_root;
        private GraphEdge[] _raw_edges;
        private Gee.List<GraphEdge?>? _edges_cache = null;

        public Oid oid { get { return _oid; } }
        public int lane { get { return _lane; } }
        public int color { get { return _color; } }
        public int lane_count { get { return _lane_count; } }
        public bool is_merge { get { return _is_merge; } }
        public bool is_root { get { return _is_root; } }

        public Gee.List<GraphEdge?> edges {
            owned get {
                if (_edges_cache == null) {
                    var list = new Gee.ArrayList<GraphEdge?> ();
                    for (int i = 0; i < _raw_edges.length; i++) {
                        list.add (_raw_edges[i]);
                    }
                    _edges_cache = list.read_only_view;
                }
                return _edges_cache;
            }
        }

        public GraphRow (
            Oid oid,
            int lane,
            int color,
            owned GraphEdge[] edges,
            int lane_count,
            bool is_merge,
            bool is_root
        ) {
            this._oid = oid;
            this._lane = lane;
            this._color = color;
            this._raw_edges = (owned) edges;
            this._lane_count = lane_count;
            this._is_merge = is_merge;
            this._is_root = is_root;
        }
    }
}
