using NoGit.Core;
using NoGit.Git;

namespace NoGit.ViewModels {

    /**
     * Which refs the graph shows, chosen with the Branches panel's check boxes.
     *
     * Each category (local branches, one per remote, tags, stashes) has a default, and single
     * refs that differ from it are kept as exceptions. A category's tri-state therefore costs
     * O(exceptions), never a walk over thousands of tags. Category keys are "local", "tag",
     * "stash" and "remote:<name>"; exception keys are full ref names and "stash:<commit id>"
     * (stash@{n} numbers shift when a new stash is pushed, the commit id does not).
     */
    public class GraphRefFilter : GLib.Object {
        public const string LOCAL = "local";
        public const string TAG = "tag";
        public const string STASH = "stash";
        public const string REMOTE_PREFIX = "remote:";

        /** HEAD is a starting point of the walk. */
        public bool head_visible { get; set; default = true; }
        /** Recyclable commits are added to the graph. */
        public bool recyclable_visible { get; set; default = false; }
        public bool locals_default { get; set; default = true; }
        public bool tags_default { get; set; default = false; }
        public bool stashes_default { get; set; default = false; }
        /** Default for a remote with no entry of its own. */
        public bool remotes_default { get; set; default = true; }

        /** The walk changed (not emitted for recyclable_visible, which the graph follows itself). */
        public signal void changed ();

        private Gee.HashMap<string, bool> remote_defaults = new Gee.HashMap<string, bool> ();
        /* Exception key → category key. */
        private Gee.HashMap<string, string> exceptions = new Gee.HashMap<string, string> ();
        private int batch_depth = 0;
        private bool pending = false;

        construct {
            notify["head-visible"].connect (emit_changed);
            notify["locals-default"].connect (emit_changed);
            notify["tags-default"].connect (emit_changed);
            notify["stashes-default"].connect (emit_changed);
            notify["remotes-default"].connect (emit_changed);
        }

        // ---- keys ------------------------------------------------------------------------------

        /** The category of a local branch, remote branch or tag; null for any other ref. */
        public static string? category_of (Ref r) {
            switch (r.kind) {
                case RefKind.LOCAL_BRANCH: return LOCAL;
                case RefKind.TAG: return TAG;
                case RefKind.REMOTE_BRANCH: return REMOTE_PREFIX + (r.remote_name ?? "");
                default: return null;
            }
        }

        public static string remote_category (string remote_name) {
            return REMOTE_PREFIX + remote_name;
        }

        public static string stash_key (StashEntry s) {
            return "stash:" + s.oid.hex;
        }

        // ---- reading ---------------------------------------------------------------------------

        public bool category_default (string category) {
            if (category == LOCAL) {
                return locals_default;
            }
            if (category == TAG) {
                return tags_default;
            }
            if (category == STASH) {
                return stashes_default;
            }
            if (category.has_prefix (REMOTE_PREFIX)) {
                string name = category.substring (REMOTE_PREFIX.length);
                return remote_defaults.has_key (name) ? remote_defaults.get (name) : remotes_default;
            }
            return true;
        }

        /** Refs of `category` that differ from its default. */
        public int exception_count (string category) {
            int n = 0;
            foreach (var cat in exceptions.values) {
                if (cat == category) {
                    n++;
                }
            }
            return n;
        }

        /** Refs of a category with `total` refs that are shown. */
        public int visible_count (string category, int total) {
            int exc = int.min (exception_count (category), total);
            return category_default (category) ? total - exc : exc;
        }

        public bool is_visible (Ref r) {
            string? cat = category_of (r);
            if (cat == null) {
                return true;
            }
            return category_default (cat) != exceptions.has_key (r.full_name);
        }

        public bool is_stash_visible (StashEntry s) {
            return stashes_default != exceptions.has_key (stash_key (s));
        }

        /** Remote names with a default of their own. */
        public Gee.Map<string, bool> remote_default_map () {
            return remote_defaults.read_only_view;
        }

        /** Exception key → category key. */
        public Gee.Map<string, string> exception_map () {
            return exceptions.read_only_view;
        }

        /** Every category default on, stashes off, HEAD on, no exceptions: git's usual walk. */
        public bool is_default_walk () {
            if (!head_visible || !locals_default || !tags_default || stashes_default || !remotes_default) {
                return false;
            }
            foreach (var v in remote_defaults.values) {
                if (!v) {
                    return false;
                }
            }
            return exceptions.size == 0;
        }

        // ---- writing ---------------------------------------------------------------------------

        public void set_ref_visible (Ref r, bool visible) {
            string? cat = category_of (r);
            if (cat != null) {
                set_key_visible (r.full_name, cat, visible);
            }
        }

        public void set_stash_visible (StashEntry s, bool visible) {
            set_key_visible (stash_key (s), STASH, visible);
        }

        /** Shows or hides a whole category: sets its default and drops its exceptions. */
        public void set_category_visible (string category, bool visible) {
            begin_batch ();
            var drop = new Gee.ArrayList<string> ();
            foreach (var e in exceptions.entries) {
                if (e.value == category) {
                    drop.add (e.key);
                }
            }
            foreach (string k in drop) {
                exceptions.unset (k);
            }
            if (drop.size > 0) {
                emit_changed ();
            }
            if (category == LOCAL) {
                locals_default = visible;
            } else if (category == TAG) {
                tags_default = visible;
            } else if (category == STASH) {
                stashes_default = visible;
            } else if (category.has_prefix (REMOTE_PREFIX)) {
                string name = category.substring (REMOTE_PREFIX.length);
                if (category_default (category) != visible) {
                    remote_defaults.set (name, visible);
                    emit_changed ();
                }
            }
            end_batch ();
        }

        /** Shows only `refs` and `stash_entries`: every category off, HEAD off; emits changed once. */
        public void show_only (Gee.Collection<Ref> refs, Gee.Collection<StashEntry>? stash_entries = null) {
            begin_batch ();
            head_visible = false;
            locals_default = false;
            tags_default = false;
            stashes_default = false;
            remotes_default = false;
            remote_defaults.clear ();
            exceptions.clear ();
            foreach (var r in refs) {
                string? cat = category_of (r);
                if (cat != null) {
                    exceptions.set (r.full_name, cat);
                }
            }
            if (stash_entries != null) {
                foreach (var st in stash_entries) {
                    exceptions.set (stash_key (st), STASH);
                }
            }
            emit_changed ();
            end_batch ();
        }

        /** Restores a saved state; emits changed once. */
        public void load_state (bool head, bool recyclable, bool locals, bool tags, bool stashes, bool remotes,
                                Gee.Map<string, bool> remote_map, Gee.Map<string, string> exception_entries) {
            begin_batch ();
            head_visible = head;
            recyclable_visible = recyclable;
            locals_default = locals;
            tags_default = tags;
            stashes_default = stashes;
            remotes_default = remotes;
            remote_defaults.clear ();
            remote_defaults.set_all (remote_map);
            exceptions.clear ();
            exceptions.set_all (exception_entries);
            emit_changed ();
            end_batch ();
        }

        /** The state as JSON (GraphFilterStore's file format, without version and path). */
        public Json.Object to_json () {
            var o = new Json.Object ();
            o.set_boolean_member ("head", head_visible);
            o.set_boolean_member ("recyclable", recyclable_visible);
            var d = new Json.Object ();
            d.set_boolean_member ("local", locals_default);
            d.set_boolean_member ("tags", tags_default);
            d.set_boolean_member ("stashes", stashes_default);
            d.set_boolean_member ("remotes", remotes_default);
            var rd = new Json.Object ();
            foreach (var e in remote_defaults.entries) {
                rd.set_boolean_member (e.key, e.value);
            }
            d.set_object_member ("remote", rd);
            o.set_object_member ("defaults", d);
            var ex = new Json.Object ();
            foreach (var e in exceptions.entries) {
                ex.set_string_member (e.key, e.value);
            }
            o.set_object_member ("exceptions", ex);
            return o;
        }

        /** Restores a state written by to_json; missing or odd members keep their defaults. */
        public void apply_json (Json.Object o) {
            var d = json_object (o, "defaults");
            var rd = d != null ? json_object (d, "remote") : null;
            var ex = json_object (o, "exceptions");
            var remote_map = new Gee.HashMap<string, bool> ();
            if (rd != null) {
                foreach (string name in rd.get_members ()) {
                    var n = rd.get_member (name);
                    if (n.get_value_type () == typeof (bool)) {
                        remote_map.set (name, n.get_boolean ());
                    }
                }
            }
            var exc = new Gee.HashMap<string, string> ();
            if (ex != null) {
                foreach (string key in ex.get_members ()) {
                    var n = ex.get_member (key);
                    if (n.get_value_type () == typeof (string)) {
                        string cat = n.get_string ();
                        if (cat == LOCAL || cat == TAG || cat == STASH || cat.has_prefix (REMOTE_PREFIX)) {
                            exc.set (key, cat);
                        }
                    }
                }
            }
            load_state (
                json_bool (o, "head", true), json_bool (o, "recyclable", false),
                d != null ? json_bool (d, "local", true) : true,
                d != null ? json_bool (d, "tags", false) : false,
                d != null ? json_bool (d, "stashes", false) : false,
                d != null ? json_bool (d, "remotes", true) : true,
                remote_map, exc
            );
        }

        private static Json.Object? json_object (Json.Object o, string member) {
            if (!o.has_member (member)) {
                return null;
            }
            var n = o.get_member (member);
            return n.get_node_type () == Json.NodeType.OBJECT ? n.get_object () : null;
        }

        private static bool json_bool (Json.Object o, string member, bool fallback) {
            if (!o.has_member (member)) {
                return fallback;
            }
            var n = o.get_member (member);
            return (n.get_node_type () == Json.NodeType.VALUE && n.get_value_type () == typeof (bool))
                ? n.get_boolean () : fallback;
        }

        /**
         * Drops exceptions whose ref (or, with `stashes`, whose stash) no longer exists:
         * keys of that kind not in `live`.
         */
        public void prune (Gee.Set<string> live, bool stashes) {
            var drop = new Gee.ArrayList<string> ();
            foreach (var e in exceptions.entries) {
                if ((e.value == STASH) == stashes && !live.contains (e.key)) {
                    drop.add (e.key);
                }
            }
            foreach (string k in drop) {
                exceptions.unset (k);
            }
            // The walk does not change: a missing ref was not walked either way.
        }

        /** Groups several changes into one `changed` signal. */
        public void begin_batch () {
            batch_depth++;
        }

        public void end_batch () {
            if (batch_depth > 0) {
                batch_depth--;
            }
            if (batch_depth == 0 && pending) {
                pending = false;
                changed ();
            }
        }

        private void set_key_visible (string key, string category, bool visible) {
            bool want_exception = (visible != category_default (category));
            if (want_exception == exceptions.has_key (key)) {
                return;
            }
            if (want_exception) {
                exceptions.set (key, category);
            } else {
                exceptions.unset (key);
            }
            emit_changed ();
        }

        private void emit_changed () {
            if (batch_depth > 0) {
                pending = true;
            } else {
                changed ();
            }
        }

        // ---- walk ------------------------------------------------------------------------------

        /**
         * The walk for `refs` and `stashes`, or null for git's usual walk (`is_default_walk`).
         * A category shown whole becomes one flag; the rest are listed ref by ref.
         */
        public RefSelection? selection_for (Gee.List<Ref> refs, Gee.List<StashEntry>? stashes) {
            if (is_default_walk ()) {
                return null;
            }
            var sel = new RefSelection ();
            sel.head = head_visible;
            var exc_counts = new Gee.HashMap<string, int> ();
            foreach (var cat in exceptions.values) {
                exc_counts.set (cat, (exc_counts.has_key (cat) ? exc_counts.get (cat) : 0) + 1);
            }
            sel.branches = locals_default && !exc_counts.has_key (LOCAL);
            sel.tags = tags_default && !exc_counts.has_key (TAG);
            var whole_remotes = new Gee.HashSet<string> ();
            foreach (var r in refs) {
                string? cat = category_of (r);
                if (cat == null || (r.kind == RefKind.REMOTE_BRANCH && r.symref_target != null)) {
                    continue;
                }
                bool whole = category_default (cat) && !exc_counts.has_key (cat);
                if (whole) {
                    if (r.kind == RefKind.REMOTE_BRANCH && r.remote_name != null && !(r.remote_name in whole_remotes)) {
                        whole_remotes.add (r.remote_name);
                        sel.remotes.add (r.remote_name);
                    }
                    continue;
                }
                if (category_default (cat) != exceptions.has_key (r.full_name)) {
                    sel.tips.add (r.full_name);
                }
            }
            if (stashes != null) {
                foreach (var s in stashes) {
                    if (is_stash_visible (s)) {
                        sel.tips.add (s.oid.hex);
                    }
                }
            }
            return sel;
        }

        /** Is the commit HEAD points at a starting point of the walk? */
        public bool walks_head (HeadInfo? head) {
            if (head_visible) {
                return true;
            }
            if (head == null || head.detached || head.branch == null) {
                return false;
            }
            string full = "refs/heads/" + head.branch;
            return locals_default != exceptions.has_key (full);
        }
    }
}
