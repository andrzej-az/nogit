namespace NoGit.Services {
    /**
     * Bitmask selecting which parts of a {@link RepositorySession} should be refreshed.
     */
    [Flags]
    public enum RefreshScope {
        NONE    = 0,
        HEAD    = 1 << 0,
        REFS    = 1 << 1,
        STATUS  = 1 << 2,
        STATE   = 1 << 3,
        CONFIG     = 1 << 4,
        STASHES    = 1 << 5,
        SUBMODULES = 1 << 6,
        ALL        = HEAD | REFS | STATUS | STATE | CONFIG | STASHES | SUBMODULES;

        /**
         * Maps a path relative to the git directory (e.g. ".git/index" -> "index")
         * to the {@link RefreshScope} invalidated by a change there.
         */
        public static RefreshScope for_git_path (string relative_path) {
            string rel = relative_path.replace ("\\", "/");
            while (rel.has_prefix ("./") || rel.has_prefix ("/")) {
                if (rel.has_prefix ("./")) {
                    rel = rel.substring (2);
                } else {
                    rel = rel.substring (1);
                }
            }
            if (rel == "" || rel.has_suffix (".lock")) {
                return NONE;
            }
            if (rel == "logs/refs/stash" || rel == "refs/stash") {
                return STASHES | REFS;
            }
            if (rel == "modules" || rel.has_prefix ("modules/")) {
                return classify_module_path (rel);
            }
            if (rel == "worktrees" || rel.has_prefix ("worktrees/")) {
                // A worktree's admin folder appearing or going away; never what happens inside one.
                string rest = rel.length > "worktrees/".length ? rel.substring ("worktrees/".length) : "";
                return ("/" in rest) ? NONE : REFS;
            }
            if (rel == "objects" || rel.has_prefix ("objects/") ||
                rel == "logs" || rel.has_prefix ("logs/") ||
                rel == "hooks" || rel.has_prefix ("hooks/") ||
                rel == "info" || rel.has_prefix ("info/") ||
                rel == "fsmonitor--daemon" || rel.has_prefix ("fsmonitor--daemon/") ||
                rel == "COMMIT_EDITMSG" || rel == "MERGE_MSG" ||
                rel == "TAG_EDITMSG" ||
                rel == "gc.log") {
                return NONE;
            }
            if (rel == "HEAD") {
                return HEAD | REFS | STATUS;
            }
            if (rel == "index") {
                return STATUS;
            }
            if (rel.has_prefix ("refs/") || rel == "packed-refs" ||
                rel == "FETCH_HEAD" || rel == "ORIG_HEAD") {
                return HEAD | REFS;
            }
            if (rel == "MERGE_HEAD" || rel == "CHERRY_PICK_HEAD" ||
                rel == "REVERT_HEAD" || rel == "BISECT_LOG" ||
                rel == "SQUASH_MSG" || rel == "AUTO_MERGE" ||
                rel == "sequencer" || rel.has_prefix ("sequencer/") ||
                rel.has_suffix ("_HEAD") || rel.has_prefix ("rebase-")) {
                return STATE | STATUS;
            }
            if (rel == "config" || rel.has_prefix ("config.")) {
                return CONFIG | REFS;
            }
            return NONE;
        }

        private static RefreshScope classify_module_path (string rel) {
            if (rel == "modules") {
                return NONE;
            }
            if ("/objects/" in rel || rel.has_suffix ("/objects") ||
                "/logs/" in rel || rel.has_suffix ("/logs") ||
                "/hooks/" in rel || rel.has_suffix ("/hooks") ||
                "/info/" in rel || rel.has_suffix ("/info") ||
                "/fsmonitor--daemon/" in rel ||
                rel.has_suffix ("/COMMIT_EDITMSG") || rel.has_suffix ("/MERGE_MSG") ||
                rel.has_suffix ("/TAG_EDITMSG") || rel.has_suffix ("/gc.log")) {
                return NONE;
            }
            if (rel.has_suffix ("/index")) {
                return SUBMODULES | STATUS;
            }
            if (rel.has_suffix ("/HEAD") || rel.has_suffix ("/packed-refs") ||
                rel.has_suffix ("/config") || "/refs/" in rel) {
                return SUBMODULES;
            }
            return NONE;
        }
    }
}
