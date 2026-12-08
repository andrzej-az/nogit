using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * ViewModel for `dialog_git_flow` (`git_flow` screen): configures and initializes Git-Flow
     * branch roles and AVH prefixes via `.git/config`. No GTK.
     */
    public class GitFlowDialogViewModel : RepositoryViewModel {
        public Gee.ArrayList<string> master_candidates { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string> develop_candidates { get; private set; default = new Gee.ArrayList<string> (); }

        public string master_branch { get; set; default = "main"; }
        public string develop_branch { get; set; default = "develop"; }
        public string feature_prefix { get; set; default = "feature/"; }
        public string release_prefix { get; set; default = "release/"; }
        public string hotfix_prefix { get; set; default = "hotfix/"; }
        public string support_prefix { get; set; default = "support/"; }
        public string versiontag_prefix { get; set; default = ""; }
        public string develop_note { get; private set; default = ""; }
        public string? validation_error { get; private set; default = null; }
        public bool can_save { get; private set; default = true; }
        public bool saving { get; private set; default = false; }

        public GitFlowDialogViewModel (RepositorySession session) {
            Object (session: session);
            load_from_session ();
            notify["master-branch"].connect (revalidate);
            notify["develop-branch"].connect (revalidate);
            notify["feature-prefix"].connect (revalidate);
            notify["release-prefix"].connect (revalidate);
            notify["hotfix-prefix"].connect (revalidate);
            notify["support-prefix"].connect (revalidate);
            revalidate ();
        }

        private void load_from_session () {
            var cfg = GitFlowConfig.load (session);
            master_branch = cfg.master_branch;
            develop_branch = cfg.develop_branch;
            feature_prefix = cfg.prefix_feature;
            release_prefix = cfg.prefix_release;
            hotfix_prefix = cfg.prefix_hotfix;
            support_prefix = cfg.prefix_support;
            versiontag_prefix = cfg.prefix_versiontag;

            master_candidates.clear ();
            develop_candidates.clear ();
            var seen = new Gee.HashSet<string> ();
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && !seen.contains (rf.short_name)) {
                        seen.add (rf.short_name);
                        master_candidates.add (rf.short_name);
                        develop_candidates.add (rf.short_name);
                    }
                }
            }
            if (!(master_branch in seen)) {
                master_candidates.insert (0, master_branch);
            }
            if (!(develop_branch in seen)) {
                develop_candidates.add (develop_branch);
            }
        }

        private bool branch_exists (string name) {
            if (session.refs == null) return false;
            foreach (var rf in session.refs) {
                if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == name) {
                    return true;
                }
            }
            return false;
        }

        public void revalidate () {
            string m = master_branch.strip ();
            string d = develop_branch.strip ();
            if (m == "" || d == "") {
                validation_error = _("Production and development branch names cannot be empty.");
                can_save = false;
                return;
            }
            if (m == d) {
                validation_error = _("Production and development branches must be different.");
                can_save = false;
                return;
            }
            if (!branch_exists (m)) {
                validation_error = _("Production branch '%s' does not exist locally yet.").printf (m);
                can_save = false;
                return;
            }
            if (feature_prefix.strip () == "" || release_prefix.strip () == "" || hotfix_prefix.strip () == "") {
                validation_error = _("Feature, release, and hotfix prefixes cannot be empty.");
                can_save = false;
                return;
            }
            develop_note = branch_exists (d)
                ? _("Using existing '%s' branch.").printf (d)
                : _("Will create '%s' from '%s' on Save.").printf (d, m);
            validation_error = null;
            can_save = !saving;
        }

        public async bool save () {
            revalidate ();
            if (!can_save) {
                return false;
            }
            saving = true;
            can_save = false;
            var cfg = new GitFlowConfig () {
                master_branch = master_branch.strip (),
                develop_branch = develop_branch.strip (),
                prefix_feature = feature_prefix,
                prefix_release = release_prefix,
                prefix_hotfix = hotfix_prefix,
                prefix_support = support_prefix,
                prefix_versiontag = versiontag_prefix
            };
            var outcome = yield cfg.save_and_init (session);
            saving = false;
            if (outcome == null || !outcome.ok) {
                validation_error = (outcome != null && outcome.error != null)
                    ? outcome.error.message
                    : _("Failed to save Git-Flow configuration.");
                can_save = true;
                return false;
            }
            revalidate ();
            return true;
        }
    }
}
