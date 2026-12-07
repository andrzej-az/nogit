using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    /**
     * Pure summary builder comparing refs before and after fetch/push operations.
     */
    public class RemoteSummaries : GLib.Object {

        public static string short_ref_name (string ref_name) {
            if (ref_name.has_prefix ("refs/heads/")) {
                return ref_name.substring ("refs/heads/".length);
            }
            if (ref_name.has_prefix ("refs/tags/")) {
                return ref_name.substring ("refs/tags/".length);
            }
            if (ref_name.has_prefix ("refs/remotes/")) {
                return ref_name.substring ("refs/remotes/".length);
            }
            return ref_name;
        }

        public static string summarize_push (
            PushResult? result,
            string remote,
            int commit_count = -1
        ) {
            string rname = remote.strip ();
            if (rname == "") {
                rname = "origin";
            }
            if (result == null || result.refs.size == 0) {
                return "Everything up to date";
            }

            PushRefResult? primary = null;
            int tags_pushed = 0;
            foreach (var r in result.refs) {
                if (r.dst.has_prefix ("refs/tags/")) {
                    if (r.flag == PushRefFlag.NEW || r.flag == PushRefFlag.FAST_FORWARD ||
                        r.flag == PushRefFlag.FORCED || r.flag == PushRefFlag.DELETED) {
                        tags_pushed++;
                    }
                    if (primary == null) {
                        primary = r;
                    }
                } else {
                    if (primary == null || primary.dst.has_prefix ("refs/tags/")) {
                        primary = r;
                    }
                }
            }
            if (primary == null) {
                primary = result.refs.get (0);
            }

            string dst_short = short_ref_name (primary.dst);
            string tag_suffix = "";
            if (!primary.dst.has_prefix ("refs/tags/") && tags_pushed > 0) {
                tag_suffix = (tags_pushed == 1) ? " (+ 1 tag)" : " (+ %d tags)".printf (tags_pushed);
            }

            switch (primary.flag) {
                case PushRefFlag.DELETED:
                    return "Deleted %s/%s".printf (rname, dst_short);
                case PushRefFlag.NEW:
                    if (primary.dst.has_prefix ("refs/tags/")) {
                        return "Pushed tag %s to %s".printf (dst_short, rname);
                    }
                    return "Created %s/%s%s".printf (rname, dst_short, tag_suffix);
                case PushRefFlag.UP_TO_DATE:
                    if (tags_pushed > 0) {
                        return tags_pushed == 1
                            ? "Pushed 1 tag to %s".printf (rname)
                            : "Pushed %d tags to %s".printf (tags_pushed, rname);
                    }
                    return "Everything up to date";
                case PushRefFlag.FAST_FORWARD:
                case PushRefFlag.FORCED:
                    if (commit_count > 0) {
                        return "Pushed %d %s to %s/%s%s".printf (
                            commit_count,
                            commit_count == 1 ? "commit" : "commits",
                            rname,
                            dst_short,
                            tag_suffix
                        );
                    }
                    return "Pushed to %s/%s%s".printf (rname, dst_short, tag_suffix);
                default:
                    return "Pushed to %s/%s%s".printf (rname, dst_short, tag_suffix);
            }
        }

        public static string summarize_fetch (
            Gee.List<Ref>? before,
            Gee.List<Ref>? after,
            string? remote
        ) {
            string prefix = (remote != null && remote.strip () != "")
                ? "refs/remotes/%s/".printf (remote.strip ())
                : "refs/remotes/";

            var old_map = new Gee.HashMap<string, string> ();
            var old_tags = new Gee.HashSet<string> ();
            if (before != null) {
                foreach (var rf in before) {
                    if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null && rf.full_name.has_prefix (prefix)) {
                        old_map.set (rf.full_name, rf.peeled.hex);
                    } else if (rf.kind == RefKind.TAG) {
                        old_tags.add (rf.full_name);
                    }
                }
            }

            int updated = 0;
            int added = 0;
            int new_tags = 0;
            var seen_after = new Gee.HashSet<string> ();
            if (after != null) {
                foreach (var rf in after) {
                    if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null && rf.full_name.has_prefix (prefix)) {
                        seen_after.add (rf.full_name);
                        if (!old_map.has_key (rf.full_name)) {
                            added++;
                        } else if (old_map.get (rf.full_name) != rf.peeled.hex) {
                            updated++;
                        }
                    } else if (rf.kind == RefKind.TAG && !old_tags.contains (rf.full_name)) {
                        new_tags++;
                    }
                }
            }

            int pruned = 0;
            foreach (string name in old_map.keys) {
                if (!seen_after.contains (name)) {
                    pruned++;
                }
            }

            if (updated == 0 && added == 0 && pruned == 0 && new_tags == 0) {
                return "Already up to date";
            }

            var parts = new Gee.ArrayList<string> ();
            if (updated > 0) {
                parts.add (updated == 1 ? "1 branch updated" : "%d branches updated".printf (updated));
            }
            if (added > 0) {
                parts.add ("%d new".printf (added));
            }
            if (pruned > 0) {
                parts.add ("%d pruned".printf (pruned));
            }
            if (new_tags > 0) {
                parts.add (new_tags == 1 ? "1 tag" : "%d tags".printf (new_tags));
            }
            string scope = (remote != null && remote.strip () != "") ? remote.strip () : "All remotes";
            return "%s: %s".printf (scope, string.joinv (", ", parts.to_array ()));
        }
    }
}
