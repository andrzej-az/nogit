using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.UI {

    public enum ErrorContext {
        REPO_OPEN,
        READ,
        USER_WRITE,
        BACKGROUND
    }

    public enum PresentedActionKind {
        NONE,
        REBUILD_INDEX,
        INITIALIZE_REPO,
        CHOOSE_ANOTHER,
        OPEN_PREFERENCES,
        SUBMODULE_URL_HELP
    }

    /**
     * Structured user-facing explanation and diagnostic copy payload derived from a
     * {@link GLib.Error} (typically {@link GitError}) and its {@link ErrorContext}.
     */
    public class PresentedError : GLib.Object {
        public ErrorContext context { get; construct; }
        public string title { get; construct; }
        public string message { get; construct; }
        public string details { get; construct; }
        public string copy_text { get; construct; }
        public PresentedActionKind action_kind { get; construct; default = PresentedActionKind.NONE; }
        public string? action_label { get; construct; default = null; }
        public string? found_git_version { get; construct; default = null; }

        public PresentedError (
            ErrorContext context,
            string title,
            string message,
            string details,
            string copy_text,
            PresentedActionKind action_kind = PresentedActionKind.NONE,
            string? action_label = null,
            string? found_git_version = null
        ) {
            Object (
                context: context,
                title: title,
                message: message,
                details: details,
                copy_text: copy_text,
                action_kind: action_kind,
                action_label: action_label,
                found_git_version: found_git_version
            );
        }
    }

    /** Test hook receiving presented error dialogs for inspection in tests. */
    public delegate void ErrorDialogTestHook (PresentedError error, Gtk.Window dialog);

    /**
     * Single presentation layer translating {@link GitError} codes and contexts into plain
     * user-facing explanations, next-step hints, and redacted diagnostic payloads for Copy Details.
     */
    public class ErrorPresenter : GLib.Object {

        private class DialogHookBox : GLib.Object {
            public ErrorDialogTestHook hook;

            public DialogHookBox (owned ErrorDialogTestHook hook) {
                this.hook = (owned) hook;
            }
        }

        private static DialogHookBox? dialog_hook = null;

        /** Registers a test hook called whenever {@link present_presented_dialog} opens a dialog. */
        public static void set_test_hook (owned ErrorDialogTestHook? hook) {
            dialog_hook = (hook == null) ? null : new DialogHookBox ((owned) hook);
        }

        public static PresentedError describe (
            GLib.Error err,
            ErrorContext context = ErrorContext.USER_WRITE,
            string? git_version = null,
            string? operation_title = null
        ) {
            string raw = err.message ?? _("Operation failed");
            string redacted = ErrorMapper.redact_text (raw);
            string? cmd = extract_command (redacted);
            string lower = redacted.ascii_down ();

            string title;
            string message;
            PresentedActionKind action_kind = PresentedActionKind.NONE;
            string? action_label = null;
            string? found_ver = null;

            if (err is GitError.GIT_NOT_FOUND) {
                title = _("Git Not Found");
                message = _("Git was not found. Install git 2.38 or later, or set its executable path in Preferences.");
                action_kind = PresentedActionKind.OPEN_PREFERENCES;
                action_label = _("Open Preferences…");
            } else if (err is GitError.UNSUPPORTED_VERSION) {
                found_ver = extract_version (redacted);
                title = _("Unsupported Git Version");
                if (found_ver != null) {
                    /* TRANSLATORS: First %s is the detected git version, second %s is the minimum supported version (e.g. 2.38). */
                    message = _("Found git %s, but NoGit requires git %s or later. Install git 2.38 or later.").printf (
                        found_ver, NoGit.Git.MIN_GIT_VERSION
                    );
                } else {
                    message = _("Found an older git version. Install git 2.38 or later.");
                }
                action_kind = PresentedActionKind.OPEN_PREFERENCES;
                action_label = _("Open Preferences…");
            } else if (err is GitError.NOT_A_REPOSITORY) {
                title = _("Not a Git Repository");
                message = _("This folder isn't a git repository.");
                action_kind = PresentedActionKind.INITIALIZE_REPO;
                action_label = _("Initialize…");
            } else if (err is GitError.PERMISSION) {
                title = _("Repository Is Read-Only");
                message = _("The repository is read-only (permission denied). Check file and directory permissions before modifying it.");
            } else if (err is GitError.CORRUPT) {
                if ("broken head" in lower) {
                    title = _("Broken HEAD");
                    message = _("The repository can't be opened because .git/HEAD is damaged or invalid.");
                    action_kind = PresentedActionKind.CHOOSE_ANOTHER;
                    action_label = _("Choose Another…");
                } else if ("index file" in lower || "bad index" in lower || "smaller than expected" in lower || "read-tree" in lower) {
                    title = _("Damaged Index");
                    message = _("The index is damaged. You can rebuild it from HEAD (git read-tree HEAD) without deleting working-tree files.");
                    action_kind = PresentedActionKind.REBUILD_INDEX;
                    action_label = _("Rebuild Index…");
                } else {
                    title = _("Corrupt or Missing Object");
                    string? short_oid = extract_short_oid (redacted);
                    if (short_oid != null) {
                        /* TRANSLATORS: %s is a truncated commit/object SHA. */
                        message = _("Object %s is missing or corrupt. Run `git fsck` in a terminal.").printf (short_oid);
                    } else {
                        message = _("A repository object is missing or corrupt. Run `git fsck` in a terminal.");
                    }
                }
            } else if (err is GitError.NOT_FOUND && "bad object" in lower) {
                title = _("Object Not Found");
                string? short_oid = extract_short_oid (redacted);
                if (short_oid != null) {
                    /* TRANSLATORS: %s is a truncated commit/object SHA. */
                    message = _("Object %s isn't in this repository. It may have been removed by a history rewrite; if it should exist, run `git fsck` in a terminal.").printf (short_oid);
                } else {
                    message = _("The requested object isn't in this repository. If it should exist, run `git fsck` in a terminal.");
                }
            } else if (err is GitError.BARE_REPOSITORY) {
                title = _("Bare Repository");
                message = _("This action requires a working tree and is not available in a bare repository.");
            } else if (err is GitError.CHECKED_OUT_ELSEWHERE) {
                title = _("Branch Open in Another Worktree");
                message = ErrorMapper.summary_of (redacted)
                    + "\n\n"
                    + _("A branch can be checked out in only one worktree at a time. Switch to that worktree, or check out the commit without a branch.");
            } else if (err is GitError.INDEX_LOCKED) {
                /* TRANSLATORS: %s is the failed operation name. */
                title = operation_title != null ? _("%s Failed").printf (operation_title) : _("Repository Index Locked");
                message = _("Another git process or stale index.lock file prevented updating the index.");
            } else if ("submodule" in lower && (cmd != null && "submodule" in cmd || "submodule url:" in lower || "unable to fetch in submodule" in lower)) {
                /* TRANSLATORS: %s is the failed operation name. */
                title = operation_title != null ? _("%s Failed").printf (operation_title) : _("Submodule Update Failed");
                string? bad_url = extract_submodule_url (redacted);
                if (bad_url != null && bad_url != "") {
                    /* TRANSLATORS: %s is the submodule URL that failed to clone or fetch. */
                    message = _("Submodule URL %s could not be resolved or cloned. Sync URLs (`git submodule sync`) or edit the URL in Repository Settings → Submodules.").printf (bad_url);
                } else {
                    message = _("Submodule initialization failed. Sync URLs from .gitmodules (`git submodule sync`) or edit the URL in Repository Settings → Submodules.");
                }
                action_kind = PresentedActionKind.SUBMODULE_URL_HELP;
                action_label = _("Sync URLs");
            } else {
                /* TRANSLATORS: %s is the failed operation name. */
                title = operation_title != null ? _("%s Failed").printf (operation_title) : default_title_for (context);
                message = ErrorMapper.summary_of (redacted);
            }

            string copy_text = build_copy_text (title, message, cmd, git_version, redacted);
            return new PresentedError (
                context, title, message, redacted, copy_text, action_kind, action_label, found_ver
            );
        }

        public static void copy_to_clipboard (string text) {
            var display = Gdk.Display.get_default ();
            if (display != null) {
                display.get_clipboard ().set_text (text);
            }
        }

        /**
         * Presents a modal error dialog with user-facing text, "Copy Details" (redacted command,
         * git version, and stderr), expandable Details, and optional Rebuild Index action.
         */
        public static Gtk.Window? present_dialog (
            Gtk.Window? parent,
            GLib.Error err,
            ErrorContext context = ErrorContext.USER_WRITE,
            string? git_version = null,
            string? operation_title = null,
            RepositoryOperations? ops = null
        ) {
            var pres = describe (err, context, git_version, operation_title);
            return present_presented_dialog (parent, pres, ops);
        }

        public static Gtk.Window present_presented_dialog (
            Gtk.Window? parent,
            PresentedError pres,
            RepositoryOperations? ops = null
        ) {
            var dlg = new Gtk.Window ();
            dlg.set_name ("error_presenter_dialog");
            dlg.set_title (pres.title);
            if (parent != null) {
                dlg.set_transient_for (parent);
                dlg.set_modal (true);
            }
            dlg.set_resizable (true);
            dlg.set_default_size (460, -1);
            dlg.add_css_class ("sg-dialog");

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            root.set_margin_top (18);
            root.set_margin_bottom (18);
            root.set_margin_start (18);
            root.set_margin_end (18);

            var title_lbl = new Gtk.Label (pres.title);
            title_lbl.set_name ("error_presenter_title");
            title_lbl.set_xalign (0);
            title_lbl.set_wrap (true);
            title_lbl.add_css_class ("sg-section-title");
            root.append (title_lbl);

            var msg_lbl = new Gtk.Label (pres.message);
            msg_lbl.set_name ("error_presenter_message");
            msg_lbl.set_xalign (0);
            msg_lbl.set_wrap (true);
            msg_lbl.set_selectable (true);
            msg_lbl.set_max_width_chars (65);
            root.append (msg_lbl);

            var expander = new Gtk.Expander (_("Details"));
            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.set_min_content_height (110);
            scrolled.set_max_content_height (240);
            scrolled.set_policy (Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);

            var tv = new Gtk.TextView ();
            tv.set_editable (false);
            tv.set_monospace (true);
            tv.set_wrap_mode (Gtk.WrapMode.WORD_CHAR);
            tv.get_buffer ().set_text (pres.copy_text, -1);
            scrolled.set_child (tv);
            expander.set_child (scrolled);
            root.append (expander);

            var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            btn_row.set_halign (Gtk.Align.END);

            var copy_btn = new Gtk.Button.with_label (_("Copy Details"));
            copy_btn.set_name ("error_presenter_copy_btn");
            string copy_payload = pres.copy_text;
            copy_btn.clicked.connect (() => {
                copy_to_clipboard (copy_payload);
            });
            btn_row.append (copy_btn);

            var dlg_ref = new WeakWindowRef (dlg);
            if (pres.action_kind == PresentedActionKind.REBUILD_INDEX && ops != null) {
                var rebuild_btn = new Gtk.Button.with_label (pres.action_label ?? _("Rebuild Index…"));
                rebuild_btn.set_name ("error_presenter_rebuild_index_btn");
                rebuild_btn.add_css_class ("destructive-action");
                var ops_ref = new WeakObjectRef (ops);
                var p_ref = parent != null ? new WeakWindowRef (parent) : null;
                rebuild_btn.clicked.connect (() => {
                    var w = dlg_ref.get_window ();
                    if (w != null) {
                        w.destroy ();
                    }
                    var o = ops_ref.get_obj () as RepositoryOperations;
                    var p = p_ref != null ? p_ref.get_window () : null;
                    if (o != null) {
                        confirm_rebuild_index.begin (p, o);
                    }
                });
                btn_row.append (rebuild_btn);
            } else if (pres.action_kind == PresentedActionKind.SUBMODULE_URL_HELP) {
                if (ops != null) {
                    var sync_btn = new Gtk.Button.with_label (_("Sync URLs"));
                    sync_btn.set_name ("error_presenter_sync_submodules_btn");
                    var ops_ref = new WeakObjectRef (ops);
                    sync_btn.clicked.connect (() => {
                        var w = dlg_ref.get_window ();
                        if (w != null) {
                            w.destroy ();
                        }
                        var o = ops_ref.get_obj () as RepositoryOperations;
                        if (o != null) {
                            o.submodule_sync.begin ();
                        }
                    });
                    btn_row.append (sync_btn);
                }
                if (parent != null) {
                    var edit_btn = new Gtk.Button.with_label (_("Edit URL…"));
                    edit_btn.set_name ("error_presenter_edit_submodule_url_btn");
                    var p_ref = new WeakWindowRef (parent);
                    edit_btn.clicked.connect (() => {
                        var w = dlg_ref.get_window ();
                        if (w != null) {
                            w.destroy ();
                        }
                        var p = p_ref.get_window ();
                        if (p != null) {
                            var settings_win = View.open_from (p, "repo_settings", true);
                            var rsv = (settings_win != null) ? (View.for_window (settings_win) as RepoSettingsView) : null;
                            if (rsv != null) {
                                rsv.select_tab ("submodules");
                            }
                        }
                    });
                    btn_row.append (edit_btn);
                }
            }

            var close_btn = new Gtk.Button.with_label (_("Close"));
            close_btn.set_name ("error_presenter_close_btn");
            close_btn.add_css_class ("suggested-action");
            close_btn.clicked.connect (() => {
                var w = dlg_ref.get_window ();
                if (w != null) {
                    w.destroy ();
                }
            });
            btn_row.append (close_btn);
            root.append (btn_row);

            dlg.set_child (root);
            dlg.set_default_widget (close_btn);
            Escape.close_on_escape (dlg);
            if (dialog_hook != null) {
                dialog_hook.hook (pres, dlg);
            }
            dlg.present ();
            return dlg;
        }

        public static async bool confirm_rebuild_index (Gtk.Window? parent, RepositoryOperations ops) {
            bool ok = yield Confirm.ask (
                parent,
                _("Rebuild Index?"),
                _("Run `git read-tree HEAD` to rebuild the damaged index from HEAD?\n\nWorking-tree files will not be deleted, but any previously staged changes in the damaged index will need to be staged again."),
                _("Rebuild Index"),
                _("Cancel")
            );
            if (!ok) {
                return false;
            }
            var res = yield ops.rebuild_index ();
            return res.ok;
        }

        public static string build_copy_text (
            string title,
            string message,
            string? command,
            string? git_version,
            string details
        ) {
            var sb = new GLib.StringBuilder ();
            sb.append ("Title: ");
            sb.append (title);
            sb.append_c ('\n');
            sb.append ("Message: ");
            sb.append (message);
            sb.append_c ('\n');
            if (command != null && command != "") {
                sb.append ("Command: ");
                sb.append (command);
                sb.append_c ('\n');
            }
            if (git_version != null && git_version != "") {
                sb.append ("Git: ");
                sb.append (git_version);
                sb.append_c ('\n');
            }
            sb.append ("Details:\n");
            sb.append (details);
            return sb.str;
        }

        private static string default_title_for (ErrorContext ctx) {
            switch (ctx) {
                case ErrorContext.REPO_OPEN: return _("Cannot Open Repository");
                case ErrorContext.READ: return _("Read Failed");
                case ErrorContext.BACKGROUND: return _("Background Refresh Failed");
                default: return _("Operation Failed");
            }
        }

        private static string? extract_command (string text) {
            string trimmed = text.strip ();
            int idx = trimmed.last_index_of (" (git ");
            if (idx >= 0 && trimmed.has_suffix (")")) {
                return trimmed.substring (idx + 2, trimmed.length - idx - 3);
            }
            return null;
        }

        private static string? extract_version (string text) {
            try {
                var re = new GLib.Regex ("\\b(\\d+\\.\\d+(?:\\.\\d+)?)\\b");
                GLib.MatchInfo mi;
                if (re.match (text, 0, out mi)) {
                    return mi.fetch (1);
                }
            } catch (GLib.RegexError e) {
                // ignore
            }
            return null;
        }

        private static string? extract_short_oid (string text) {
            try {
                var re = new GLib.Regex ("\\b([0-9a-fA-F]{7,64})\\b");
                GLib.MatchInfo mi;
                if (re.match (text, 0, out mi)) {
                    string full = mi.fetch (1);
                    return full.length > 7 ? full.substring (0, 7) : full;
                }
            } catch (GLib.RegexError e) {
                // ignore
            }
            return null;
        }

        private static string? extract_submodule_url (string text) {
            foreach (unowned string line in text.split ("\n")) {
                string t = line.strip ();
                if (t.has_prefix ("Submodule URL:")) {
                    return t.substring ("Submodule URL:".length).strip ();
                }
            }
            try {
                var re = new GLib.Regex ("((?:https?|ssh|git|file)://[^\\s'\">)]+)");
                GLib.MatchInfo mi;
                if (re.match (text, 0, out mi)) {
                    return mi.fetch (1);
                }
            } catch (GLib.RegexError e) {
                // ignore
            }
            return null;
        }
    }
}
