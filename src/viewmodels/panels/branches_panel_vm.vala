using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One branch, tag or remote branch in a branches panel. */
    public class BranchRow : GLib.Object {
        public Ref git_ref { get; construct; }
        public uint position { get; construct; }
        /** Index into the lane palette (the graph assigns real lane colours in Stage 4.4). */
        public int color_index { get; construct; }

        public string name { owned get { return git_ref.short_name; } }
        public string full_name { owned get { return git_ref.full_name; } }
        public bool is_head { get { return git_ref.is_head; } }
        /** Name shown in the list: "▶ name" for the checked-out branch. */
        public string display_name { owned get { return is_head ? "▶ " + git_ref.short_name : git_ref.short_name; } }
        /** "+3-1" when ahead of / behind the upstream, else "". */
        public string ahead_behind { get; construct; }
        /** "= origin" when in sync with its upstream, "gone" when the upstream was deleted, else "". */
        public string tracking_text { get; construct; }
        /** Shown in the graph (Log window checkboxes; used by the graph filter in Stage 4.4). */
        public bool visible_in_graph { get; set; default = true; }

        public BranchRow (Ref git_ref, uint position, int color_index) {
            string ab = "";
            string tracking = "";
            var up = git_ref.upstream;
            if (up != null) {
                if (up.gone) {
                    tracking = "gone";
                } else {
                    ab = Format.ahead_behind (up.ahead, up.behind);
                    if (ab == "") {
                        tracking = "= " + remote_of (up.upstream_ref);
                    }
                }
            }
            Object (git_ref: git_ref, position: position, color_index: color_index,
                    ahead_behind: ab, tracking_text: tracking);
        }

        /* "refs/remotes/origin/develop" → "origin"; anything else → the ref as given. */
        private static string remote_of (string upstream_ref) {
            if (upstream_ref.has_prefix ("refs/remotes/")) {
                string rest = upstream_ref.substring ("refs/remotes/".length);
                int slash = rest.index_of_char ('/');
                return slash > 0 ? rest.substring (0, slash) : rest;
            }
            return upstream_ref;
        }
    }

    /** A collapsed group shown after the local branches: "origin (5)", "Tags (5)". */
    public class BranchGroupRow : GLib.Object {
        public string label { get; construct; }
        public string? remote_name { get; construct; }

        public BranchGroupRow (string label, string? remote_name = null) {
            Object (label: label, remote_name: remote_name);
        }
    }

    /** One stash entry. */
    public class StashRow : GLib.Object {
        public StashEntry entry { get; construct; }
        public string label { owned get { return "stash@{%d}".printf (entry.index); } }
        public string message { owned get { return entry.message; } }

        public StashRow (StashEntry entry) {
            Object (entry: entry);
        }
    }

    /** Classified tag group for Tag-Grouping display. */
    public class TagGroupRow : GLib.Object {
        public string label { get; construct; }
        public int count { get; construct; }
        public Gee.ArrayList<BranchRow> items { get; private set; default = new Gee.ArrayList<BranchRow> (); }

        public TagGroupRow (string label, Gee.List<BranchRow> tags) {
            Object (label: label, count: tags.size);
            items.add_all (tags);
        }
    }

    /**
     * Branches of one repository, split into local branches (checked-out branch first, then by
     * name), remote branches, tags and stashes. Rebuilt when the session's refs or stashes change;
     * graph visibility of local branches survives rebuilds.
     */
    public class BranchesPanelViewModel : RepositoryViewModel {
        public GLib.ListStore local_branches { get; private set; }
        public GLib.ListStore remote_branches { get; private set; }
        public GLib.ListStore tags { get; private set; }
        public GLib.ListStore tag_groups { get; private set; }
        public GLib.ListStore grouped_tag_rows { get; private set; }
        public bool tag_grouping_enabled { get; private set; default = false; }
        public GLib.ListStore stashes { get; private set; }
        /** One BranchGroupRow per remote, then tags (for windows that show them collapsed). */
        public GLib.ListStore group_summaries { get; private set; }
        /** Position of the checked-out branch in local_branches (-1 when detached / unborn). */
        public int head_position { get; private set; default = -1; }
        public bool has_stashes { get; private set; default = false; }
        public bool has_local_changes { get; private set; default = false; }

        /** A local branch was shown or hidden in the graph. */
        public signal void graph_visibility_changed ();

        private Gee.HashSet<string> hidden_in_graph = new Gee.HashSet<string> ();
        private string last_signature = "";

        public BranchesPanelViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            local_branches = new GLib.ListStore (typeof (BranchRow));
            remote_branches = new GLib.ListStore (typeof (BranchRow));
            tags = new GLib.ListStore (typeof (BranchRow));
            tag_groups = new GLib.ListStore (typeof (TagGroupRow));
            grouped_tag_rows = new GLib.ListStore (typeof (GLib.Object));
            stashes = new GLib.ListStore (typeof (StashRow));
            group_summaries = new GLib.ListStore (typeof (BranchGroupRow));
            sync_from_session ();
        }

        /** Full names of local branches currently hidden in the graph. */
        public Gee.Set<string> hidden_branches () {
            return hidden_in_graph.read_only_view;
        }

        protected override void on_refs_changed () {
            rebuild ();
        }

        protected override void on_head_changed () {
            rebuild ();
        }

        protected override void on_config_changed () {
            rebuild_tag_groups ();
        }

        protected override void on_status_changed () {
            has_local_changes = (session.status != null && session.status.entries.size > 0);
        }

        protected override void on_stashes_changed () {
            var items = new Gee.ArrayList<GLib.Object> ();
            if (session.stashes != null) {
                foreach (var st in session.stashes) {
                    items.add (new StashRow (st));
                }
            }
            stashes.splice (0, stashes.get_n_items (), items.to_array ());
            has_stashes = (items.size > 0);
        }

        public StashEntry? stash_at (int index) {
            for (uint i = 0; i < stashes.get_n_items (); i++) {
                var row = stashes.get_item (i) as StashRow;
                if (row != null && row.entry.index == index) {
                    return row.entry;
                }
            }
            return null;
        }

        private void rebuild () {
            if (session.refs == null) {
                return;
            }
            // Refresh without ref changes: keep the rows (thousands of branches are costly to rebuild).
            string signature = signature_of (session.refs);
            if (signature == last_signature) {
                return;
            }
            last_signature = signature;
            var local = new Gee.ArrayList<Ref> ();
            var remote = new Gee.ArrayList<Ref> ();
            var tag_refs = new Gee.ArrayList<Ref> ();
            foreach (var r in session.refs) {
                switch (r.kind) {
                    case RefKind.LOCAL_BRANCH: local.add (r); break;
                    case RefKind.REMOTE_BRANCH:
                        if (r.symref_target == null) {   // skip origin/HEAD
                            remote.add (r);
                        }
                        break;
                    case RefKind.TAG: tag_refs.add (r); break;
                    default: break;
                }
            }
            // Checked-out branch first; git already lists refs by name.
            local.sort ((a, b) => {
                if (a.is_head != b.is_head) {
                    return a.is_head ? -1 : 1;
                }
                return strcmp (a.full_name, b.full_name);
            });

            disconnect_rows (local_branches);
            var local_rows = new Gee.ArrayList<GLib.Object> ();
            head_position = -1;
            for (int i = 0; i < local.size; i++) {
                var row = new BranchRow (local.get (i), (uint) i, i);
                row.visible_in_graph = !hidden_in_graph.contains (row.full_name);
                row.notify["visible-in-graph"].connect (on_row_visibility);
                if (row.is_head) {
                    head_position = i;
                }
                local_rows.add (row);
            }
            local_branches.splice (0, local_branches.get_n_items (), local_rows.to_array ());
            remote_branches.splice (0, remote_branches.get_n_items (), rows_of (remote));
            tags.splice (0, tags.get_n_items (), rows_of (tag_refs));

            var per_remote = new Gee.TreeMap<string, int> ();
            foreach (var r in remote) {
                string name = r.remote_name ?? "remote";
                per_remote.set (name, (per_remote.has_key (name) ? per_remote.get (name) : 0) + 1);
            }
            var groups = new Gee.ArrayList<GLib.Object> ();
            foreach (var entry in per_remote.entries) {
                groups.add (new BranchGroupRow ("%s (%d)".printf (entry.key, entry.value), entry.key));
            }
            if (tag_refs.size > 0) {
                groups.add (new BranchGroupRow ("Tags (%d)".printf (tag_refs.size)));
            }
            group_summaries.splice (0, group_summaries.get_n_items (), groups.to_array ());
            rebuild_tag_groups ();
        }

        public void rebuild_tag_groups () {
            var cfg = session.config;
            string? enabled_str = cfg != null ? cfg.get_string ("nogit.tagGroup.enabled") : null;
            bool enabled = (enabled_str != null && (enabled_str.down () == "true" || enabled_str == "1"));
            tag_grouping_enabled = enabled;
            if (!enabled) {
                tag_groups.remove_all ();
                grouped_tag_rows.remove_all ();
                return;
            }
            string rel_pat = (cfg != null ? cfg.get_string ("nogit.tagGroup.release") : null) ?? "v*";
            string mil_pat = (cfg != null ? cfg.get_string ("nogit.tagGroup.milestone") : null) ?? "milestone-*";
            string fallback = (cfg != null ? cfg.get_string ("nogit.tagGroup.fallback") : null) ?? "other";
            if (fallback.strip () == "") {
                fallback = "other";
            }
            var grouped = compute_tag_groups (tags, rel_pat, mil_pat, fallback);
            tag_groups.splice (0, tag_groups.get_n_items (), grouped.to_array ());
            var flat = new Gee.ArrayList<GLib.Object> ();
            foreach (var grp in grouped) {
                flat.add (grp);
                foreach (var tr in grp.items) {
                    flat.add (tr);
                }
            }
            grouped_tag_rows.splice (0, grouped_tag_rows.get_n_items (), flat.to_array ());
        }

        public static Gee.ArrayList<TagGroupRow> compute_tag_groups (
            GLib.ListStore tag_rows,
            string release_pattern,
            string milestone_pattern,
            string fallback_name
        ) {
            var rel_spec = (release_pattern.strip () != "") ? new GLib.PatternSpec (release_pattern.strip ()) : null;
            var mil_spec = (milestone_pattern.strip () != "") ? new GLib.PatternSpec (milestone_pattern.strip ()) : null;

            var rel_list = new Gee.ArrayList<BranchRow> ();
            var mil_list = new Gee.ArrayList<BranchRow> ();
            var oth_list = new Gee.ArrayList<BranchRow> ();

            for (uint i = 0; i < tag_rows.get_n_items (); i++) {
                var r = tag_rows.get_item (i) as BranchRow;
                if (r == null) {
                    continue;
                }
                if (rel_spec != null && rel_spec.match_string (r.name)) {
                    rel_list.add (r);
                } else if (mil_spec != null && mil_spec.match_string (r.name)) {
                    mil_list.add (r);
                } else {
                    oth_list.add (r);
                }
            }

            var out_groups = new Gee.ArrayList<TagGroupRow> ();
            if (rel_list.size > 0) {
                out_groups.add (new TagGroupRow ("Release (%d)".printf (rel_list.size), rel_list));
            }
            if (mil_list.size > 0) {
                out_groups.add (new TagGroupRow ("Milestone (%d)".printf (mil_list.size), mil_list));
            }
            if (oth_list.size > 0) {
                string fb = fallback_name.strip () != "" ? fallback_name.strip () : "Other";
                out_groups.add (new TagGroupRow ("%s (%d)".printf (fb, oth_list.size), oth_list));
            }
            return out_groups;
        }

        private static string signature_of (Gee.List<Ref> refs) {
            var sb = new GLib.StringBuilder ();
            foreach (var r in refs) {
                sb.append (r.full_name).append_c ('\x1e').append (r.peeled.hex).append (r.is_head ? "*" : "");
                if (r.upstream != null) {
                    sb.append_printf ("\x1e%s %d %d %s", r.upstream.upstream_ref, r.upstream.ahead, r.upstream.behind,
                                      r.upstream.gone ? "gone" : "");
                }
                sb.append_c ('\x1f');
            }
            return sb.str;
        }

        private static GLib.Object[] rows_of (Gee.List<Ref> refs) {
            var items = new GLib.Object[refs.size];
            for (int i = 0; i < refs.size; i++) {
                items[i] = new BranchRow (refs.get (i), (uint) i, i);
            }
            return items;
        }

        private void disconnect_rows (GLib.ListStore store) {
            for (uint i = 0; i < store.get_n_items (); i++) {
                ((BranchRow) store.get_item (i)).notify["visible-in-graph"].disconnect (on_row_visibility);
            }
        }

        private void on_row_visibility (GLib.Object obj, GLib.ParamSpec pspec) {
            var row = (BranchRow) obj;
            if (row.visible_in_graph) {
                hidden_in_graph.remove (row.full_name);
            } else {
                hidden_in_graph.add (row.full_name);
            }
            graph_visibility_changed ();
        }

        public bool has_local_branch (string short_name) {
            for (uint i = 0; i < local_branches.get_n_items (); i++) {
                var row = local_branches.get_item (i) as BranchRow;
                if (row != null && row.name == short_name) {
                    return true;
                }
            }
            return false;
        }

        public static string default_local_name_for_remote (Ref rf) {
            if (rf.remote_name != null && rf.short_name.has_prefix (rf.remote_name + "/")) {
                return rf.short_name.substring (rf.remote_name.length + 1);
            }
            int slash = rf.short_name.index_of_char ('/');
            return slash > 0 ? rf.short_name.substring (slash + 1) : rf.short_name;
        }

        public override void dispose_vm () {
            disconnect_rows (local_branches);
            base.dispose_vm ();
        }
    }
}
