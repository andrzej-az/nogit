# Stage 3 — Services layer: implementation plan

**Date:** 2026-12-03
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 3
**Starts from:** Stage 2 (core models, `GitBackend` + `CliBackend`, `FakeGitBackend`, 44 green tests).
**Estimate:** 4–5 working days (steps 3.1–3.11). The parent plan said 3 days; the extra time goes
to the watcher (ignore filtering, worktrees, polling fallback) and change detection.

---

## 1. Goal and scope

A **living model of an open repository**: it opens once, stays current when files or refs change
(from NoGit or from a terminal), and runs work through a queue that later stages can put write
operations into. Plus the app-wide services Stage 4 view models need: settings, the list of known
repositories, and a cache for immutable git data.

**In scope** (all in `NoGit.Services`, no GTK)
- `RepositorySession`: current `head`, `state`, `status`, `refs`, `stashes`, `config` of one repo,
  with change signals and coalesced, generation-checked refreshes.
- `SessionManager`: one shared, reference-counted session per repository.
- `RepositoryWatcher`: file monitoring of the git dir(s) and the work tree, ignore-aware,
  debounced, with a polling fallback.
- `JobQueue` / `Job` / `JobCenter`: per-repository queue (writes serial, reads parallel),
  progress, cancellation, history; watcher suppression while a write job runs.
- `RepositoryRegistry`: known repositories, groups, favourites, recent; JSON persistence;
  background discovery scan; missing-path detection.
- `SettingsService`: GSettings schema `dev.nogit.NoGit` with typed accessors and a safe fallback
  when the schema is not installed.
- `CachedGitBackend`: decorator caching immutable results (commit details, commit diffs, blame
  at a commit) in an LRU, with in-flight request sharing.
- `AppServices`: one object that owns all of the above; Stage 4 view models receive it.
- Small additions below the services layer: model equality (`core`), `GitBackend.close()`,
  `FakeGitBackend` call counting and delays (test support), `JsonStore` atomic file helper.

**Out of scope**
- UI wiring (status bar, jobs popover, repository list) → Stage 4.
- Real write jobs (commit, stage, …) → Stage 5; Stage 3 tests the queue with test jobs.
- Auto-fetch timer, credentials → Stage 6.
- `core.fsmonitor` integration → Stage 9 (we only respect it if the user enabled it; git uses it
  automatically inside `git status`).

**Exit criteria** (from the parent plan, made concrete)
1. Headless test: open a fixture repo, modify a file on disk → `status_changed` fires **exactly
   once** with the new entry, within debounce + 1 s.
2. Commit / branch / checkout made with the git CLI outside NoGit → the right signals fire
   (`refs_changed`, `head_changed`), and nothing fires for ignored files or `.lock` files.
3. Write jobs run strictly one at a time per repository; read jobs run in parallel (bounded);
   cancelling a queued or running job works; the watcher stays quiet while a write job runs and
   one refresh happens when it ends.
4. Opening the same repository twice returns the same session; releasing the last reference stops
   the watcher and the backend's batch reader.
5. Registry round-trips through JSON (atomic write, corrupt file → backup + empty registry);
   discovery finds repositories, worktrees and submodules under a root, skipping ignored trees.
6. Settings work with the compiled schema from the build dir, with the memory backend in tests,
   and fall back to defaults (no abort) when the schema is missing.
7. All new test executables link no GTK (layering test extended); `./ci.sh` green desktop and
   headless; visual suite unchanged.

---

## 2. Files to add or change

```text
data/
  dev.nogit.NoGit.gschema.xml          settings schema (§8)
  meson.build                          compile schemas into build/data, install schema
meson.build                            subdir('data'); schema dir passed to tests and ./nogit
nogit                                  wrapper: export GSETTINGS_SCHEMA_DIR=build/data if unset
src/core/
  util/lru_cache.vala                  LruCache<K,V> (count + cost limits)
  util/json_store.vala                 JsonStore: atomic load/save with corrupt-file backup
  util/debouncer.vala                  Debouncer (restartable timeout, main context)
  models/*.vala                        + equal_to() on StatusSnapshot/StatusEntry/BranchStatus,
                                         Ref/UpstreamTrack, HeadInfo, ConfigSnapshot, StashEntry
src/git/
  git_backend.vala                     + `void close (RepoInfo r)` (release per-repo resources)
  cli/cli_backend.vala                 implement close(): close that repo's BatchReader
  cli/git_runner.vala                  + `git_path` change support (new runner per path, see §8)
src/fixtures/
  fake_git_backend.vala                + call counters, per-method delay, mutable sample state,
                                         close() no-op
src/services/
  meson.build                          + files below
  services.vala                        (exists) constants
  refresh_scope.vala                   [Flags] RefreshScope + path → scope classification
  repository_session.vala              RepositorySession
  session_manager.vala                 SessionManager
  watch/repository_watcher.vala        RepositoryWatcher (git dirs + work tree)
  watch/directory_tree_monitor.vala    recursive work-tree monitoring with watch budget
  watch/ignore_filter.vala             batched `git check-ignore`
  jobs/job.vala                        Job, JobState, JobKind, JobContext, JobProgress
  jobs/job_queue.vala                  JobQueue (per repository)
  jobs/job_center.vala                 JobCenter (all queues; history ListModel)
  jobs/refresh_job.vala                RefreshJob (session refresh as a read job)
  registry/repository_entry.vala       RepositoryEntry, RepositoryGroup
  registry/repository_registry.vala    RepositoryRegistry (ListModel + JSON)
  registry/repository_discovery.vala   RepositoryDiscovery (threaded scan)
  settings/settings_service.vala       SettingsService
  cache/cached_git_backend.vala        CachedGitBackend (decorator)
  app_services.vala                    AppServices (composition root for non-UI services)
src/app/application.vala               create AppServices in startup, dispose on shutdown
tests/
  meson.build                          + executables below, schema env, layering list
  support/watch_helpers.vala           wait_for_signal(), file touch helpers
  test_core_utils.vala                 LruCache, JsonStore, Debouncer, model equality
  test_session.vala                    RepositorySession + SessionManager (FakeGitBackend)
  test_watcher.vala                    RepositoryWatcher with real git repos (RepoBuilder)
  test_jobs.vala                       JobQueue / JobCenter with test jobs
  test_registry.vala                   registry persistence + discovery
  test_settings.vala                   SettingsService (memory backend, missing schema)
  test_cached_backend.vala             CachedGitBackend (FakeGitBackend counters)
  test_services_integration.vala       AppServices + CliBackend end to end (exit criteria 1–4)
docs/plans/stage-3-services.md         this file
```

---

## 3. Refresh scopes and change detection

```vala
[Flags]
public enum RefreshScope { NONE = 0, HEAD = 1, REFS = 2, STATUS = 4, STATE = 8,
                           CONFIG = 16, STASHES = 32, ALL = 63 }
```

| Scope | Backend calls | Typical triggers |
|---|---|---|
| HEAD | `head()` | `HEAD` written (checkout, commit, reset) |
| REFS | `refs()` | `refs/**`, `packed-refs`, `FETCH_HEAD` |
| STATUS | `status()` | work-tree files, `index` |
| STATE | `state()` (no git call) | `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `BISECT_LOG`, `rebase-merge/`, `rebase-apply/` |
| CONFIG | `config()` | `config` (common dir), `config.worktree` |
| STASHES | `stashes()` | `refs/stash`, `logs/refs/stash` |

`RefreshScope.for_git_path (relative_path)` classifies a changed path inside a git dir:
`HEAD` → HEAD|REFS|STATUS (HEAD moves change status too); `index` → STATUS;
`refs/stash` and `logs/refs/stash` → STASHES|REFS; other `refs/…`, `packed-refs`, `FETCH_HEAD`,
`ORIG_HEAD` → REFS; `*_HEAD` (merge/pick/revert), `BISECT_LOG`, `rebase-*` → STATE|STATUS;
`config*` → CONFIG|REFS (upstreams live in config). Ignored: `*.lock` (the rename that
follows produces the real event), `objects/**`, `logs/**` (except stash), `hooks/**`, `info/**`,
`COMMIT_EDITMSG`, `gc.log`, `fsmonitor--daemon/**`.

**Change detection.** Each refreshed part is compared with the previous value via `equal_to()`
(new in `core`, field-by-field; entries compared in order since git output order is stable).
A signal fires only when the value really changed, so a terminal `git status` (which rewrites the
index without changing anything) causes one cheap refresh and **no** signal.

---

## 4. `RepositorySession`

```vala
public class RepositorySession : GLib.Object {
    public RepoInfo info { get; construct; }
    public string key { get; construct; }               // canonical git_dir path
    public string display_name { get; }                 // work tree basename (bare: git dir name)

    public HeadInfo? head { get; private set; }
    public RepoState state { get; private set; default = RepoState.CLEAN; }
    public StatusSnapshot? status { get; private set; }  // null for bare repositories
    public Gee.List<Ref> refs { get; private set; }      // read-only views
    public Gee.List<StashEntry> stashes { get; private set; }
    public ConfigSnapshot? config { get; private set; }

    public bool loaded { get; private set; }             // first full refresh done
    public bool refreshing { get; private set; }
    public GLib.Error? last_error { get; private set; }  // last failed refresh (cleared on success)
    public bool active { get; set; }                     // a window of this repo has focus (polling, Stage 4)

    public GitBackend backend { get; construct; }
    public JobQueue jobs { get; private set; }
    public RepositoryWatcher? watcher { get; private set; }

    public signal void head_changed ();
    public signal void state_changed ();
    public signal void status_changed ();
    public signal void refs_changed ();
    public signal void stashes_changed ();
    public signal void config_changed ();
    public signal void refreshed (RefreshScope scope);   // after every completed refresh

    public async void load (GLib.Cancellable? c) throws Error;   // first refresh (ALL)
    public void request_refresh (RefreshScope scope);            // coalesced, returns at once
    public async void refresh (RefreshScope scope, GLib.Cancellable? c) throws Error; // awaitable
    public void suspend_watcher ();  public void resume_watcher ();  // used by write jobs
    internal void close ();          // SessionManager only
}
```

Refresh algorithm (`request_refresh` and `refresh` share it):
1. `pending |= scope`. If a refresh is running, return (it re-runs when done).
2. Take `pending` (clear it), bump `generation`, run the needed backend calls **in parallel**
   (they are reads with `GIT_OPTIONAL_LOCKS=0`, verified not to write to `.git`). `status()` is
   skipped for bare repositories.
3. When all finish: if `generation` is still current, apply each result, compare with
   `equal_to()`, emit the changed signals in a fixed order (state, head, refs, stashes, status,
   config), then `refreshed (scope)`. Errors: keep the previous values, set `last_error`, emit
   `refreshed`; a `NOT_A_REPOSITORY` error (repository deleted/moved) marks the session `broken`.
4. If `pending` became non-empty meanwhile, loop to 2.

Refreshes run as `RefreshJob`s on the session's `JobQueue` (read kind), so they show up in job
history only when they take longer than 1 s (to keep history readable) and they can be cancelled
when the session closes.

---

## 5. `SessionManager`

```vala
public class SessionManager : GLib.Object {
    public SessionManager (GitBackend backend, SettingsService settings, JobCenter jobs);
    public async RepositorySession acquire (GLib.File path, GLib.Cancellable? c) throws Error;
    public void release (RepositorySession session);
    public RepositorySession? lookup (string key);
    public GLib.ListModel sessions { get; }              // open sessions (for "Window" menu, Stage 4)
    public void close_all ();                            // app shutdown
}
```

- `acquire`: `backend.open (path)` → key = canonical (`realpath`) `git_dir`. Linked worktrees
  have their own `git_dir`, so each worktree is its own session; submodules likewise. Existing key
  → increment the use count and return it. New key → create, `load ()`, start the watcher.
  Concurrent `acquire` calls for the same path share one pending open (no double sessions).
- `release`: decrement; at zero, wait 5 s (a window being reopened keeps its session), then
  `close ()`: cancel jobs, stop the watcher, `backend.close (info)` (closes the batch reader).

---

## 6. `RepositoryWatcher`

### 6.1 What is watched

| Location | How | Notes |
|---|---|---|
| `git_dir` (per worktree) | one `monitor_directory`, non-recursive | HEAD, index, `*_HEAD`, BISECT_LOG, ORIG_HEAD, FETCH_HEAD, rebase dirs (CREATED/DELETED of the directory is enough) |
| `common_dir` (if ≠ git_dir) | one `monitor_directory` | packed-refs, config |
| `common_dir/refs/**` | recursive (small tree) | branches with slashes create subdirectories; new dirs get monitors on CREATED |
| `common_dir/logs/refs/stash` | file monitor | stash changes |
| work tree | `DirectoryTreeMonitor`, recursive, ignore-aware (§6.2) | not for bare repos |

All monitors use `FileMonitorFlags.WATCH_MOVES`. Events: CHANGED, CHANGES_DONE_HINT, CREATED,
DELETED, MOVED_IN, MOVED_OUT, RENAMED; ATTRIBUTE_CHANGED counts for work-tree files (executable
bit is part of git status).

### 6.2 Work-tree directories and ignore rules

- Initial directory set: parents of every entry of `git ls-files -z --cached --others
  --exclude-standard` (files inside untracked directories are listed individually, so their
  subdirectories are included), plus the `dir/` entries of `git ls-files -z --others
  --exclude-standard --directory` (untracked roots, including empty ones). Ignored trees
  (`node_modules`, `build/`…) never appear. git does not list files inside nested repositories,
  so only `dir/` entries need a `.git` check; their contents belong to their own session.
  (Review fix: the first implementation used `--directory` alone, which hid the subfolders of
  untracked folders.)
- A CREATED/MOVED_IN directory is checked with the ignore filter; if not ignored, it and its
  subdirectories are added (walking at most 2 000 entries per event batch, the rest on the next
  idle).
- `IgnoreFilter`: per debounce window, the changed work-tree paths are sent to one
  `git check-ignore -z --stdin` call (exit 1 = nothing ignored, so `ok_exit_codes {0,1}`);
  ignored paths are dropped. If every path was ignored, no refresh happens. Changes to any
  `.gitignore`, `.git/info/exclude` or `core.excludesFile` invalidate the directory set (rebuilt on
  the next idle) and trigger STATUS.

### 6.3 Watch budget and polling fallback

- Budget: `min(30 000, max_user_watches / 4)` monitors per session (`/proc/sys/fs/inotify/
  max_user_watches` is 524 288 on this machine but 8 192 on older distributions; several sessions
  and other apps share it). Read once at startup; fallback 8 192 if unreadable.
- If the initial set exceeds the budget, or creating a monitor fails, the watcher switches the
  work tree to **polling**: no work-tree monitors, the git-dir monitors stay; a STATUS refresh every
  5 s while `session.active`, every 60 s otherwise. `watcher.mode` (`EVENTS` / `POLLING`) is a
  property so Stage 4 can tell the user ("Large repository: changes are checked every 5 s").

### 6.4 Debounce and suppression

- Events accumulate a `RefreshScope` (git-dir paths classified per §3, work-tree paths → STATUS
  after ignore filtering). A `Debouncer` (300 ms after the last event, at most 2 s after the first,
  so a long build cannot postpone refreshes forever) calls `session.request_refresh (scope)`.
- `suspend ()` / `resume ()`: while suspended (a write job runs) events are still classified and
  accumulated but not delivered; `resume ()` delivers the accumulated scope merged with the job's
  own `refresh_scope` as one refresh. Nested suspends are counted.
- Our own reads never cause events (verified: with `GIT_OPTIONAL_LOCKS=0`, `git status` writes
  nothing under `.git`; with optional locks it rewrites `index`).

---

## 7. Jobs

```vala
public enum JobKind { READ, WRITE }
public enum JobState { QUEUED, RUNNING, SUCCEEDED, FAILED, CANCELLED }

public class JobProgress : GLib.Object { double fraction /* -1 = indeterminate */; string phase; }

public abstract class Job : GLib.Object {
    public string title { get; construct; }
    public JobKind kind { get; construct; }
    public RefreshScope refresh_scope { get; construct; }  // refreshed after the job (WRITE jobs)
    public JobState state { get; private set; }
    public JobProgress progress { get; }
    public GLib.Error? error { get; private set; }
    public GLib.DateTime? started_at { get; private set; }
    public GLib.DateTime? finished_at { get; private set; }
    public GLib.Cancellable cancellable { get; }
    public void cancel ();                                  // queued: removed; running: cancellable
    protected abstract async void execute (JobContext ctx) throws Error;
    public signal void done ();                             // after SUCCEEDED / FAILED / CANCELLED
}

public class JobContext : GLib.Object {        // what a job may touch
    public RepositorySession session; public GitBackend backend;
    public void report (double fraction, string phase);
}

public class JobQueue : GLib.Object {          // one per session
    public uint max_parallel_reads { get; set; default = 4; }
    public void submit (Job job);
    public async void run (Job job) throws Error;   // submit + await completion
    public void cancel_all ();
    public GLib.ListModel active { get; }           // queued + running
}

public class JobCenter : GLib.Object {         // app-wide
    public GLib.ListModel running { get; }          // across all sessions (status bar)
    public GLib.ListModel history { get; }          // last 50 finished jobs (jobs popover)
    public signal void job_failed (Job job);        // view models show an error banner
}
```

Scheduling rules:
- WRITE jobs run one at a time per queue, in submission order. A WRITE job starts only after
  running READ jobs finish (git reads are safe concurrently, but a read started before a write may
  report pre-write state and race the post-write refresh). READ jobs submitted while a WRITE job is
  queued wait behind it (no starvation of writes).
- Around every WRITE job: `session.suspend_watcher ()` before, then `resume ()` with
  `job.refresh_scope` after (also on failure/cancel), so exactly one refresh follows a write.
- Cancellation: queued → state CANCELLED immediately; running → `cancellable.cancel ()` (the
  runner sends SIGTERM, then kills after 2 s; Stage 2); state becomes CANCELLED when `execute`
  returns `IOError.CANCELLED`.
- Errors: `GitError` is kept on the job; `JobCenter.job_failed` lets Stage 4 show it. No error is
  swallowed silently.

---

## 8. Settings (`SettingsService`)

Schema `dev.nogit.NoGit` in `data/dev.nogit.NoGit.gschema.xml`:

| Key | Type | Default | Used by |
|---|---|---|---|
| `git-path` | s | `""` (PATH) | backend; changing it recreates the `GitRunner` |
| `diff-context-lines` | i (0–50) | 3 | diff views |
| `diff-whitespace` | enum none/ignore-all/ignore-change/ignore-eol | none | diff views |
| `diff-word-wrap` | b | false | diff views |
| `tab-width` | i (1–16) | 4 | editors |
| `max-diff-bytes` | i | 16777216 | `DiffSpec.max_bytes` |
| `log-order` | enum topo/date | topo | graph |
| `show-untracked` | enum none/normal/all | all | `StatusOptions` |
| `pull-strategy` | enum merge/rebase/ff-only | merge | Stage 6 |
| `auto-fetch-minutes` | i (0 = off) | 0 | Stage 6 |
| `confirm-destructive` | b | true | Stage 5 dialogs |
| `recent-commit-messages` | as | [] (max 20) | commit dialog |
| `reopen-last-repositories` | b | true | startup (Stage 4) |
| `window-theme` | s | `"dark"` | theme |

- Typed GObject properties on `SettingsService` bound to the keys (`settings.bind`), so view models
  bind to them directly; `changed (string key)` re-emitted.
- Loading: look the schema up with `SettingsSchemaSource.get_default ().lookup (id, true)`; if not
  found, try the build directory (`NOGIT_SCHEMA_DIR`, set by `./nogit` and the tests) with
  `SettingsSchemaSource.new_from_directory`; if still not found, use an in-memory
  `SettingsBackend` with the defaults from the table above and log one warning. Never call
  `new GLib.Settings (id)` without the lookup: it aborts the process when the schema is missing.
- Tests run with `GSETTINGS_BACKEND=memory` and `GSETTINGS_SCHEMA_DIR=<build>/data`.
- Meson: `gnome.compile_schemas (depend_files: schema)` in `data/`, `install_data` to
  `datadir/glib-2.0/schemas`, `gnome.post_install (glib_compile_schemas: true)`, plus a
  `glib-compile-schemas --strict --dry-run` test in the `ui` suite.

---

## 9. Registry and discovery

```vala
public class RepositoryEntry : GLib.Object {
    public string id { get; construct; }             // stable UUID
    public string path { get; set; }                 // work tree (or git dir for bare)
    public string name { get; set; }                 // display name, default basename
    public string? group { get; set; }
    public bool favorite { get; set; }
    public GLib.DateTime added { get; construct; }
    public GLib.DateTime? last_opened { get; set; }
    public bool missing { get; private set; }        // path gone (checked on load and on demand)
}

public class RepositoryRegistry : GLib.Object, GLib.ListModel {   // ListModel of RepositoryEntry
    public GLib.ListModel groups { get; }                           // RepositoryGroup (name, expanded)
    public RepositoryEntry add (string path) throws Error;          // dedup by canonical path
    public void remove (RepositoryEntry e);
    public void touch_opened (RepositoryEntry e);                   // recent ordering
    public GLib.ListModel recent (uint limit = 10);
    public async void check_missing (GLib.Cancellable? c);
    public void save_soon ();                                       // debounced 500 ms, atomic
}
```

- File: `$NOGIT_CONFIG_DIR` or `$XDG_CONFIG_HOME/nogit` / `repositories.json`:
  `{ "version": 1, "groups": [...], "repositories": [...] }`. Unknown fields are preserved on
  save (forward compatibility). Corrupt file → renamed to `repositories.json.corrupt-<time>`,
  registry starts empty, one warning. Same atomic write pattern as the dock layouts, factored into
  `core/util/json_store.vala` (and the docking code switched to it).
- `RepositoryDiscovery.scan (File root, int max_depth = 4, Cancellable)`: worker thread, no git
  processes; a directory is a candidate when it contains `.git` (directory = repository, file =
  worktree or submodule); does not descend into candidates' work trees except to find submodules
  listed in `.gitmodules`; skips hidden directories, `node_modules`, `build*`, `target`,
  `.cache`, and symlink loops. Results stream to a `ListModel` as found; `progress` reports
  directories visited. Adding a result goes through `RepositoryRegistry.add`.

---

## 10. `CachedGitBackend`

A `GitBackend` decorator in front of `CliBackend` (or `FakeGitBackend`):

| Call | Cached? | Key |
|---|---|---|
| `commit_details (oid)` | yes | repo key + oid |
| `diff (spec)` where kind is COMMIT or RANGE (oids only) | yes | repo key + kind + oids + paths + options |
| `blame (q)` where `q.revision` is a full oid | yes | repo key + oid + path + options |
| `read_blob (REVISION spec)` with a full oid revision | yes (cost = size, blobs > 4 MB not cached) | repo key + oid + path |
| everything else (status, refs, head, log, worktree/index diffs) | no | — |

- `LruCache<string, Object>` with a count limit (2 000 entries) and a cost limit (64 MB, cost =
  approximate bytes: diff text size, blob size).
- In-flight sharing: a second identical request while the first is running awaits the same
  result instead of starting another git process (`Gee.HashMap<string, PendingRequest>`).
- Errors are not cached. `close (repo)` drops that repo's entries.
- Session refreshes never go through the cache (they are not immutable queries).

---

## 11. `AppServices`

```vala
public class AppServices : GLib.Object {
    public SettingsService settings { get; }
    public GitBackend backend { get; }          // CachedGitBackend over CliBackend (or FakeGitBackend in --demo)
    public SessionManager sessions { get; }
    public JobCenter jobs { get; }
    public RepositoryRegistry registry { get; }
    public static AppServices create (bool demo) throws Error;
    public void shutdown ();                    // close sessions, flush registry
}
```

`NoGit.App.Application.startup` creates it (demo = `--demo` flag, added to the CLI in this stage),
`shutdown` disposes it. Nothing in the UI uses it yet (Stage 4).

---

## 12. Tests

All service tests are headless (no GTK), run a `MainLoop` through `TestAsync`, and use short
timings via constructor parameters (debounce 50 ms, release grace 0 ms) so the suite stays fast.

| Test file | Cases |
|---|---|
| `test_core_utils` | LRU eviction by count and cost, `get` refreshes recency; JsonStore atomic save, corrupt-file backup, unknown fields preserved; Debouncer restart and max-delay; `equal_to` on every model incl. order and null fields |
| `test_session` (Fake backend with counters/delays) | `load` populates all parts; three `request_refresh (STATUS)` within one run → one `status()` call; refresh requested during a running refresh → exactly one follow-up; stale generation result dropped; no signal when data unchanged; each signal fires for its own change only; error keeps old values and sets `last_error`; bare repo skips status; `SessionManager`: same key → same session, concurrent acquire → one open, release → close after grace, `backend.close` called |
| `test_watcher` (real git, RepoBuilder) | modify tracked file → one STATUS refresh; create untracked file → STATUS; file in ignored dir (`build/`) → nothing; new ignored file in root → nothing; `git commit` / `git branch` / `git checkout` in a subprocess → HEAD/REFS; `git stash` → STASHES; `MERGE_HEAD` appears (conflicting merge) → STATE; `.lock` alone → nothing; new subdirectory then file inside → STATUS; `.gitignore` edited to ignore a watched dir → dir set rebuilt; linked worktree session sees branch created in the main repo; budget 3 → POLLING mode and polling refresh still detects a change; suspend/resume delivers one merged refresh |
| `test_jobs` | writes strictly serial (overlap detector); reads parallel up to `max_parallel_reads`; write waits for running reads and blocks later reads; cancel queued; cancel running (job observes cancellable); failure recorded + `job_failed`; history capped at 50; watcher suspended during write and one refresh after |
| `test_registry` | add/dedup (symlinked path), remove, favourite, groups, recent ordering; save → reload equal; corrupt JSON → backup + empty; missing path flagged; discovery: nested repos, worktree (`.git` file), submodule, ignored dirs skipped, depth limit, symlink loop, cancellation |
| `test_settings` | defaults; set/get each type; `changed` signal; property binding; schema missing → defaults + no abort (run in a subprocess with an empty `GSETTINGS_SCHEMA_DIR`) |
| `test_cached_backend` | second `commit_details` hits cache (backend counter 1); concurrent identical requests → one backend call; non-cacheable calls pass through; error not cached; cost eviction; `close` drops entries |
| `test_services_integration` | `AppServices` with `CliBackend` on a RepoBuilder repo: acquire, modify file, `status_changed` once with the right entry (exit criterion 1); external `git commit` → `head_changed` + `refs_changed` + `status_changed`; a test WRITE job that runs `git commit` itself → watcher quiet during the job, exactly one refresh after |

Timing-sensitive assertions use `wait_for_signal (obj, name, timeout)` and count signals over a
settle period (debounce × 4) instead of fixed sleeps.

---

## 13. Steps (in order)

| Step | Work | Done when | Est. |
|---|---|---|---|
| 3.1 | `core`: `LruCache`, `JsonStore` (+ docking switched to it), `Debouncer`, `equal_to()` on models; `test_core_utils` | tests green, docking tests unchanged | 0.5 d |
| 3.2 | `GitBackend.close()`; `FakeGitBackend` counters, delays, mutable state | builds, existing tests green | 0.25 d |
| 3.3 | Settings: schema, `data/meson.build`, `SettingsService`, wrapper + test env; `test_settings` | green, schema validation test | 0.5 d |
| 3.4 | `RefreshScope` + classification; `RepositorySession` refresh machinery; `test_session` (session part) | green | 0.75 d |
| 3.5 | Jobs: `Job`, `JobQueue`, `JobCenter`, `RefreshJob`; `test_jobs` | green | 0.5 d |
| 3.6 | `SessionManager` + session manager tests | green | 0.25 d |
| 3.7 | Watcher: git-dir monitors, `DirectoryTreeMonitor`, `IgnoreFilter`, debounce, suspend, budget/polling; `test_watcher` | green on desktop and headless CI | 1 d |
| 3.8 | Registry + discovery; `test_registry` | green | 0.5 d |
| 3.9 | `CachedGitBackend`; `test_cached_backend` | green | 0.25 d |
| 3.10 | `AppServices`, `--demo` flag, Application startup/shutdown; `test_services_integration` | exit criteria 1–4 green | 0.25 d |
| 3.11 | Layering test list, README (layers table, env vars, schema), git-backend.md result; `./ci.sh` desktop + headless | CI green | 0.25 d |

Steps 3.3, 3.8 and 3.9 are independent of the session/watcher chain (3.4 → 3.5 → 3.6 → 3.7) and
can be done in any order after 3.1–3.2.

---

## 14. Risks and decisions

| Topic | Decision / mitigation |
|---|---|
| inotify limits | Per-session budget, ignore-aware directory set, polling fallback with a visible `mode`. |
| Event storms (builds, `git checkout` of thousands of files) | Debounce with a 2 s maximum delay; a refresh in flight absorbs further requests; change detection suppresses no-op signals. |
| Feedback loops | Reads use `GIT_OPTIONAL_LOCKS=0` (verified: nothing under `.git` is written); `.lock` files ignored; write jobs suspend the watcher. |
| Terminal `git status` rewriting `index` | One refresh, no signal (equal snapshot). Acceptable cost. |
| Stale results | Generation counter; only the latest refresh applies its results. |
| Network file systems (inotify sees no remote changes) | Not detected automatically in this stage (probing by writing into `.git` would be intrusive). Focus-triggered refreshes (Stage 4) cover most cases; Stage 9 adds a per-repository "always poll" option. |
| GSettings schema missing when run uninstalled | `./nogit` exports the build schema dir; `SettingsService` falls back to an in-memory backend instead of aborting. |
| Registry written by two NoGit instances (`NON_UNIQUE` app) | Last writer wins, atomic replace prevents corruption; Stage 9 may make the app unique. |
| Thread safety | All services run on the main thread; only discovery and diff parsing use worker threads and hand results back through the main context. |
