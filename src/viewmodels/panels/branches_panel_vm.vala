using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One branch, tag or remote branch in a branches panel. */
    public class BranchRow : GLib.Object {
        public Ref git_ref { get; construct; }
        public uint position { get; construct; }
        /** Index into the lane palette (the graph assigns the real lane colours). */
        public int color_index { get; construct; }

        public string name { owned get { return git_ref.short_name; } }
        public string full_name { owned get { return git_ref.full_name; } }
        public bool is_head { get { return git_ref.is_head; } }
        /** Name shown in the list: "▶ name" for the checked-out branch. */
        public string display_name { owned get { return is_head ? "▶ " + git_ref.short_name : git_ref.short_name; } }
        /** Last segment of the name ("bugfix/login" → "login"), the label of the row in a branch tree. */
        public string leaf_name {
            owned get {
                string n = git_ref.short_name;
                int slash = n.last_index_of_char ('/');
                return slash >= 0 ? n.substring (slash + 1) : n;
            }
        }
        /** Name shown in a branch tree: "▶ leaf" for the checked-out branch. */
        public string tree_display_name { owned get { return is_head ? "▶ " + leaf_name : leaf_name; } }
        /** "+3-1" when ahead of / behind the upstream, else "". */
        public string ahead_behind { get; construct; }
        /** "= origin" when in sync with its upstream, "gone" when the upstream was deleted, else "". */
        public string tracking_text { get; construct; }
        /** Shown in the graph (the Branches panel's check boxes; mirrors GraphRefFilter). */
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

    /** The categories a branch tree shows at its root. */
    public enum BranchGroupKind {
        HEAD,
        LOCAL,
        REMOTE,
        TAGS,
        STASHES,
        RECYCLABLE,
        WORKTREES
    }

    /**
     * A category row of a branch tree: "HEAD (1fcc5ccc)", "Local Branches (87)", "origin (942)",
     * "Tags (3436)", "Stashes (24)", "Recyclable Commits", "Worktrees (3)". HEAD and Recyclable
     * Commits have no children; their box is a plain switch of the graph walk.
     */
    public class BranchGroupRow : GLib.Object {
        public BranchGroupKind kind { get; construct; }
        /** The bare name: "Local Branches", "origin", "Tags". */
        public string name { get; construct; }
        /** Items below the row (the matches while a filter is set); -1 shows no count. */
        public int count { get; construct; default = -1; }
        /** Muted text after the name: a remote's URL, HEAD's short commit id. */
        public string? subtitle { get; construct; default = null; }
        public string? remote_name { get; construct; default = null; }
        public GLib.ListModel? children { get; construct; default = null; }
        /** Everything in the category is shown in the graph (HEAD / Recyclable: the switch is on). */
        public bool all_visible { get; set; default = true; }
        /** Some, but not all, of the category is shown in the graph. */
        public bool mixed_visible { get; set; default = false; }

        /** "origin (5)", "Tags (5)", "Recyclable Commits". */
        public string label { owned get { return count >= 0 ? "%s (%d)".printf (name, count) : name; } }

        /** Stable across rebuilds, so a branch tree can keep the row expanded: "group:origin", "group:__tags__". */
        public string key {
            owned get {
                switch (kind) {
                    case BranchGroupKind.HEAD: return "group:__head__";
                    case BranchGroupKind.LOCAL: return "group:__local__";
                    case BranchGroupKind.TAGS: return "group:__tags__";
                    case BranchGroupKind.STASHES: return "group:__stashes__";
                    case BranchGroupKind.RECYCLABLE: return "group:__recyclable__";
                    case BranchGroupKind.WORKTREES: return "group:__worktrees__";
                    default: return "group:" + (remote_name ?? "");
                }
            }
        }

        /** The GraphRefFilter category the row's box covers; null for HEAD, Recyclable and Worktrees. */
        public string? filter_category {
            owned get {
                switch (kind) {
                    case BranchGroupKind.LOCAL: return GraphRefFilter.LOCAL;
                    case BranchGroupKind.TAGS: return GraphRefFilter.TAG;
                    case BranchGroupKind.STASHES: return GraphRefFilter.STASH;
                    case BranchGroupKind.REMOTE: return GraphRefFilter.remote_category (remote_name ?? "");
                    default: return null;
                }
            }
        }

        /** The row has a "show in graph" box (every kind but Worktrees). */
        public bool has_graph_toggle { get { return kind != BranchGroupKind.WORKTREES; } }

        public BranchGroupRow (BranchGroupKind kind, string name, int count = -1, GLib.ListModel? children = null,
                               string? remote_name = null, string? subtitle = null) {
            Object (kind: kind, name: name, count: count, children: children,
                    remote_name: remote_name, subtitle: subtitle);
        }
    }

    /**
     * A folder of a branch tree: the "bugfix" of "bugfix/login" and "bugfix/crash". Holds
     * sub-folders first, then branches.
     */
    public class BranchFolderRow : GLib.Object {
        public string label { get; construct; }
        /** Stable across rebuilds: "local:bugfix/ui", "remote:origin:bugfix". */
        public string key { get; construct; }
        /** BranchFolderRow and BranchRow items. */
        public GLib.ListStore children { get; construct; }
        /** Branches anywhere below this folder. */
        public int branch_count { get; construct; }
        /** Every branch below is shown in the graph. */
        public bool all_visible { get; set; default = true; }
        /** Some, but not all, branches below are shown in the graph. */
        public bool mixed_visible { get; set; default = false; }

        public BranchFolderRow (string label, string key, GLib.ListStore children, int branch_count) {
            Object (label: label, key: key, children: children, branch_count: branch_count);
        }

        /** Every branch below this folder, depth first. */
        public void collect_branches (Gee.List<BranchRow> into) {
            for (uint i = 0; i < children.get_n_items (); i++) {
                var item = children.get_item (i);
                if (item is BranchFolderRow) {
                    ((BranchFolderRow) item).collect_branches (into);
                } else if (item is BranchRow) {
                    into.add ((BranchRow) item);
                }
            }
        }

        /** Recomputes all_visible / mixed_visible from the branches below. */
        public void refresh_visibility (out int visible, out int total) {
            visible = 0;
            total = 0;
            for (uint i = 0; i < children.get_n_items (); i++) {
                var item = children.get_item (i);
                if (item is BranchFolderRow) {
                    int v, t;
                    ((BranchFolderRow) item).refresh_visibility (out v, out t);
                    visible += v;
                    total += t;
                } else if (item is BranchRow) {
                    total++;
                    if (((BranchRow) item).visible_in_graph) {
                        visible++;
                    }
                }
            }
            bool all = (visible == total);
            bool mixed = (visible > 0 && visible < total);
            if (all_visible != all) {
                all_visible = all;
            }
            if (mixed_visible != mixed) {
                mixed_visible = mixed;
            }
        }
    }

    private class BranchTreeNode : GLib.Object {
        public string label;
        public string path;
        public Gee.TreeMap<string, BranchTreeNode> folders;
        public Gee.ArrayList<BranchRow> leaves = new Gee.ArrayList<BranchRow> ();
        public int count = 0;

        public BranchTreeNode (string label, string path) {
            this.label = label;
            this.path = path;
            // Case-insensitive, so "Task" and "task" sit next to each other.
            folders = new Gee.TreeMap<string, BranchTreeNode> ((a, b) => {
                int c = strcmp (a.casefold (), b.casefold ());
                return c != 0 ? c : strcmp (a, b);
            });
        }
    }

    /**
     * One list's view of the branches as a tree: "bugfix/login" goes into a "bugfix" folder.
     * With `categories` the root holds category rows (Local Branches, one per remote, Tags,
     * Stashes, Worktrees; with `graph_rows` also HEAD first and Recyclable Commits); without, it
     * holds the local branch tree alone. Each list gets its own, so filtering one list leaves the
     * others alone. Keeps which folders and groups are expanded across rebuilds; while a filter
     * is set, every folder is expanded.
     */
    public class BranchTreeViewModel : GLib.Object {
        public BranchesPanelViewModel source { get; construct; }
        /** Category rows at the root (else only the local branch tree). */
        public bool categories { get; construct; }
        /** With categories: add the HEAD and Recyclable Commits rows, which only switch the graph walk. */
        public bool graph_rows { get; construct; }
        /** BranchGroupRow items (with categories), else BranchFolderRow and BranchRow items. */
        public GLib.ListStore root { get; private set; }
        /** Case-insensitive part of a name; "" shows everything. */
        public string filter_text { get; set; default = ""; }
        public bool filter_active { get { return filter_text.strip () != ""; } }
        /** The root holds a folder or group, so leaves at the root need an indent to line up. */
        public bool has_expandable_roots { get; private set; default = false; }
        /** Branches, tags, stashes and worktrees shown (all of them without a filter). */
        public int match_count { get; private set; default = 0; }

        /** The root and its folders were replaced: expansion has to be applied again. */
        public signal void rebuilt ();

        private Gee.HashSet<string> expanded_keys = new Gee.HashSet<string> ();
        /* Folders closed while the current filter is set (all others are open then). */
        private Gee.HashSet<string> filter_collapsed_keys = new Gee.HashSet<string> ();
        private string? last_head = null;
        /* Replacing the root makes GTK report the old rows as collapsed: that is no user choice. */
        private bool replacing_rows = false;

        public BranchTreeViewModel (BranchesPanelViewModel source, bool categories, bool graph_rows = false) {
            Object (source: source, categories: categories, graph_rows: graph_rows);
        }

        construct {
            root = new GLib.ListStore (typeof (GLib.Object));
            // Local Branches starts open; every other category starts closed.
            expanded_keys.add ("group:__local__");
            source.lists_rebuilt.connect (on_source_rebuilt);
            source.graph_visibility_changed.connect (refresh_visibility);
            source.graph_filter.notify["recyclable-visible"].connect (on_recyclable_changed);
            notify["filter-text"].connect (on_filter_changed);
            rebuild ();
        }

        /** Should the folder or group with this key be expanded? */
        public bool is_expanded (string key) {
            return filter_active ? !filter_collapsed_keys.contains (key) : expanded_keys.contains (key);
        }

        /** Remembers a folder or group the user expanded or collapsed; while filtering, only until the filter changes. */
        public void set_expanded (string key, bool expanded) {
            if (replacing_rows) {
                return;
            }
            if (filter_active) {
                if (expanded) {
                    filter_collapsed_keys.remove (key);
                } else {
                    filter_collapsed_keys.add (key);
                }
                return;
            }
            if (expanded) {
                expanded_keys.add (key);
            } else {
                expanded_keys.remove (key);
            }
        }

        /** The expansion key of a folder or group row with children, null for anything else. */
        public static string? key_of (GLib.Object? item) {
            if (item is BranchFolderRow) {
                return ((BranchFolderRow) item).key;
            }
            if (item is BranchGroupRow && ((BranchGroupRow) item).children != null) {
                return ((BranchGroupRow) item).key;
            }
            return null;
        }

        /** Shows or hides every branch or tag of a folder in the graph. */
        public void set_folder_visible_in_graph (BranchFolderRow folder, bool visible) {
            var rows = new Gee.ArrayList<BranchRow> ();
            folder.collect_branches (rows);
            source.set_visible_in_graph (rows, visible);
        }

        /** Shows or hides a whole category in the graph, or switches HEAD / recyclable commits. */
        public void set_group_visible_in_graph (BranchGroupRow grp, bool visible) {
            var f = source.graph_filter;
            switch (grp.kind) {
                case BranchGroupKind.HEAD:
                    f.head_visible = visible;
                    break;
                case BranchGroupKind.RECYCLABLE:
                    f.recyclable_visible = visible;
                    break;
                default:
                    string? cat = grp.filter_category;
                    if (cat != null) {
                        f.set_category_visible (cat, visible);
                    }
                    break;
            }
        }

        /**
         * Builds tree items from `rows`: names split at '/', after dropping `strip_prefix`
         * ("origin/"). Folders come first, by name; branches keep the order of `rows`.
         */
        public static GLib.Object[] build_tree (Gee.List<BranchRow> rows, string key_prefix, string strip_prefix,
                                                string needle, out int matched) {
            var top = new BranchTreeNode ("", "");
            matched = 0;
            foreach (var row in rows) {
                string name = row.name;
                if (needle != "" && !name.casefold ().contains (needle)) {
                    continue;
                }
                matched++;
                string rel = (strip_prefix != "" && name.has_prefix (strip_prefix))
                    ? name.substring (strip_prefix.length) : name;
                string[] parts = rel.split ("/");
                var node = top;
                node.count++;
                for (int i = 0; i < parts.length - 1; i++) {
                    if (parts[i] == "") {
                        continue;
                    }
                    var child = node.folders.get (parts[i]);
                    if (child == null) {
                        child = new BranchTreeNode (parts[i], node.path == "" ? parts[i] : node.path + "/" + parts[i]);
                        node.folders.set (parts[i], child);
                    }
                    node = child;
                    node.count++;
                }
                node.leaves.add (row);
            }
            return items_of (top, key_prefix);
        }

        private static GLib.Object[] items_of (BranchTreeNode node, string key_prefix) {
            var items = new Gee.ArrayList<GLib.Object> ();
            foreach (var child in node.folders.values) {
                var store = new GLib.ListStore (typeof (GLib.Object));
                store.splice (0, 0, items_of (child, key_prefix));
                items.add (new BranchFolderRow (child.label, key_prefix + child.path, store, child.count));
            }
            foreach (var leaf in node.leaves) {
                items.add (leaf);
            }
            return items.to_array ();
        }

        private void on_source_rebuilt () {
            rebuild ();
        }

        private void on_filter_changed () {
            filter_collapsed_keys.clear ();
            rebuild ();
        }

        private void on_recyclable_changed () {
            refresh_visibility ();
        }

        private void rebuild () {
            string needle = filter_text.strip ().casefold ();
            var locals = new Gee.ArrayList<BranchRow> ();
            string? head = null;
            for (uint i = 0; i < source.local_branches.get_n_items (); i++) {
                var br = (BranchRow) source.local_branches.get_item (i);
                locals.add (br);
                if (br.is_head) {
                    head = br.name;
                }
            }
            // A newly checked-out branch opens its folders once; the user may close them again.
            if (head != null && head != last_head) {
                string[] parts = head.split ("/");
                string path = "";
                for (int i = 0; i < parts.length - 1; i++) {
                    path = (path == "") ? parts[i] : path + "/" + parts[i];
                    expanded_keys.add ("local:" + path);
                }
            }
            last_head = head;

            int matched;
            var items = new Gee.ArrayList<GLib.Object> ();
            var local_items = build_tree (locals, "local:", "", needle, out matched);
            int total_matched = matched;
            if (!categories) {
                items.add_all_array (local_items);
            } else {
                if (graph_rows) {
                    items.add (new BranchGroupRow (BranchGroupKind.HEAD, "HEAD", -1, null, null, source.head_short_id));
                }
                if (needle == "" || matched > 0) {
                    var store = new GLib.ListStore (typeof (GLib.Object));
                    store.splice (0, 0, local_items);
                    /* TRANSLATORS: category row of the Branches panel; a count follows in brackets. */
                    items.add (new BranchGroupRow (BranchGroupKind.LOCAL, _("Local Branches"), matched, store));
                }
                for (uint i = 0; i < source.group_summaries.get_n_items (); i++) {
                    int n;
                    var grp = group_for ((BranchGroupRow) source.group_summaries.get_item (i), needle, out n);
                    if (grp != null) {
                        items.add (grp);
                        total_matched += n;
                    }
                }
                if (graph_rows) {
                    /* TRANSLATORS: switch row of the Branches panel: show unreachable commits in the graph. */
                    items.add (new BranchGroupRow (BranchGroupKind.RECYCLABLE, _("Recyclable Commits")));
                }
            }
            bool expandable = false;
            foreach (var it in items) {
                if (key_of (it) != null) {
                    expandable = true;
                    break;
                }
            }
            replacing_rows = true;
            root.splice (0, root.get_n_items (), items.to_array ());
            replacing_rows = false;
            has_expandable_roots = expandable;
            match_count = total_matched;
            refresh_visibility ();
            rebuilt ();
        }

        /* The category as this tree shows it (remotes and grouped tags as folders); null when the filter leaves it empty. */
        private BranchGroupRow? group_for (BranchGroupRow grp, string needle, out int matched) {
            matched = 0;
            var children = grp.children;
            if (children == null) {
                return grp;
            }
            var store = new GLib.ListStore (typeof (GLib.Object));
            switch (grp.kind) {
                case BranchGroupKind.WORKTREES:
                    for (uint i = 0; i < children.get_n_items (); i++) {
                        var wt = children.get_item (i) as WorktreeRow;
                        if (wt != null && (needle == "" || wt.display_name.casefold ().contains (needle))) {
                            store.append (wt);
                            matched++;
                        }
                    }
                    break;
                case BranchGroupKind.STASHES:
                    for (uint i = 0; i < children.get_n_items (); i++) {
                        var st = children.get_item (i) as StashRow;
                        if (st != null && (needle == "" || st.label.casefold ().contains (needle)
                                           || st.message.casefold ().contains (needle))) {
                            store.append (st);
                            matched++;
                        }
                    }
                    break;
                case BranchGroupKind.TAGS:
                    if (source.tag_grouping_enabled && source.tag_groups.get_n_items () > 0) {
                        for (uint i = 0; i < source.tag_groups.get_n_items (); i++) {
                            var tg = (TagGroupRow) source.tag_groups.get_item (i);
                            var sub = new GLib.ListStore (typeof (GLib.Object));
                            int n = 0;
                            foreach (var br in tg.items) {
                                if (needle == "" || br.name.casefold ().contains (needle)) {
                                    sub.append (br);
                                    n++;
                                }
                            }
                            if (n > 0) {
                                store.append (new BranchFolderRow (tg.name, "tag:" + tg.name, sub, n));
                                matched += n;
                            }
                        }
                    } else {
                        for (uint i = 0; i < children.get_n_items (); i++) {
                            var br = children.get_item (i) as BranchRow;
                            if (br != null && (needle == "" || br.name.casefold ().contains (needle))) {
                                store.append (br);
                                matched++;
                            }
                        }
                    }
                    break;
                default:
                    var rows = new Gee.ArrayList<BranchRow> ();
                    for (uint i = 0; i < children.get_n_items (); i++) {
                        var br = children.get_item (i) as BranchRow;
                        if (br != null) {
                            rows.add (br);
                        }
                    }
                    store.splice (0, 0, build_tree (rows, "remote:%s:".printf (grp.remote_name),
                                                    grp.remote_name + "/", needle, out matched));
                    break;
            }
            if (needle != "" && matched == 0) {
                return null;
            }
            string? subtitle = grp.kind == BranchGroupKind.REMOTE ? source.remote_url (grp.remote_name) : grp.subtitle;
            return new BranchGroupRow (grp.kind, grp.name, matched, store, grp.remote_name, subtitle);
        }

        /* Category boxes from the filter, folder boxes from their rows. */
        private void refresh_visibility () {
            var f = source.graph_filter;
            for (uint i = 0; i < root.get_n_items (); i++) {
                var item = root.get_item (i);
                var folder = item as BranchFolderRow;
                if (folder != null) {
                    int v, t;
                    folder.refresh_visibility (out v, out t);
                    continue;
                }
                var grp = item as BranchGroupRow;
                if (grp == null) {
                    continue;
                }
                bool all;
                bool mixed;
                switch (grp.kind) {
                    case BranchGroupKind.HEAD:
                        all = f.head_visible;
                        mixed = false;
                        break;
                    case BranchGroupKind.RECYCLABLE:
                        all = f.recyclable_visible;
                        mixed = false;
                        break;
                    case BranchGroupKind.WORKTREES:
                        all = false;
                        mixed = false;
                        break;
                    default:
                        string cat = grp.filter_category;
                        int total = source.category_total (grp.kind, grp.remote_name);
                        int visible = f.visible_count (cat, total);
                        // An empty category shows its default.
                        all = total == 0 ? f.category_default (cat) : visible == total;
                        mixed = visible > 0 && visible < total;
                        break;
                }
                if (grp.all_visible != all) {
                    grp.all_visible = all;
                }
                if (grp.mixed_visible != mixed) {
                    grp.mixed_visible = mixed;
                }
                if (grp.children != null) {
                    for (uint j = 0; j < grp.children.get_n_items (); j++) {
                        var sub = grp.children.get_item (j) as BranchFolderRow;
                        if (sub != null) {
                            int v, t;
                            sub.refresh_visibility (out v, out t);
                        }
                    }
                }
            }
        }
    }

    /** One stash entry. */
    public class StashRow : GLib.Object {
        public StashEntry entry { get; construct; }
        public string label { owned get { return "stash@{%d}".printf (entry.index); } }
        public string message { owned get { return entry.message; } }
        /** Shown in the graph. */
        public bool visible_in_graph { get; set; default = false; }

        public StashRow (StashEntry entry) {
            Object (entry: entry);
        }
    }

    /** Classified tag group for Tag-Grouping display. */
    public class TagGroupRow : GLib.Object {
        /** "Release", "Milestone", the fallback name. */
        public string name { get; construct; }
        public int count { get; construct; }
        /** "Release (3)". */
        public string label { owned get { return "%s (%d)".printf (name, count); } }
        public Gee.ArrayList<BranchRow> items { get; private set; default = new Gee.ArrayList<BranchRow> (); }

        public TagGroupRow (string name, Gee.List<BranchRow> tags) {
            Object (name: name, count: tags.size);
            items.add_all (tags);
        }
    }

    /** Worktree row item inside the Worktrees group (R12). */
    public class WorktreeRow : GLib.Object {
        public WorktreeInfo info { get; construct; }
        public bool is_current { get; construct; }
        public bool is_main { get; construct; }
        public bool is_agent_session { get; construct; }
        public string path { owned get { return info.path.get_path () ?? ""; } }
        public string display_name { get; construct; }
        public string badge_text { get; construct; }

        public WorktreeRow (WorktreeInfo info, bool is_current, bool is_main, bool is_agent_session) {
            string label = info.branch ?? (info.head != null ? info.head.short_hex () : "(detached)");
            string? p = info.path.get_path ();
            string base_name = (p != null) ? (GLib.Path.get_basename (p)) : "";
            string disp = base_name != "" ? "%s (%s)".printf (label, base_name) : label;
            string badge = is_agent_session ? "agent session"
                : (info.is_prunable ? "prunable" : (is_current ? "current" : ""));
            Object (
                info: info,
                is_current: is_current,
                is_main: is_main,
                is_agent_session: is_agent_session,
                display_name: disp,
                badge_text: badge
            );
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
        public bool tag_grouping_enabled { get; private set; default = false; }
        public GLib.ListStore stashes { get; private set; }
        public GLib.ListStore worktrees { get; private set; }
        /** One BranchGroupRow per remote, then Tags, Stashes and (with more than one) Worktrees. */
        public GLib.ListStore group_summaries { get; private set; }
        /** HEAD's commit id, 8 characters ("" when unborn). */
        public string head_short_id { get; private set; default = ""; }
        /** Position of the checked-out branch in local_branches (-1 when detached / unborn). */
        public int head_position { get; private set; default = -1; }
        public bool has_stashes { get; private set; default = false; }
        public bool has_local_changes { get; private set; default = false; }

        /** Which refs the graph shows; the rows' visible_in_graph mirror it. */
        public GraphRefFilter graph_filter { get; private set; }
        /** Where graph_filter is saved per repository; null keeps it for this view model only. */
        public GraphFilterStore? filter_store { get; construct; default = null; }
        /** graph_filter changed: the walk is different. */
        public signal void graph_visibility_changed ();
        /** local_branches or group_summaries were replaced. */
        public signal void lists_rebuilt ();

        /* Rows are being set from graph_filter: their notify must not write back. */
        private bool syncing_rows = false;
        /* graph_filter is being loaded from filter_store: nothing to save. */
        private bool loading_filter = false;
        private string filter_key = "";
        private string last_signature = "";
        private uint wt_idle_id = 0;
        private GLib.Cancellable? wt_cancel = null;
        private Gee.ArrayList<BranchGroupRow> cached_remote_tag_groups = new Gee.ArrayList<BranchGroupRow> ();
        private Gee.HashMap<string, string> remote_urls = new Gee.HashMap<string, string> ();
        private Gee.HashMap<string, int> remote_counts = new Gee.HashMap<string, int> ();

        public BranchesPanelViewModel (RepositorySession session, GraphFilterStore? filter_store = null) {
            Object (session: session, filter_store: filter_store);
        }

        construct {
            local_branches = new GLib.ListStore (typeof (BranchRow));
            remote_branches = new GLib.ListStore (typeof (BranchRow));
            tags = new GLib.ListStore (typeof (BranchRow));
            tag_groups = new GLib.ListStore (typeof (TagGroupRow));
            stashes = new GLib.ListStore (typeof (StashRow));
            worktrees = new GLib.ListStore (typeof (WorktreeRow));
            group_summaries = new GLib.ListStore (typeof (BranchGroupRow));
            graph_filter = new GraphRefFilter ();
            if (filter_store != null) {
                filter_key = GraphFilterStore.key_for (session.info);
                load_saved_filter ();
                graph_filter.changed.connect (save_filter);
                graph_filter.notify["recyclable-visible"].connect (save_filter);
                filter_store.state_changed.connect (on_store_changed);
            }
            graph_filter.changed.connect (on_filter_changed);
            sync_from_session ();
        }

        protected override void on_refs_changed () {
            rebuild ();
        }

        protected override void on_head_changed () {
            rebuild ();
            string id = (session.head != null && session.head.oid != null && !session.head.unborn)
                ? session.head.oid.short_hex (8) : "";
            if (id != head_short_id) {
                head_short_id = id;
                lists_rebuilt ();
            }
        }

        protected override void on_config_changed () {
            rebuild_tag_groups ();
            if (read_remote_urls ()) {
                lists_rebuilt ();
            }
        }

        /** The URL of a remote ("remote.<name>.url"), or null. */
        public string? remote_url (string? remote_name) {
            return remote_name != null ? remote_urls.get (remote_name) : null;
        }

        /** Refs (or stashes) in a category, ignoring any filter; for the category's tri-state box. */
        public int category_total (BranchGroupKind kind, string? remote_name = null) {
            switch (kind) {
                case BranchGroupKind.LOCAL: return (int) local_branches.get_n_items ();
                case BranchGroupKind.TAGS: return (int) tags.get_n_items ();
                case BranchGroupKind.STASHES: return (int) stashes.get_n_items ();
                case BranchGroupKind.REMOTE:
                    return (remote_name != null && remote_counts.has_key (remote_name)) ? remote_counts.get (remote_name) : 0;
                default: return 0;
            }
        }

        /* Re-reads remote.*.url; true when a URL changed. */
        private bool read_remote_urls () {
            var fresh = new Gee.HashMap<string, string> ();
            var cfg = session.config;
            if (cfg != null) {
                foreach (var e in cfg.entries) {
                    if (e.key.has_prefix ("remote.") && e.key.has_suffix (".url")
                        && e.key.length > "remote..url".length) {
                        string name = e.key.substring ("remote.".length, e.key.length - "remote.".length - ".url".length);
                        fresh.set (name, e.value);
                    }
                }
            }
            bool changed = fresh.size != remote_urls.size;
            if (!changed) {
                foreach (var e in fresh.entries) {
                    if (remote_urls.get (e.key) != e.value) {
                        changed = true;
                        break;
                    }
                }
            }
            remote_urls = fresh;
            return changed;
        }

        protected override void on_status_changed () {
            has_local_changes = (session.status != null && session.status.entries.size > 0);
        }

        protected override void on_stashes_changed () {
            var items = new Gee.ArrayList<GLib.Object> ();
            var live = new Gee.HashSet<string> ();
            for (uint i = 0; i < stashes.get_n_items (); i++) {
                ((StashRow) stashes.get_item (i)).notify["visible-in-graph"].disconnect (on_stash_visibility);
            }
            if (session.stashes != null) {
                foreach (var st in session.stashes) {
                    var row = new StashRow (st);
                    row.visible_in_graph = graph_filter.is_stash_visible (st);
                    row.notify["visible-in-graph"].connect (on_stash_visibility);
                    items.add (row);
                    live.add (GraphRefFilter.stash_key (st));
                }
                graph_filter.prune (live, true);
            }
            stashes.splice (0, stashes.get_n_items (), items.to_array ());
            has_stashes = (items.size > 0);
            rebuild_group_summaries ();
            lists_rebuilt ();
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
            disconnect_rows (remote_branches);
            disconnect_rows (tags);
            var live = new Gee.HashSet<string> ();
            foreach (var r in session.refs) {
                live.add (r.full_name);
            }
            graph_filter.prune (live, false);
            var local_rows = new Gee.ArrayList<GLib.Object> ();
            head_position = -1;
            for (int i = 0; i < local.size; i++) {
                var row = new BranchRow (local.get (i), (uint) i, i);
                row.visible_in_graph = graph_filter.is_visible (row.git_ref);
                row.notify["visible-in-graph"].connect (on_row_visibility);
                if (row.is_head) {
                    head_position = i;
                }
                local_rows.add (row);
            }
            local_branches.splice (0, local_branches.get_n_items (), local_rows.to_array ());
            var remote_items = rows_of (remote);
            if (remote_items.length > 0 || remote_branches.get_n_items () > 0) {
                remote_branches.splice (0, remote_branches.get_n_items (), remote_items);
            }
            if (tag_refs.size > 0 || tags.get_n_items () > 0) {
                tags.splice (0, tags.get_n_items (), rows_of (tag_refs));
            }

            var per_remote = new Gee.TreeMap<string, Gee.ArrayList<GLib.Object>> ();
            for (int i = 0; i < remote_items.length; i++) {
                var br = (BranchRow) remote_items[i];
                string name = br.git_ref.remote_name ?? "remote";
                var list = per_remote.get (name);
                if (list == null) {
                    list = new Gee.ArrayList<GLib.Object> ();
                    per_remote.set (name, list);
                }
                list.add (br);
            }
            var groups = new Gee.ArrayList<BranchGroupRow> ();
            remote_counts.clear ();
            foreach (var entry in per_remote.entries) {
                var store = new GLib.ListStore (typeof (BranchRow));
                store.splice (0, 0, entry.value.to_array ());
                remote_counts.set (entry.key, entry.value.size);
                groups.add (new BranchGroupRow (BranchGroupKind.REMOTE, entry.key, entry.value.size, store,
                                                entry.key, remote_url (entry.key)));
            }
            /* TRANSLATORS: category row of the Branches panel; a count follows in brackets. */
            groups.add (new BranchGroupRow (BranchGroupKind.TAGS, _("Tags"), tag_refs.size, tags));
            cached_remote_tag_groups = groups;
            rebuild_group_summaries ();
            if (tag_refs.size > 0 || tag_groups.get_n_items () > 0) {
                rebuild_tag_groups ();
            }
            lists_rebuilt ();
            schedule_worktrees_refresh ();
        }

        private void schedule_worktrees_refresh () {
            if (wt_idle_id != 0) {
                return;
            }
            wt_idle_id = GLib.Idle.add_full (GLib.Priority.DEFAULT_IDLE + 24, () => {
                wt_idle_id = 0;
                refresh_worktrees_async.begin ();
                return GLib.Source.REMOVE;
            });
        }

        public async void refresh_worktrees_async () {
            if (wt_cancel != null) {
                wt_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            wt_cancel = cancel;
            try {
                var list = yield session.backend.worktrees (session.info, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                string? cur_root = (session.info.work_tree ?? session.info.git_dir).get_path ();
                string cur_canon = (cur_root != null) ? PathUtil.canonical_path (cur_root) : "";
                var wt_rows = new Gee.ArrayList<GLib.Object> ();
                for (int i = 0; i < list.size; i++) {
                    var wt = list.get (i);
                    string p = wt.path.get_path () ?? "";
                    string canon = p != "" ? PathUtil.canonical_path (p) : "";
                    bool is_cur = (cur_canon != "" && canon == cur_canon);
                    bool is_agent = ("/nogit/worktrees/" in p) || ("\\nogit\\worktrees\\" in p);
                    wt_rows.add (new WorktreeRow (wt, is_cur, i == 0, is_agent));
                }
                worktrees.splice (0, worktrees.get_n_items (), wt_rows.to_array ());
                rebuild_group_summaries ();
                lists_rebuilt ();
            } catch (GLib.IOError.CANCELLED e) {
                // superseded
            } catch (GLib.Error e) {
                // ignore worktree query errors on damaged/bare repos
            }
        }

        private void rebuild_group_summaries () {
            var all_groups = new Gee.ArrayList<GLib.Object> ();
            foreach (var grp in cached_remote_tag_groups) {
                all_groups.add (grp);
            }
            /* TRANSLATORS: category row of the Branches panel; a count follows in brackets. */
            all_groups.add (new BranchGroupRow (BranchGroupKind.STASHES, _("Stashes"), (int) stashes.get_n_items (), stashes));
            if (worktrees.get_n_items () > 1) {
                /* TRANSLATORS: category row of the Branches panel; a count follows in brackets. */
                all_groups.add (new BranchGroupRow (BranchGroupKind.WORKTREES, _("Worktrees"),
                                                    (int) worktrees.get_n_items (), worktrees));
            }
            group_summaries.splice (0, group_summaries.get_n_items (), all_groups.to_array ());
        }

        public void rebuild_tag_groups () {
            var cfg = session.config;
            string? enabled_str = cfg != null ? cfg.get_string ("nogit.tagGroup.enabled") : null;
            bool enabled = (enabled_str != null && (enabled_str.down () == "true" || enabled_str == "1"));
            tag_grouping_enabled = enabled;
            if (!enabled) {
                tag_groups.remove_all ();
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
        }

        public static Gee.ArrayList<TagGroupRow> compute_tag_groups (
            GLib.ListStore tag_rows,
            string release_pattern,
            string milestone_pattern,
            string fallback_name
        ) {
            // Plain ifs, not ?: — valac before 0.56.19 rejects copying a PatternSpec out of one.
            GLib.PatternSpec? rel_spec = null;
            if (release_pattern.strip () != "") {
                rel_spec = new GLib.PatternSpec (release_pattern.strip ());
            }
            GLib.PatternSpec? mil_spec = null;
            if (milestone_pattern.strip () != "") {
                mil_spec = new GLib.PatternSpec (milestone_pattern.strip ());
            }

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
                out_groups.add (new TagGroupRow ("Release", rel_list));
            }
            if (mil_list.size > 0) {
                out_groups.add (new TagGroupRow ("Milestone", mil_list));
            }
            if (oth_list.size > 0) {
                string fb = fallback_name.strip () != "" ? fallback_name.strip () : "Other";
                out_groups.add (new TagGroupRow (fb, oth_list));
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

        private GLib.Object[] rows_of (Gee.List<Ref> refs) {
            var items = new GLib.Object[refs.size];
            for (int i = 0; i < refs.size; i++) {
                var row = new BranchRow (refs.get (i), (uint) i, i);
                row.visible_in_graph = graph_filter.is_visible (row.git_ref);
                row.notify["visible-in-graph"].connect (on_row_visibility);
                items[i] = row;
            }
            return items;
        }

        private void disconnect_rows (GLib.ListStore store) {
            for (uint i = 0; i < store.get_n_items (); i++) {
                ((BranchRow) store.get_item (i)).notify["visible-in-graph"].disconnect (on_row_visibility);
            }
        }

        private void on_row_visibility (GLib.Object obj, GLib.ParamSpec pspec) {
            if (syncing_rows) {
                return;
            }
            var row = (BranchRow) obj;
            graph_filter.set_ref_visible (row.git_ref, row.visible_in_graph);
        }

        private void on_stash_visibility (GLib.Object obj, GLib.ParamSpec pspec) {
            if (syncing_rows) {
                return;
            }
            var row = (StashRow) obj;
            graph_filter.set_stash_visible (row.entry, row.visible_in_graph);
        }

        /* The filter changed (perhaps a whole category): bring every row's box in line. */
        private void on_filter_changed () {
            syncing_rows = true;
            foreach (var store in new GLib.ListStore[] { local_branches, remote_branches, tags }) {
                for (uint i = 0; i < store.get_n_items (); i++) {
                    var row = (BranchRow) store.get_item (i);
                    bool v = graph_filter.is_visible (row.git_ref);
                    if (row.visible_in_graph != v) {
                        row.visible_in_graph = v;
                    }
                }
            }
            for (uint i = 0; i < stashes.get_n_items (); i++) {
                var row = (StashRow) stashes.get_item (i);
                bool v = graph_filter.is_stash_visible (row.entry);
                if (row.visible_in_graph != v) {
                    row.visible_in_graph = v;
                }
            }
            syncing_rows = false;
            graph_visibility_changed ();
        }

        private void load_saved_filter () {
            var saved = filter_store.load (filter_key);
            if (saved != null) {
                loading_filter = true;
                graph_filter.apply_json (saved);
                loading_filter = false;
            }
        }

        private void save_filter () {
            if (!loading_filter && filter_store != null) {
                filter_store.save (filter_key, graph_filter.to_json (), this);
            }
        }

        /* Another window of this repository changed the boxes: show the same. */
        private void on_store_changed (string key, GLib.Object? origin) {
            if (key == filter_key && origin != this) {
                load_saved_filter ();
            }
        }

        /** Shows or hides several branches or tags in the graph, redrawing it once. */
        public void set_visible_in_graph (Gee.List<BranchRow> rows, bool visible) {
            graph_filter.begin_batch ();
            foreach (var row in rows) {
                if (row.visible_in_graph != visible) {
                    row.visible_in_graph = visible;
                }
            }
            graph_filter.end_batch ();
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
            if (wt_idle_id != 0) {
                GLib.Source.remove (wt_idle_id);
                wt_idle_id = 0;
            }
            if (wt_cancel != null) {
                wt_cancel.cancel ();
                wt_cancel = null;
            }
            disconnect_rows (local_branches);
            disconnect_rows (remote_branches);
            disconnect_rows (tags);
            graph_filter.changed.disconnect (on_filter_changed);
            if (filter_store != null) {
                graph_filter.changed.disconnect (save_filter);
                graph_filter.notify["recyclable-visible"].disconnect (save_filter);
                filter_store.state_changed.disconnect (on_store_changed);
            }
            base.dispose_vm ();
        }
    }
}
