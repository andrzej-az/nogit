namespace NoGit.Core {

    public errordomain GitError {
        GIT_NOT_FOUND,        // git executable missing
        UNSUPPORTED_VERSION,  // git < MIN_GIT_VERSION
        NOT_A_REPOSITORY,
        BARE_REPOSITORY,      // operation needs a work tree
        NOT_FOUND,            // unknown revision / path / ref
        LOCKED,               // ref lock or non-index .lock exists
        INDEX_LOCKED,         // index.lock exists (retryable)
        NOTHING_TO_COMMIT,
        HOOK_FAILED,
        BRANCH_EXISTS,
        INVALID_REF_NAME,
        NOT_FULLY_MERGED,
        WOULD_OVERWRITE,
        STASH_CONFLICT,
        STASH_UNTRACKED_EXISTS,
        NOT_ON_BRANCH,
        SIGNING_FAILED,
        CONFLICT,             // unmerged entries prevent the operation (used from Stage 5)
        AUTH_FAILED,          // Stage 6
        HOST_KEY,             // Stage 6: SSH host key verification failed
        NETWORK,              // Stage 6
        REMOTE_NOT_FOUND,     // Stage 6: repository not found at remote
        NO_UPSTREAM,          // Stage 6: current branch has no upstream
        REJECTED_NON_FF,      // Stage 6: push rejected (fetch first / non-fast-forward / stale lease)
        REMOTE_REJECTED,      // Stage 6: push rejected by remote hook / protected branch
        NOT_FAST_FORWARD,     // Stage 6: merge --ff-only could not fast-forward
        MERGE_COMMIT_NEEDS_MAINLINE, // Stage 7: cherry-pick/revert of a merge commit without -m
        UNRELATED_HISTORIES,  // Stage 7: merge refused unrelated histories
        NOTHING_TO_CONTINUE,  // Stage 7: continue/skip/abort when no operation is in progress
        EXEC_FAILED,          // Stage 7: interactive rebase exec command failed
        UNMERGED_FILES,       // Stage 7: operation refused due to unmerged files
        WORKTREE_DIRTY,       // Stage 8: worktree has uncommitted changes
        CORRUPT,              // Stage 10: corrupt object / index / broken HEAD
        PERMISSION,           // Stage 10: permission denied / read-only repository
        VALIDATION,           // Stage 9: invalid submodule name / index conflict on add
        PARSE,                // unexpected git output (bug or unsupported format)
        TOO_LARGE,            // output exceeded RunOptions.max_output_bytes
        FAILED                // anything else; message carries stderr
    }
}
