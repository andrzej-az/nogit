namespace NoGit.Services {
    /**
     * Serialized repository write or network job executed on {@link JobQueue}.
     */
    public abstract class OperationJob : Job {
        protected OperationJob (string title,
                                string? repo_key,
                                RefreshScope refresh_after,
                                bool user_visible = true,
                                JobKind kind = JobKind.WRITE) {
            base (title, kind, repo_key, user_visible);
            this.refresh_after = refresh_after;
        }
    }
}
