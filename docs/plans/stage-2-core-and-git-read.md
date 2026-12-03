# Stage 2 — Core models + git CLI backend (read-only): implementation plan

**Date:** 2026-12-03
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 2
**Starts from:** Stage 1 layout (`src/{core,git,services,fixtures,viewmodels,ui,app}`), 36 green tests.
**Estimate:** 4–5 working days (steps 2.1–2.11 below).

---

## 1. Goal and scope

Read any real repository from Vala code, fully tested, without touching the UI.

**In scope**
- Immutable domain models in `NoGit.Core` (no GTK) and the `GitError` domain.
- `GitRunner`: async `git` subprocess execution with streaming, cancellation and error mapping.
- Pure parsers for every read command the UI needs (status, refs, log, commit details, diff,
  blame, blobs, stashes, reflog, config, conflicts, repository info).
- `GitBackend` interface + `CliBackend` implementation.
- `GraphLayout`: lane assignment for the commit graph, streaming-friendly.
- `FakeGitBackend` in `fixtures/` built from the existing sample data (for `--demo` and view-model
  tests in Stage 4).
- Test fixture repositories generated with real git, plus unit, integration and layering tests.
- Remove the temporary `viewmodels → fixtures` dependency from Stage 1.

**Out of scope (later stages)**
- Any write operation (stage, commit, fetch, …) → Stages 5–7. Only the `GitOperations` interface
  *declaration* is sketched here so Stage 5 does not reshape `GitBackend`.
- Repository sessions, watcher, job queue → Stage 3.
- Wiring the UI to real data, per-row graph rendering → Stage 4. `Renderers.draw_commit_graph`
  stays unchanged in this stage (the parent plan mentioned adapting it; that moves to Stage 4,
  where the graph becomes a virtualised list).
- libgit2 adapter → Stage 9 (optional).

**Exit criteria**
1. Integration tests read every fixture repository correctly through `CliBackend`.
2. Parser unit tests cover the edge cases in §6.2 (special paths, renames, copies, mode changes,
   binary files, empty repo, unborn branch, detached HEAD, bare repo, SHA-256 repo, conflicts).
3. `GraphLayout` tests pass for the topologies in §5.3, and streaming in batches gives the same rows
   as one pass.
4. Test executables for `core`/`git`/`fixtures` link **no GTK** (proves the layering).
5. `./ci.sh` green on the desktop and headless, Vala warnings fatal, `G_DEBUG=fatal-warnings`;
   visual suite unchanged.

---

## 2. Files to add or change

```text
src/core/
  meson.build                    + all files below
  app_info.vala                  (exists)
  errors.vala                    GitError domain + helpers
  oid.vala                       Oid value type (SHA-1 / SHA-256, short form, hash/equal)
  git_version.vala               GitVersion parse/compare
  models/repo_info.vala          RepoInfo, RepoState, HeadInfo
  models/signature.vala          Signature
  models/commit.vala             Commit, CommitDetails, FileChange, ChangeKind
  models/ref.vala                Ref, RefKind, UpstreamTrack
  models/status.vala             StatusSnapshot, BranchStatus, StatusEntry, FileStatus, ConflictKind
  models/diff.vala               FileDiff, Hunk, DiffLine, DiffLineKind
  models/blame.vala              BlameResult, BlameHunk, BlameCommit
  models/stash.vala              StashEntry
  models/reflog.vala             ReflogEntry
  models/config.vala             ConfigSnapshot, ConfigEntry, ConfigScope
  models/conflict.vala           ConflictSet, ConflictEntry, IndexStageEntry
  util/async_util.vala           run_in_thread<T>(), wait helpers for tests
  util/path_util.vala            C-style unquoting, UTF-8 validation of paths
src/git/
  meson.build                    + all files below
  git.vala                       (exists: MIN_GIT_VERSION)
  git_backend.vala               interfaces GitBackend, GitOperations (declared only), CommitSink
  queries.vala                   LogQuery, DiffSpec, BlameQuery, BlobSpec, StatusOptions
  cli/git_runner.vala            GitRunner, GitResult, RunOptions
  cli/record_reader.vala         NUL/LF record streaming over an InputStream
  cli/error_mapper.vala          exit code + stderr -> GitError
  cli/batch_reader.vala          long-lived `git cat-file --batch`
  cli/cli_backend.vala           CliBackend implements GitBackend
  parsers/repo_info_parser.vala
  parsers/status_v2_parser.vala
  parsers/refs_parser.vala
  parsers/log_parser.vala
  parsers/diff_tree_parser.vala  commit file list (raw + numstat)
  parsers/diff_parser.vala       unified diff -> FileDiff
  parsers/blame_parser.vala
  parsers/stash_parser.vala
  parsers/reflog_parser.vala
  parsers/config_parser.vala
  parsers/conflict_parser.vala
  graph/graph_row.vala           GraphRow, GraphEdge, EdgeKind
  graph/graph_layout.vala        GraphLayout (incremental)
src/fixtures/
  meson.build                    depends on nogit_git_dep (was core only)
  sample_data.vala               (unchanged; the UI still reads it until Stage 4)
  sample_repository.vala         SampleData -> core models (deterministic oids and dates)
  fake_git_backend.vala          FakeGitBackend implements GitBackend
src/viewmodels/
  meson.build                    drop nogit_fixtures_dep
  dialogs/commit_dialog_vm.vala  takes Gee.List<NoGit.Core.StatusEntry> (+ initial check state)
src/ui/views/dialogs/commit_dialog_view.vala   feeds the VM from SampleRepository
tests/
  meson.build                    + new executables (no GTK for core/git/fixtures tests)
  support/test_async.vala        run an async function to completion in a test
  support/repo_builder.vala      deterministic temp repositories (real git)
  test_core_models.vala
  test_git_parsers.vala          byte-string fixtures, no git needed
  test_graph_layout.vala
  test_git_runner.vala           real git: env, streaming, cancellation, errors, version
  test_cli_backend.vala          real git against every RepoBuilder scenario
  test_fake_backend.vala
  test_layering.vala             (meson-level) asserts no gtk in core/git/fixtures link deps
docs/plans/stage-2-core-and-git-read.md        this file
```

---

## 3. Core models (`NoGit.Core`)

Rules: GObject classes with construct-only properties (immutable), no GTK, no presentation
strings (no "Today 14:22", no colours). Collections are `Gee.List<T>` exposed read-only
(`.read_only_view`). Times are `GLib.DateTime` (UTC + original offset kept in `Signature`).

```vala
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

    public struct Oid {                     // value type, cheap to copy
        public string hex;                  // lowercase, 40 (sha1) or 64 (sha256) chars
        public static Oid? parse (string s);
        public string short_hex (int len = 8);
        public bool is_null ();             // all zeros (used by porcelain for "no object")
        public static uint hash (Oid? o); public static bool equal (Oid? a, Oid? b);
    }

    public class Signature : Object { name; email; DateTime when; }   // when keeps tz offset

    public enum RepoState { CLEAN, MERGING, REBASING, REBASE_INTERACTIVE, APPLYING_MAILBOX,
                            CHERRY_PICKING, REVERTING, BISECTING }
    public class HeadInfo : Object { string? branch /* short name, null when detached */;
                                     Oid? oid /* null when unborn */; bool detached; bool unborn; }
    public class RepoInfo : Object { File? work_tree /* null for bare */; File git_dir;
                                     File common_dir; bool is_bare; string object_format;
                                     bool is_worktree /* linked worktree */; }

    public enum RefKind { LOCAL_BRANCH, REMOTE_BRANCH, TAG, STASH, NOTE, OTHER }
    public class UpstreamTrack : Object { string upstream_ref; int ahead; int behind; bool gone; }
    public class Ref : Object { string full_name; string short_name; RefKind kind;
                                Oid target /* tag object for annotated tags */;
                                Oid peeled /* commit the ref finally points at */;
                                bool is_head; string? symref_target; UpstreamTrack? upstream;
                                string? remote_name /* for REMOTE_BRANCH */; }

    public class Commit : Object { Oid oid; Gee.List<Oid> parents; Signature author;
                                   Signature committer; string subject;
                                   bool is_merge { get { return parents.size > 1; } } }
    public enum ChangeKind { ADDED, MODIFIED, DELETED, RENAMED, COPIED, TYPE_CHANGED, UNMERGED, UNKNOWN }
    public class FileChange : Object { ChangeKind kind; string path; string? old_path;
                                       int similarity /* R/C score, -1 otherwise */;
                                       int additions; int deletions /* -1 for binary */;
                                       bool binary; string old_mode; string new_mode; }
    public class CommitDetails : Object { Commit commit; string message /* full %B */;
                                          string body; Gee.List<FileChange> changes;
                                          Oid? diff_parent /* parent used for the file list */; }

    public enum FileStatus { UNMODIFIED, MODIFIED, TYPE_CHANGED, ADDED, DELETED, RENAMED,
                             COPIED, UNMERGED, UNTRACKED, IGNORED }
    public enum ConflictKind { NONE, BOTH_DELETED, ADDED_BY_US, DELETED_BY_THEM, ADDED_BY_THEM,
                               DELETED_BY_US, BOTH_ADDED, BOTH_MODIFIED }   // DD AU UD UA DU AA UU
    public class StatusEntry : Object { string path; string? orig_path; FileStatus index_status;
                                        FileStatus worktree_status; ConflictKind conflict;
                                        bool is_submodule; int similarity;
                                        bool staged { get; }   // index_status != UNMODIFIED
                                        bool unstaged { get; } }
    public class BranchStatus : Object { Oid? oid; string? head /* null = detached */;
                                         string? upstream; int ahead; int behind; int stash_count; }
    public class StatusSnapshot : Object { BranchStatus branch; Gee.List<StatusEntry> entries; }

    public enum DiffLineKind { CONTEXT, ADDED, REMOVED, NO_NEWLINE_MARKER }
    public class DiffLine : Object { DiffLineKind kind; int old_line /* -1 if none */;
                                     int new_line; string text /* without +/-/space prefix */; }
    public class Hunk : Object { int old_start; int old_count; int new_start; int new_count;
                                 string header /* text after @@ ... @@ */; Gee.List<DiffLine> lines; }
    public class FileDiff : Object { string? old_path; string? new_path; ChangeKind kind;
                                     string? old_mode; string? new_mode; int similarity;
                                     bool binary; bool truncated; Gee.List<Hunk> hunks; }

    public class BlameCommit : Object { Oid oid; Signature author; Signature committer;
                                        string summary; string? previous_path; Oid? previous_oid;
                                        bool boundary; }
    public class BlameHunk : Object { BlameCommit commit; string orig_path; int orig_line;
                                      int final_line; int line_count; }
    public class BlameResult : Object { Gee.List<BlameHunk> hunks; Gee.List<string> lines; }

    public class StashEntry : Object { int index; Oid oid; string message; DateTime when; }
    public class ReflogEntry : Object { Oid new_oid; Oid? old_oid; string selector /* HEAD@{3} */;
                                        string message; Signature committer; }
    public enum ConfigScope { SYSTEM, GLOBAL, LOCAL, WORKTREE, COMMAND, UNKNOWN }
    public class ConfigEntry : Object { ConfigScope scope; string origin; string key; string? value; }
    public class ConfigSnapshot : Object { Gee.List<ConfigEntry> entries;
                                           string? get_string (string key) /* last wins */;
                                           bool get_bool (string key, bool fallback);
                                           Gee.List<string> get_all (string key); }
    public class IndexStageEntry : Object { string mode; Oid oid; }
    public class ConflictEntry : Object { string path; IndexStageEntry? base_entry;
                                          IndexStageEntry? ours; IndexStageEntry? theirs; }
    public class ConflictSet : Object { Gee.List<ConflictEntry> entries; }

    public struct GitVersion { int major; int minor; int patch;
                               public static GitVersion? parse (string git_version_output);
                               public bool at_least (int major, int minor, int patch = 0); }
}
```

**Paths and encodings.** git writes paths as raw bytes. With `core.quotepath=off` and `-z`
they arrive unquoted. Paths are decoded as UTF-8; if invalid, `string.make_valid()` is used for
display and the raw bytes are kept in `StatusEntry.path_bytes` / `FileChange.path_bytes`
(`GLib.Bytes?`, null when valid UTF-8) so later write operations pass the exact bytes back.
Unified-diff headers can still be C-quoted (`"a/tab\there"`): `PathUtil.unquote_c()` handles them.
Commit text is requested with `--encoding=UTF-8`.

---

## 4. Git runner (`NoGit.Git`)

### 4.1 API

```vala
public class RunOptions : Object {
    public bool optional_locks { get; set; default = false; }  // false -> GIT_OPTIONAL_LOCKS=0
    public uint64 max_output_bytes { get; set; default = 256 * 1024 * 1024; }
    public Bytes? stdin_bytes { get; set; }
    public int[] ok_exit_codes { get; set; }   // e.g. {0, 1} for `diff --exit-code` style
}
public class GitResult : Object { int exit_status; Bytes stdout_bytes; string stderr_text;
                                  string stdout_text { owned get; } }

public class GitRunner : Object {
    public string git_path { get; construct; }                       // default: found in PATH
    public GitRunner (string? git_path = null);
    public async GitVersion version (Cancellable? c) throws GitError;   // cached after first call
    public async void ensure_supported (Cancellable? c) throws GitError; // >= 2.38 else UNSUPPORTED_VERSION
    public async GitResult run (File? cwd, string[] args, RunOptions? opts, Cancellable? c) throws GitError;
    /* Streams stdout records split at `delimiter` ('\0' or '\n') to `sink` in batches; returns when
       git exits. stderr is collected and mapped on failure. */
    public async void stream (File? cwd, string[] args, uint8 delimiter, RecordSink sink,
                              RunOptions? opts, Cancellable? c) throws GitError;
    public BatchReader open_batch (File cwd) throws GitError;  // `git cat-file --batch`
}
public interface RecordSink : Object { public abstract void records (string[] batch) throws GitError; }
```

### 4.2 Process setup (every invocation)

- `GLib.SubprocessLauncher` with flags `STDOUT_PIPE | STDERR_PIPE` (+ `STDIN_PIPE` when needed),
  `cwd` = work tree (or git dir for bare repos).
- Environment: copy of the app environment, then
  - **unset** `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY`,
    `GIT_ALTERNATE_OBJECT_DIRECTORIES`, `GIT_NAMESPACE`, `GIT_CEILING_DIRECTORIES`
    (the app may be started from a git hook or a terminal inside another repo),
  - `LC_ALL=C` and `LANGUAGE=` (stable English messages for error mapping; paths stay raw bytes),
  - `GIT_TERMINAL_PROMPT=0` (never block on a credential prompt; Stage 6 adds askpass),
  - `GIT_OPTIONAL_LOCKS=0` unless `opts.optional_locks`,
  - `GIT_PAGER=cat`, `PAGER=cat`, `GIT_EDITOR=:` (defensive; read commands never need them).
- Leading arguments: `--no-pager -c core.quotepath=off -c color.ui=false -c log.showSignature=false
  -c core.fsmonitor=` is **not** forced (respect user fsmonitor). Diff commands also pass
  `--no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ --no-relative` so user diff config
  (`diff.noprefix`, `diff.mnemonicPrefix`, external tools) cannot change the format.
- Reading: `DataInputStream.read_upto_async (delimiter)` + `read_byte` loop; records are pushed to
  the sink in batches of 512 (or when the stream pauses) so the main loop stays responsive.
  stderr is read concurrently (otherwise a full stderr pipe can deadlock git).
- Cancellation: on `Cancellable.cancelled` send SIGTERM (`send_signal (15)`), then
  `force_exit ()` after 2 s; the method throws `IOError.CANCELLED`.
- Output cap: exceeding `max_output_bytes` kills git and throws `GitError.TOO_LARGE`
  (diff of huge files; the UI offers "show anyway" in Stage 9).
- Debug: `NOGIT_DEBUG=git` logs `git <args>` with duration and exit code via `GLib.debug`.

### 4.3 Error mapping (`ErrorMapper.map (int exit_status, string stderr, string[] args)`)

| stderr contains (LC_ALL=C) | GitError |
|---|---|
| `not a git repository` | NOT_A_REPOSITORY |
| `this operation must be run in a work tree` | BARE_REPOSITORY |
| `unknown revision or path`, `bad revision`, `ambiguous argument`, `does not exist in`, `Not a valid object name`, `no such path` | NOT_FOUND |
| `index.lock': File exists`, `Unable to create '.*\.lock'`, `cannot lock ref` | LOCKED |
| `Authentication failed`, `could not read Username`, `Permission denied (publickey` | AUTH_FAILED |
| `Could not resolve host`, `Connection timed out`, `unable to access` | NETWORK |
| spawn fails with `G_SPAWN_ERROR_NOENT` | GIT_NOT_FOUND |
| anything else | FAILED, message = first stderr line(s), `args` appended for debugging |

The table lives in one place and has its own unit test with real stderr samples.

### 4.4 Batch reader

`git cat-file --batch -Z` stays running per repository: write `<rev>\0`, read
`<oid> <type> <size>\0` + `size` bytes + `\0`, or `<rev> missing\0` → `NOT_FOUND` (NUL framing so
paths containing newlines cannot desynchronise the stream). Requests are
queued (one in flight). `BatchReader.close()` ends stdin; closed automatically after 30 s idle
(Stage 3 ties it to the session lifetime).

---

## 5. Backend interface, commands and parsers

### 5.1 Interfaces

```vala
public interface CommitSink : Object { public abstract void commits (Gee.List<Commit> batch); }

public interface GitBackend : Object {
    public abstract async RepoInfo open (File path, Cancellable? c) throws Error;
    public abstract async HeadInfo head (RepoInfo r, Cancellable? c) throws Error;
    public abstract async RepoState state (RepoInfo r, Cancellable? c) throws Error;
    public abstract async StatusSnapshot status (RepoInfo r, StatusOptions o, Cancellable? c) throws Error;
    public abstract async Gee.List<Ref> refs (RepoInfo r, Cancellable? c) throws Error;
    public abstract async void log (RepoInfo r, LogQuery q, CommitSink sink, Cancellable? c) throws Error;
    public abstract async CommitDetails commit_details (RepoInfo r, Oid id, Cancellable? c) throws Error;
    public abstract async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, Cancellable? c) throws Error;
    public abstract async BlameResult blame (RepoInfo r, BlameQuery q, Cancellable? c) throws Error;
    public abstract async Bytes read_blob (RepoInfo r, BlobSpec spec, Cancellable? c) throws Error;
    public abstract async Gee.List<StashEntry> stashes (RepoInfo r, Cancellable? c) throws Error;
    public abstract async Gee.List<ReflogEntry> reflog (RepoInfo r, string refname, int max, Cancellable? c) throws Error;
    public abstract async ConflictSet conflicts (RepoInfo r, Cancellable? c) throws Error;
    public abstract async ConfigSnapshot config (RepoInfo r, Cancellable? c) throws Error;
}

/* Declared now so Stage 5 does not reshape GitBackend; no implementation in Stage 2. */
public interface GitOperations : Object { }
```

Query objects (`queries.vala`): `LogQuery { revisions (default: --all-like set: HEAD + branches +
remotes + tags), paths, max_count, skip, order (TOPO | DATE), first_parent, follow, author,
grep, since, until }`; `DiffSpec { kind (WORKTREE_VS_INDEX | INDEX_VS_HEAD | WORKTREE_VS_HEAD |
COMMIT | RANGE), oid_a, oid_b, paths, context_lines = 3, whitespace (NONE | IGNORE_ALL |
IGNORE_CHANGE | IGNORE_EOL), find_renames = true, max_bytes }`; `BlameQuery { path, revision
(null = working tree), line_range, ignore_whitespace, detect_moves (-M), detect_copies (-C,
count 0–3) }`; `BlobSpec { kind (WORKTREE | INDEX | INDEX_STAGE | REVISION), revision, path,
stage }`; `StatusOptions { untracked (NONE | NORMAL | ALL), ignored, show_stash = true }`.

### 5.2 Command → parser table (formats verified on git 2.56.1)

| Method | Command | Record format → parser notes |
|---|---|---|
| `open` | `rev-parse --path-format=absolute --git-dir --git-common-dir --is-bare-repository --show-object-format` then, if not bare, `rev-parse --show-toplevel` | One value per line. `--show-toplevel` fails (exit 128) in bare repos, so it is a second call. `--path-format=absolute` is required: `--git-common-dir` is relative otherwise. Linked worktree ⇔ git_dir ≠ common_dir. Not a repo → NOT_A_REPOSITORY. |
| `head` | `symbolic-ref -q HEAD` (exit 1 ⇒ detached) + `rev-parse -q --verify HEAD^{commit}` (exit 1 ⇒ unborn) | |
| `state` | no git call: checks `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `BISECT_LOG`, `rebase-merge/` (`interactive` file ⇒ REBASE_INTERACTIVE), `rebase-apply/` (`applying` ⇒ APPLYING_MAILBOX, else REBASING) in git_dir | |
| `status` | `status --porcelain=v2 -z --branch --show-stash --untracked-files=<mode> [--ignored=matching]` | NUL-separated. Headers `# branch.oid <oid>\|(initial)`, `# branch.head <name>\|(detached)`, `# branch.upstream <ref>`, `# branch.ab +A -B`, `# stash N`. Entries: `1 XY sub mH mI mW hH hI path`; `2 XY sub mH mI mW hH hI Xscore path` **followed by a separate NUL record with origPath**; `u XY sub m1 m2 m3 mW h1 h2 h3 path`; `? path`; `! path`. XY letters `. M T A D R C U` → FileStatus; unmerged XY → ConflictKind. `sub` = `N...` or `S<c><m><u>`. Paths may contain spaces: split only the fixed number of leading fields. |
| `refs` | `for-each-ref --format=%(refname)%00%(objectname)%00%(objecttype)%00%(*objectname)%00%(upstream)%00%(upstream:track,nobracket)%00%(HEAD)%00%(symref)` | Newline-separated records, NUL-separated fields (refnames cannot contain newlines). Track field: `ahead N`, `behind N`, `ahead N, behind M`, `gone` or empty. `%(*objectname)` is the peeled commit for annotated tags (`objecttype` = `tag`). `HEAD` field is `*` for the checked-out branch. Kind from prefix: `refs/heads/`, `refs/remotes/<remote>/`, `refs/tags/`, `refs/stash`, `refs/notes/`. `refs/remotes/*/HEAD` symrefs are kept with `symref_target`. |
| `log` | `log -z --encoding=UTF-8 --topo-order\|--date-order --format=%H%x00%P%x00%an%x00%ae%x00%at%x00%ad%x00%cn%x00%ce%x00%ct%x00%s --date=iso-strict [--max-count --skip --first-parent --follow --author --grep --since --until] <revs> [-- paths]` | With `-z` commits are NUL-separated and fields are NUL-separated, so the stream is a flat NUL token list read in groups of 10 fields. `%P` is space-separated (empty for roots). `%ad` (iso-strict) keeps the author's timezone offset. Streamed through `CommitSink` in batches of 512. |
| `commit_details` | `show -s -z --encoding=UTF-8 --format=<same fields>%x00%B <oid>` + `diff-tree -z -r -M --root --no-commit-id --raw --numstat [<first-parent>] <oid>` | diff-tree `-z`: raw records `:mA mB oA oB S` then path NUL (two paths for R/C); then numstat records `A\tD\tpath` or, for renames, `A\tD\t` NUL old NUL new. Binary numstat is `-\t-`. Merge commits list changes against the first parent (`diff_parent`). |
| `diff` | `diff --no-color --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ --no-relative -U<n> [-M] [-w\|-b\|--ignore-space-at-eol] [--cached] [a [b]] -- paths` (COMMIT kind: `diff-tree -p --diff-merges=first-parent --root <oid>`; plain `-p`, `-m` and `--first-parent` all give wrong output for merges) | Unified diff state machine: `diff --git`, `old/new mode`, `deleted/new file mode`, `similarity index`, `rename from/to`, `copy from/to`, `index a..b [mode]`, `Binary files ... differ`, `--- / +++` (C-quoted paths possible), `@@ -a,b +c,d @@ header`, `+ - space` lines, `\ No newline at end of file`. Hunk counts default to 1 when omitted. Lines keep `\r`. Output cap → `truncated = true`. |
| `blame` | `blame --porcelain [-w] [-M] [-C…] [-L a,b] [<rev>] -- path` (worktree: no rev; uses `--contents -` only in Stage 4 for unsaved editor text) | Porcelain: `<oid> <orig> <final> [<count>]` header, then key lines (`author`, `author-mail`, `author-time`, `author-tz`, `committer*`, `summary`, `previous <oid> <path>`, `boundary`, `filename`) only the first time a commit appears, then `\t<line>`. Commits cached by oid. |
| `read_blob` | batch reader: `HEAD:path`, `:0:path`, `:1:/:2:/:3:path`, `<rev>:path`; WORKTREE reads the file directly | Missing → NOT_FOUND. |
| `stashes` | `stash list -z --format=%gd%x00%H%x00%gs%x00%ct` | Groups of 4 tokens; `%gd` = `stash@{N}`. |
| `reflog` | `log -g -z --format=%H%x00%gd%x00%gs%x00%cn%x00%ce%x00%ct --max-count=N <ref>` | Old oid filled from the next entry. |
| `conflicts` | `ls-files -u -z` | `mode oid stage\tpath`, grouped by path into ConflictEntry. |
| `config` | `config -z --list --show-origin --show-scope` | Records: `scope` NUL `origin` NUL `key\nvalue` NUL (key without `\n` ⇒ value-less boolean key, value null). |
| `version` | `git version` | `git version 2.56.1[.vendor]` → GitVersion. |

### 5.3 Graph layout (`NoGit.Git.GraphLayout`)

Input: commits in topological order (as streamed by `log --topo-order`). Output: one `GraphRow`
per commit.

```vala
public enum EdgeKind { PASS_THROUGH, INTO_NODE, FROM_NODE }
public struct GraphEdge { public int from_lane; public int to_lane; public int color; public EdgeKind kind; }
//   PASS_THROUGH: top of row at from_lane -> bottom of row at to_lane (lane may shift by one)
//   INTO_NODE:    top at from_lane -> node centre        (children above that point here)
//   FROM_NODE:    node centre -> bottom at to_lane       (towards a parent)
public class GraphRow : Object { Oid oid; int lane; int color; Gee.List<GraphEdge?> edges;
                                 int lane_count /* width needed by this row */; bool is_merge; bool is_root; }

public class GraphLayout : Object {
    public Gee.List<GraphRow> add (Gee.List<Commit> batch);   // incremental, keeps state between batches
    public void reset ();
}
```

Algorithm (state: `lanes[]` = oid each lane is waiting for, or empty; `lane_color[]`):
1. Lanes waiting for this commit = its children's edges. Node lane = the leftmost of them; none
   (a branch tip) → first empty lane, else append. Every waiting lane gets an INTO_NODE edge;
   all but the node lane become empty.
2. First parent: if another lane already waits for it, add FROM_NODE to that lane and free the node
   lane (merge into existing line); else the node lane now waits for it (same colour).
3. Each further parent (merge): existing waiting lane → FROM_NODE to it; else take the first empty
   lane to the right of the node (or append), new colour, FROM_NODE edge.
4. Every other non-empty lane gets a PASS_THROUGH edge (same lane).
5. Trim trailing empty lanes. Colours: round-robin over 16 indices (matches the renderer's lane
   palette size), a new lane takes the least recently used index.
6. Root commits (no parents) free their lane.

Lanes keep their position (no compaction of holes) so lines stay vertical; holes are reused by
step 3. Performance target: 100 000 commits laid out in < 300 ms on this machine, O(commits ×
active lanes).

Tests (`test_graph_layout.vala`): linear history; branch + merge; two parallel branches; octopus
merge (3+ parents); criss-cross merge; multiple roots (orphan branch); a parent reached by two
children (lane join); merge whose second parent is already waiting; long-lived lane reused after
a hole; 50 concurrent lanes; determinism (same input ⇒ same rows); batches of 1, 7 and all give
identical rows; a commit whose parent is not in the stream (shallow/limited log) keeps a dangling
lane without crashing.

---

## 6. Tests

### 6.1 Infrastructure

- **`tests/support/test_async.vala`**: `TestAsync.run (owned AsyncFunc f)` runs a MainLoop until
  the async call completes or a 30 s timeout fails the test.
- **`tests/support/repo_builder.vala`**: synchronous helper (tests may block) creating repos in a
  temp dir, removed in teardown. Isolation env for every git call: `HOME=<tmp>`,
  `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_AUTHOR_/COMMITTER_NAME|EMAIL|DATE`
  (date advanced one minute per commit), `-c init.defaultBranch=main -c commit.gpgsign=false
  -c tag.gpgsign=false`. The backend under test runs with the same `HOME`/`GIT_CONFIG_*`.
- Meson: new test executables use `nogit_git_dep` / `nogit_fixtures_dep` only — no GTK. A meson
  check (`assert(not ... gtk4 in deps)` style, or a `test_layering` that runs `nm`/`ldd` on the
  test binaries and fails if `libgtk-4` is linked) guards the rule. Suite names: `unit` (parsers,
  models, layout), `git` (real git), existing suites unchanged.

### 6.2 RepoBuilder scenarios (each used by `test_cli_backend.vala`)

| Scenario | Content | Checks |
|---|---|---|
| `empty` | `git init`, no commits | open ok, head unborn, status empty, refs empty, log empty |
| `linear` | 5 commits on main | log order/fields, details file lists, diff of each commit |
| `branches_merge` | main + feature, merge commit, tag (annotated + lightweight), second remote branch | refs kinds/peeled/HEAD, merge `is_merge`, graph rows |
| `worktree_changes` | modified, staged, both, deleted, untracked, ignored, rename staged, type change (file→symlink), executable bit change | every status XY combination, diff WORKTREE_VS_INDEX / INDEX_VS_HEAD |
| `special_paths` | spaces, unicode (`žluťoučký.txt`), tab and newline in names, leading dash, `"quote"`, deep dirs, non-UTF-8 bytes (Latin-1 name) | status/diff/log `-- path` round-trip, quoting, `path_bytes` |
| `binary_and_large` | PNG blob, 5 MB text file, file without trailing newline, CRLF file | binary flags, numstat `-`, NO_NEWLINE_MARKER, `\r` kept, TOO_LARGE with small cap |
| `upstream` | bare remote, push, local ahead 2 / behind 1, gone upstream | `branch.ab`, track field ahead/behind/gone |
| `conflict_merge` | merge with UU, AA, DU conflicts in progress | state MERGING, conflict kinds, ls-files stages, blob read of :1/:2/:3 |
| `rebase_in_progress` | interactive rebase stopped at `edit`; second repo stopped at conflict in plain rebase | state REBASE_INTERACTIVE / REBASING |
| `cherry_pick_and_revert` | stopped cherry-pick, stopped revert | CHERRY_PICKING / REVERTING |
| `detached` | HEAD checked out at a tag | head detached, status head null |
| `stash` | 3 stashes incl. untracked | stash list order, messages |
| `bare` | `git init --bare` with pushed history | open: is_bare, work_tree null; status → BARE_REPOSITORY; log works |
| `linked_worktree` | `git worktree add` | open from worktree: is_worktree, common_dir |
| `submodule` | repo with one submodule, modified inside | status `is_submodule`, `S` field |
| `sha256` | `git init --object-format=sha256` | 64-char oids everywhere |
| `blame` | file edited by 3 authors, a moved block, a copied block | hunks, boundary, `previous`, -M/-C detection |
| `reflog` | resets and amends | entries, selectors |
| `not_a_repo` | plain directory | NOT_A_REPOSITORY |

### 6.3 Unit tests without git (`test_git_parsers.vala`, `test_core_models.vala`)

Byte-string fixtures written inline in the tests (with `\0`), one group per parser, including
malformed input → `GitError.PARSE` (never a crash or assertion). Models: `Oid` parse/short/equal,
`GitVersion` parse/compare (`2.38.0`, `2.56.1.windows.1`, `2.40.0-rc1`), `ConfigSnapshot`
last-wins and multi-value, `StatusEntry.staged/unstaged`, `PathUtil.unquote_c` (octal escapes,
`\t`, `\n`, `\"`, `\\`).

### 6.4 Runner tests (`test_git_runner.vala`)

Inherited `GIT_DIR` is ignored; `LC_ALL=C` effective; streaming of 50 000 records arrives in
order and in several batches; cancellation stops a long `git log` within 3 s and throws
`CANCELLED`; non-zero exit maps through ErrorMapper; missing executable → GIT_NOT_FOUND;
`ensure_supported` rejects a fake `git` script printing `git version 2.30.0`; stdin is passed
(`hash-object --stdin`); output cap → TOO_LARGE; batch reader returns blobs and `missing`.

---

## 7. Fixtures: `SampleRepository` and `FakeGitBackend`

- `SampleRepository` converts `SampleData` into core models: short SHAs become full oids by a
  deterministic expansion (sha1 of the short form), "Today 14:22"-style strings become fixed
  `DateTime`s relative to a constant "now" (2026-12-03 15:00 UTC), branch/tag tree → `Ref`s,
  local/staged files → `StatusEntry`s, diffs → `FileDiff`, blame lines → `BlameResult`.
- `FakeGitBackend` implements every `GitBackend` method from that data (async methods complete
  on an idle callback, so callers see real asynchrony), honours `LogQuery.max_count/skip/paths`,
  and can be told to fail (`fail_next (GitError)`) for view-model error tests in Stage 4.
- `test_fake_backend.vala`: every method returns data consistent with SampleData (counts, names),
  and `GraphLayout` over the fake log produces a row for every commit with a lane width no larger
  than the hand-made sample lanes need (a sanity check; exact lanes may differ from the drawing).

## 8. Remove `viewmodels → fixtures`

`CommitDialogViewModel` takes `Gee.List<NoGit.Core.StatusEntry>` for local and staged changes
(+ a set of initially unchecked paths). `CommitFileItem` is built from `StatusEntry` (icon name
chosen in the view from `FileStatus`, not in the view model). `CommitDialogView` gets its lists from
`SampleRepository` (the `ui` layer may use fixtures until Stage 4). `src/viewmodels/meson.build`
drops `nogit_fixtures_dep`. The commit dialog tests and visual baseline must stay unchanged.

---

## 9. Steps (in order)

| Step | Work | Done when | Est. |
|---|---|---|---|
| 2.1 | Core: `errors`, `oid`, `git_version`, `util/path_util`, `util/async_util`; meson updates; `test_core_models` | unit tests green, core links no GTK | 0.5 d |
| 2.2 | Core models (§3) | compiles, model unit tests | 0.5 d |
| 2.3 | `GitRunner`, `RecordReader`, `ErrorMapper`, `BatchReader`; `tests/support/*`; `test_git_runner` | runner tests green | 0.75 d |
| 2.4 | Parsers: repo info, status v2, refs, config, stash, reflog, conflicts + their unit tests | parser groups green | 0.5 d |
| 2.5 | Parsers: log, diff-tree, unified diff, blame + unit tests | parser groups green | 0.75 d |
| 2.6 | `GitBackend` + query types + `CliBackend` | compiles | 0.25 d |
| 2.7 | `RepoBuilder` scenarios (§6.2) + `test_cli_backend` | all scenarios green | 0.75 d |
| 2.8 | `GraphLayout` + `test_graph_layout` (+ perf check on a large repo via `NOGIT_BENCH_REPO`) | layout tests green, < 300 ms / 100k commits | 0.5 d |
| 2.9 | `SampleRepository`, `FakeGitBackend`, `test_fake_backend` | green | 0.5 d |
| 2.10 | Commit dialog VM on core types; drop `viewmodels → fixtures` | existing dialog tests + visual suite unchanged | 0.25 d |
| 2.11 | Docs (README layers table, git-backend.md Stage 2 result), `./ci.sh` desktop + headless | CI green | 0.25 d |

Each step ends with `meson test -C build` green; steps 2.4/2.5 and 2.8 are independent of each
other and can be done in either order once 2.2 is in.

---

## 10. Risks and decisions to confirm

| Topic | Decision / mitigation |
|---|---|
| Parsing on the main thread | Streaming in 512-record batches keeps frames under budget for logs; a single huge diff is parsed in `run_in_thread` (worker thread, results handed back with `Idle.add`). Measured in 2.8 on a large repo. |
| `LC_ALL=C` side effects | Only affects messages; paths/content are raw bytes. Commit text forced to UTF-8 with `--encoding`. |
| Non-UTF-8 paths | Display via `make_valid`, exact bytes kept in `path_bytes` (§3). Covered by `special_paths`. |
| `--topo-order` latency on huge repos without commit-graph | First rows can take seconds; Stage 4 shows a progress state; repo settings in Stage 9 offer `git commit-graph write`. `--date-order` stays available. |
| git version differences | Formats used are stable since 2.38 (minimum enforced). CI runs the system git (2.56); a second CI job with an older git (2.38 in a container) is a Stage 9 item. |
| Renderer adaptation | Deferred to Stage 4 (no UI changes in Stage 2); the fake-backend test checks the layout agrees with today's sample lanes. |
| `GitOperations` | Empty interface now; methods are added in Stage 5 with their jobs. |
