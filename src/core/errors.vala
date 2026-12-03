namespace NoGit.Core {

    public errordomain GitError {
        GIT_NOT_FOUND,        // git executable missing
        UNSUPPORTED_VERSION,  // git < MIN_GIT_VERSION
        NOT_A_REPOSITORY,
        BARE_REPOSITORY,      // operation needs a work tree
        NOT_FOUND,            // unknown revision / path / ref
        LOCKED,               // index.lock or ref lock exists
        CONFLICT,             // unmerged entries prevent the operation (used from Stage 5)
        AUTH_FAILED,          // Stage 6
        NETWORK,              // Stage 6
        PARSE,                // unexpected git output (bug or unsupported format)
        TOO_LARGE,            // output exceeded RunOptions.max_output_bytes
        FAILED                // anything else; message carries stderr
    }
}
