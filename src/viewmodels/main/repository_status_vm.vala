using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Title, header and status bar of a repository window: the repository name, the checked-out
     * branch, how far it is from its upstream, a one-line summary and what the repository is
     * doing right now ("Ready", "Refreshing…", "Merge in progress", a refresh error).
     */
    public class RepositoryStatusViewModel : RepositoryViewModel {
        /** Folder name of the repository ("features-odyssey"). */
        public string repo_name { get; private set; default = ""; }
        /** "Ready", "Refreshing…", "Merge in progress — …", "Refresh failed: …". */
        public string activity_text { get; private set; default = "Ready"; }
        /** "▶ branch", or "HEAD 1a2b3c4d" when detached, "" when unborn. */
        public string head_pill_text { get; private set; default = ""; }
        /** "+5-1" against the upstream, "" when in sync or without one. */
        public string ahead_behind { get; private set; default = ""; }
        /** Commits to push ("" when none), for the Push button badge. */
        public string push_count_text { get; private set; default = ""; }
        /** Branch name for "Commit to:" (the short commit id when detached). */
        public string commit_branch { get; private set; default = ""; }
        /** "repo · HEAD 1a2b3c4d · 5 ahead, 1 behind" (or "· up to date", nothing without an upstream). */
        public string status_text { get; private set; default = ""; }

        public RepositoryStatusViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            var dir = session.info.work_tree ?? session.info.git_dir;
            repo_name = dir.get_basename () ?? "";
            session.notify["is-refreshing"].connect (on_refreshing_changed);
            notify["error-message"].connect (update_activity);
            update ();
            update_activity ();
        }

        public override void dispose_vm () {
            session.notify["is-refreshing"].disconnect (on_refreshing_changed);
            base.dispose_vm ();
        }

        /** Window title: "features-odyssey - NoGit (Log)". */
        public string title_for (string mode) {
            return "%s - NoGit (%s)".printf (repo_name, mode);
        }

        protected override void on_state_changed () {
            update_activity ();
        }

        private void on_refreshing_changed () {
            update_activity ();
        }

        private void update_activity () {
            string text;
            if (error_message != null) {
                text = "Refresh failed: " + error_message;
            } else {
                switch (session.state) {
                    case RepoState.MERGING: text = "Merge in progress"; break;
                    case RepoState.REBASING:
                    case RepoState.REBASE_INTERACTIVE: text = "Rebase in progress"; break;
                    case RepoState.APPLYING_MAILBOX: text = "Applying patches (git am)"; break;
                    case RepoState.CHERRY_PICKING: text = "Cherry-pick in progress"; break;
                    case RepoState.REVERTING: text = "Revert in progress"; break;
                    case RepoState.BISECTING: text = "Bisecting"; break;
                    default: text = session.is_refreshing ? "Refreshing…" : "Ready"; break;
                }
            }
            if (text != activity_text) {
                activity_text = text;
            }
        }

        protected override void on_head_changed () {
            update ();
        }

        protected override void on_refs_changed () {
            update ();
        }

        private void update () {
            var head = session.head;
            string repo = repo_name;
            if (head == null || head.oid == null) {
                head_pill_text = head != null && head.branch != null ? "▶ " + head.branch : "";
                commit_branch = head != null && head.branch != null ? head.branch : "";
                ahead_behind = "";
                push_count_text = "";
                status_text = repo;
                return;
            }
            string short_id = head.oid.short_hex ();
            head_pill_text = head.branch != null ? "▶ " + head.branch : "HEAD " + short_id;
            commit_branch = head.branch ?? short_id;

            UpstreamTrack? up = null;
            if (head.branch != null && session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.LOCAL_BRANCH && r.is_head) {
                        up = r.upstream;
                    }
                }
            }
            string tracking = "";
            if (up != null && !up.gone) {
                ahead_behind = Format.ahead_behind (up.ahead, up.behind);
                push_count_text = up.ahead > 0 ? up.ahead.to_string () : "";
                tracking = (up.ahead == 0 && up.behind == 0) ? " · up to date"
                    : " · %d ahead, %d behind".printf (up.ahead, up.behind);
            } else {
                ahead_behind = "";
                push_count_text = "";
                if (up != null) {
                    tracking = " · upstream gone";
                }
            }
            status_text = "%s · HEAD %s%s".printf (repo, short_id, tracking);
        }
    }

    /** Standard window: the repository status plus nothing mode-specific (modes have their own view models). */
    public class StandardWindowViewModel : RepositoryStatusViewModel {
        public StandardWindowViewModel (RepositorySession session) {
            Object (session: session);
        }
    }
}
