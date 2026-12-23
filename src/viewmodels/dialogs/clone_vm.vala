using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * ViewModel for `dialog_clone_wizard` (`clone_wizard` screen): URL & target directory validation,
     * suggested local clone directory, shallow/branch/submodule/credential-helper options, interactive
     * global `JobKind.NETWORK` execution with throttled progress & cancellation, and registry registration.
     */
    public class CloneViewModel : ViewModel {
        public AppServices services { get; construct; }

        public string default_clone_dir { get; set; default = ""; }
        public string url { get; set; default = ""; }
        public string target_dir { get; set; default = ""; }
        public string branch { get; set; default = ""; }
        public int depth { get; set; default = 0; }
        public bool include_submodules { get; set; default = true; }
        public bool fetch_all_heads_and_tags { get; set; default = true; }
        public bool configure_credential_helper { get; set; default = true; }

        public string? url_error { get; private set; default = null; }
        public string? target_error { get; private set; default = null; }
        public bool can_clone { get; private set; default = false; }

        public bool cloning { get; private set; default = false; }
        public bool can_cancel { get; private set; default = false; }
        public string clone_button_label { get; private set; default = ""; }
        public string progress_phase { get; private set; default = ""; }
        public string progress_detail { get; private set; default = ""; }
        public double progress_fraction { get; private set; default = -1.0; }
        public GLib.Error? last_error { get; private set; default = null; }
        public RepoInfo? cloned_info { get; private set; default = null; }

        public signal void clone_succeeded (RepoInfo info);

        private bool target_edited_manually = false;
        private bool syncing_target = false;
        private CloneJob? active_job = null;

        public CloneViewModel (AppServices services, string? default_dir = null) {
            Object (services: services);
            clone_button_label = _("Clone");
            progress_phase = _("Preparing clone…");
            default_clone_dir = (default_dir != null && default_dir.strip () != "")
                ? default_dir.strip ()
                : GLib.Path.build_filename (GLib.Environment.get_home_dir (), "Projects");
            notify["url"].connect (on_url_changed);
            notify["target-dir"].connect (on_target_changed);
            revalidate ();
        }

        public static string repo_name_from_url (string raw_url) {
            string u = raw_url.strip ();
            while ((u.has_suffix ("/") || (PathUtil.WINDOWS_PATHS && u.has_suffix ("\\"))) && u.length > 1) {
                u = u.substring (0, u.length - 1);
            }
            if (u.has_suffix (".git") && u.length > 4) {
                u = u.substring (0, u.length - 4);
            }
            int sep = u.last_index_of_char ('/');
            if (PathUtil.WINDOWS_PATHS) {
                sep = int.max (sep, u.last_index_of_char ('\\'));
            }
            int colon = u.last_index_of_char (':');
            int split = int.max (sep, colon);
            string tail = (split >= 0 && split < u.length - 1) ? u.substring (split + 1) : u;
            tail = tail.strip ();
            if (tail == "" || tail == "." || tail == ".." || "/" in tail) {
                return "";
            }
            return tail;
        }

        public static string? validate_target_dir (string raw_path) {
            string path = raw_path.strip ();
            if (path == "") {
                return "Choose a destination folder";
            }
            if (GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                if (!GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)) {
                    return "Destination path exists and is not a folder";
                }
                try {
                    var d = GLib.Dir.open (path);
                    if (d.read_name () != null) {
                        return "Destination directory already exists and is not empty";
                    }
                } catch (GLib.FileError e) {
                    return "Cannot open destination directory: %s".printf (e.message);
                }
            }
            return null;
        }

        public string suggested_target_for (string raw_url) {
            string name = repo_name_from_url (raw_url);
            if (name == "") {
                return default_clone_dir;
            }
            return GLib.Path.build_filename (default_clone_dir, name);
        }

        public void set_target_dir_from_browse (string path) {
            target_edited_manually = true;
            target_dir = path;
        }

        private void on_url_changed () {
            error_message = null;
            clone_button_label = _("Clone");
            if (!target_edited_manually) {
                syncing_target = true;
                target_dir = suggested_target_for (url);
                syncing_target = false;
            }
            revalidate ();
        }

        private void on_target_changed () {
            error_message = null;
            clone_button_label = _("Clone");
            if (!syncing_target) {
                string trimmed = target_dir.strip ();
                target_edited_manually = (trimmed != "" && trimmed != suggested_target_for (url));
            }
            revalidate ();
        }

        public void revalidate () {
            string trimmed_url = url.strip ();
            if (trimmed_url == "") {
                url_error = _("Enter a repository URL");
            } else {
                url_error = RefNameRules.validate_remote_url (trimmed_url);
            }
            target_error = validate_target_dir (target_dir);
            can_clone = !cloning && url_error == null && target_error == null;
        }

        public void cancel_clone () {
            if (active_job != null) {
                can_cancel = false;
                active_job.cancel ();
            }
        }

        public async RepoInfo? start_clone () {
            revalidate ();
            if (!can_clone) {
                if (url_error != null) {
                    error_message = url_error;
                } else if (target_error != null) {
                    error_message = target_error;
                }
                return null;
            }

            cloning = true;
            can_cancel = true;
            clone_button_label = _("Clone");
            error_message = null;
            last_error = null;
            cloned_info = null;
            progress_phase = "Connecting to remote…";
            progress_detail = "";
            progress_fraction = -1.0;
            revalidate ();

            var req = new CloneRequest () {
                url = url.strip (),
                directory = GLib.File.new_for_path (target_dir.strip ()),
                branch = (branch.strip () != "") ? branch.strip () : null,
                depth = (depth > 0) ? depth : 0,
                recurse_submodules = include_submodules,
                single_branch = !fetch_all_heads_and_tags,
                no_tags = !fetch_all_heads_and_tags
            };

            var job = new CloneJob (services.operations, req, services.credentials);
            active_job = job;

            var self_ref = GLib.WeakRef (this);
            ulong frac_sig = job.progress.notify["fraction"].connect (() => {
                var s = self_ref.get () as CloneViewModel;
                if (s != null && s.active_job != null) {
                    s.progress_fraction = s.active_job.progress.fraction;
                }
            });
            ulong msg_sig = job.progress.notify["message"].connect (() => {
                var s = self_ref.get () as CloneViewModel;
                if (s != null && s.active_job != null) {
                    string msg = s.active_job.progress.message.strip ();
                    if (msg != "") {
                        s.progress_phase = msg;
                    }
                }
            });

            GLib.SourceFunc resume = start_clone.callback;
            bool finished_flag = false;
            ulong done_sig = job.finished.connect ((_state) => {
                if (!finished_flag) {
                    finished_flag = true;
                    resume ();
                }
            });

            services.jobs.submit (job);
            if (!finished_flag) {
                yield;
            }

            job.progress.disconnect (frac_sig);
            job.progress.disconnect (msg_sig);
            job.disconnect (done_sig);
            active_job = null;

            RepoInfo? info = job.cloned_info;
            GLib.Error? err = job.clone_error;

            if (info != null && err == null) {
                if (configure_credential_helper && services.credentials != null) {
                    try {
                        yield services.credentials.configure_local_credential_helper (services.operations, info);
                    } catch (GLib.Error cfg_e) {
                        GLib.warning ("Could not set local credential.helper: %s", cfg_e.message);
                    }
                }
                string? reg_path = (info.work_tree ?? info.git_dir).get_path ();
                if (reg_path != null && reg_path != "") {
                    services.registry.add (reg_path);
                }
                cloned_info = info;
                cloning = false;
                can_cancel = false;
                revalidate ();
                clone_succeeded (info);
                return info;
            }

            cloning = false;
            can_cancel = false;
            last_error = err;
            if (err != null && !(err is GLib.IOError.CANCELLED)) {
                var synthetic = new OpOutcome (OpOutcomeKind.FAILED, "Clone", OpStatus.OK, err);
                synthetic.remote_url = req.url;
                var expl = RemoteCommands.explain_failure (synthetic);
                if (expl != null) {
                    error_message = expl.message;
                    if (expl.actions.size > 0) {
                        var act = expl.actions.get (0);
                        if (act.kind == RemoteErrorActionKind.TRY_AGAIN || act.kind == RemoteErrorActionKind.RETRY) {
                            clone_button_label = act.label;
                        }
                    }
                } else {
                    error_message = ErrorMapper.summary_of (err.message ?? "Clone failed");
                }
            } else if (err is GLib.IOError.CANCELLED) {
                error_message = _("Clone cancelled.");
            } else {
                error_message = _("Clone failed.");
            }
            revalidate ();
            return null;
        }

        private class CloneProgressBridge : GLib.Object, ProgressSink {
            private JobContext ctx;

            public CloneProgressBridge (JobContext ctx) {
                this.ctx = ctx;
            }

            public void report (string phase, double fraction, string detail) {
                string text = (detail.strip () != "") ? "%s %s".printf (phase, detail.strip ()) : phase;
                ctx.report_progress (fraction, text);
            }

            public void server_message (string line) {}
        }

        private class CloneJob : Job {
            private GitOperations ops;
            private CloneRequest req;
            private CredentialService? credentials;

            public RepoInfo? cloned_info { get; private set; default = null; }
            public GLib.Error? clone_error { get; private set; default = null; }

            public CloneJob (GitOperations ops, CloneRequest req, CredentialService? credentials) {
                base ("Cloning %s".printf (req.url), JobKind.NETWORK, null, true);
                this.ops = ops;
                this.req = req;
                this.credentials = credentials;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                string? token = null;
                NetworkEnv env = (credentials != null)
                    ? credentials.prepare_network_env (true, null, ctx.cancellable, out token)
                    : new NetworkEnv () { interactive = true };
                var sink = new CloneProgressBridge (ctx);
                try {
                    cloned_info = yield ops.clone (req, sink, ctx.cancellable, env);
                } catch (GLib.Error e) {
                    clone_error = e;
                    throw e;
                } finally {
                    if (credentials != null && token != null) {
                        credentials.askpass.revoke_token (token);
                    }
                }
            }
        }
    }
}
