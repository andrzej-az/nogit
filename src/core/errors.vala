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
        CONFLICT,             // unmerged entries prevent the operation
        AUTH_FAILED,          // authentication failed or was cancelled
        HOST_KEY,             // SSH host key verification failed
        NETWORK,              // could not reach the remote
        REMOTE_NOT_FOUND,     // repository not found at remote
        NO_UPSTREAM,          // current branch has no upstream
        REJECTED_NON_FF,      // push rejected (fetch first / non-fast-forward / stale lease)
        REMOTE_REJECTED,      // push rejected by remote hook / protected branch
        NOT_FAST_FORWARD,     // merge --ff-only could not fast-forward
        MERGE_COMMIT_NEEDS_MAINLINE, // cherry-pick/revert of a merge commit without -m
        UNRELATED_HISTORIES,  // merge refused unrelated histories
        NOTHING_TO_CONTINUE,  // continue/skip/abort when no operation is in progress
        EXEC_FAILED,          // interactive rebase exec command failed
        UNMERGED_FILES,       // operation refused due to unmerged files
        WORKTREE_DIRTY,       // worktree has uncommitted changes
        CHECKED_OUT_ELSEWHERE, // branch is checked out in another worktree
        CORRUPT,              // corrupt object / index / broken HEAD
        PERMISSION,           // permission denied / read-only repository
        VALIDATION,           // invalid submodule name / index conflict on add
        PARSE,                // unexpected git output (bug or unsupported format)
        TOO_LARGE,            // output exceeded RunOptions.max_output_bytes
        FAILED                // anything else; message carries stderr
    }
}
