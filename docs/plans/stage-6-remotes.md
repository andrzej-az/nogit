# Stage 6 — Remotes, network and credentials: implementation plan

**Date:** 2026-12-07
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 6
**Starts from:** Stage 5 (local writes complete: `GitOperations` / `CliOperations` /
`FakeGitBackend`, `RepositoryOperations` + write jobs, decision logic in
`src/viewmodels/commands/`, 59 green tests, `./ci.sh` green desktop and headless).
**Estimate:** 8–9 working days (steps 6.1–6.9). The roadmap says 4–5. This stage adds a helper
executable, a new job kind, progress streaming, two new dialogs, credential storage and an
offline-safe test setup; Stage 5 showed each of these needs its own wiring, tests and baseline pass.

## 1. Goal

NoGit talks to remotes: clone, fetch, pull, push and sync, with progress and cancel. When git
needs a username, password, token or SSH passphrase, or asks to confirm an unknown SSH host key,
NoGit asks in a dialog and can remember the secret in the desktop keyring. Network failures,
rejected pushes and authentication errors each get a clear message and a way forward.

Not in this stage: hosting-provider APIs (the clone wizard's GitHub / GitLab / Azure / Bitbucket
lists, OAuth), merge and rebase conflict solving (Stage 7), Git LFS (Stage 8), submodule
management beyond `clone --recurse-submodules`.

**Exit criteria**

1. **End-to-end workflow.** An integration test drives the windows' actions against local bare
   repositories (`file://`): clone → edit → commit & push → second clone pulls → a conflicting
   push is rejected → pull (merge) → push succeeds → delete the remote branch. Branch lists,
   ahead/behind and the graph show the new state after each step.
2. **Tests at every layer.** Every operation in §3 has a `CliOperations` test against a real
   local bare repository, a `FakeGitBackend` test, and a headless command test in
   `src/viewmodels/commands/`. That last layer was the Stage 5 review's finding 3, and it applies
   from the start here.
3. **Credentials are safe.**
   - The askpass bridge is tested end to end, offline, through `git credential fill` (§5.2).
   - Secrets never appear in argv, environment variables, logs, `OperationLog` or error details.
     Only a per-job random token is passed in the environment.
   - Remembered secrets live only in libsecret, and are erased when git reports they failed.
   - Background operations (auto-fetch) never open a dialog.
4. **Progress and cancel.** Every network job shows its phase and percentage in the status bar
   and can be cancelled. Cancelling leaves the repository consistent: a cancelled clone leaves no
   directory behind, and a cancelled fetch leaves refs as git left them.
5. **Responsive.** No main-loop stall over 50 ms (`NOGIT_DEBUG=perf`) while cloning or fetching a
   fixture with 20 000 commits. Progress updates are throttled.
6. **Demo mode and tests stay offline.** In demo mode every remote operation changes only
   `FakeGitBackend`'s in-memory remote. No test needs network access.
7. **CI and manual checks.** `./ci.sh` is green desktop and headless. New and changed dialogs
   have inspected baselines. The manual checklist (§7), covering a real HTTPS remote with a token
   and an SSH remote with a passphrase-protected key and an unknown host, is done once and its
   result recorded in §8.

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| Write API | `GitOperations` gets `fetch`, `pull`, `push`, `push_delete`, `clone`. Requests and results are typed (`FetchRequest`, `PullRequest`, `PushRequest`, `CloneRequest`; `PushResult` with one `PushRefResult` per ref, `PullResult` = `OK / UP_TO_DATE / CONFLICTS`). `CliOperations` implements them with `GitRunner`; `FakeGitBackend` implements them against an in-memory remote. `RepositoryOperations` gets one method per operation, as in Stage 5. |
| Job kind | New `JobKind.NETWORK`. Network jobs run **one at a time per repository**, but **in parallel** with READ and WRITE jobs. A minutes-long fetch must not hold back status refreshes or local staging; today READ jobs wait behind any queued WRITE job, so modelling fetch as WRITE would freeze the lists. NETWORK jobs **don't suspend the watcher**: their ref updates arrive through the job's `refresh_after` (`REFS`), plus the normal debounced watcher events. **Pull** is a NETWORK fetch followed by a WRITE merge/rebase job, so the part that touches the working tree is serialized with local writes. **Clone** has no session yet and runs in a global lane. |
| Environment | Network commands add `--progress` (git only reports progress to a non-terminal stderr when asked). `GIT_TERMINAL_PROMPT=0` stays. Interactive jobs add `GIT_ASKPASS` and `SSH_ASKPASS` = `nogit-askpass`, `SSH_ASKPASS_REQUIRE=force` (OpenSSH ≥ 8.4; older versions need `DISPLAY` set, see §6), and `NOGIT_ASKPASS_SOCKET` / `NOGIT_ASKPASS_TOKEN`. Background jobs (auto-fetch) get none of these, plus `SSH_ASKPASS_REQUIRE=never`, so authentication fails fast instead of prompting. |
| Askpass transport | **A Unix socket, not D-Bus.** This deviates from the roadmap: the app listens on `$XDG_RUNTIME_DIR/nogit/askpass-<pid>.sock` (directory `0700`, socket `0600`), using `GLib.SocketService` with `GLib.UnixSocketAddress`. Each interactive job gets a random 128-bit token. `nogit-askpass` sends `{token, prompt}` as one line of JSON and prints the answer, or exits 1 on cancel. Why not D-Bus: it would need a well-known name plus per-job object paths, it needs a session bus (missing in some headless CI and SSH sessions), and a socket is easier to test. Unknown tokens are refused, and tokens are revoked when their job ends. |
| Credential storage | libsecret (`libsecret_dep` already in `meson.build`) with schema `dev.nogit.NoGit.Credential` and attributes `protocol`, `host`, `path`, `username`. Interactive network jobs **append** our helper for that command only: `-c credential.helper="!<libexecdir>/nogit-askpass credential"`, prepended to the argument list like `--literal-pathspecs` in 5.4. Git asks helpers in order, so the user's own helpers (manager-core, git-credential-libsecret, …) are asked first. Ours is asked next, and askpass (our dialog) only when no helper has the secret. On success git calls `store` on every helper, and on rejection `erase`. `nogit-askpass credential get / store / erase` reads and writes libsecret directly, without the app, so a rejected remembered password is erased by git itself. The dialog's "Remember" box controls whether our `store` keeps it: the helper asks the app through the job's token. The order is checked with `git credential fill` in 6.2 (§6). |
| Progress | `GitRunner` learns to stream stderr line by line, splitting on `\r` and `\n`. `ProgressParser` (in `git`, pure, no GTK) turns `Receiving objects:  45% (450/1000), 1.2 MiB \| 2.1 MiB/s` into `{phase, fraction, detail}` and knows the fetch, clone and push phases. `remote:` lines that aren't progress are kept as server messages and shown in the result details; this is where hosts print "create a merge request" links. Updates reach the main loop at most every 100 ms. |
| Results | Push uses `--porcelain`: per-ref lines `<flag>\t<src>:<dst>\t<summary>`, where flag is `*` new, `+` forced, `-` deleted, `=` up to date, `!` rejected (`(fetch first)`, `(non-fast-forward)`, `[remote rejected] (reason)`). Fetch summarizes by comparing refs before and after (`fetch --porcelain` needs git 2.41; we require 2.38). |
| Errors | `ErrorMapper` adds `AUTH_FAILED` ("Authentication failed", "could not read Username", "Permission denied (publickey)", "Invalid username or password"), `HOST_KEY` ("Host key verification failed"), `NETWORK` ("Could not resolve host", "Connection timed out", "Connection refused", "unable to access", "Network is unreachable"), `REMOTE_NOT_FOUND` ("Repository not found", "does not appear to be a git repository"), `NO_UPSTREAM` ("has no upstream branch"), and push rejections from the porcelain result (`REJECTED_NON_FF`, `REMOTE_REJECTED` with the reason). |
| Feedback and cancel | `RepositoryStatusViewModel` shows "Fetching origin — Receiving objects 45%" with a progress bar and a Cancel button while a network job runs. Cancel stops git with SIGTERM through the existing `CancelWatch`; git cleans up a partial clone itself. Success: "Pushed 2 commits to origin/main" for five seconds. Failures: one alert with git's message and the server messages, plus an action button where one exists (§5.7). |
| Safety | Ask first before: force push (always `--force-with-lease=<ref>:<oid we last saw>`, never plain `--force`), deleting a remote branch or tag, and pulling with uncommitted changes when autostash is off. Pull never discards local changes. |
| Background fetch | Uses the existing `auto-fetch-minutes` setting (0 = off). One timer per open session, paused when the session has no window, when `GLib.NetworkMonitor` reports no network or a metered connection, or while another network job runs. Never interactive. A failure shows a small status-bar note, never an alert. |
| Layering | `ProgressParser`, push porcelain parsing, request and result types in `git`. `NETWORK` lane, `CredentialService` (libsecret) and `AskpassServer` (socket) in `services`. Decision logic (push plan: upstream? force? tags? / pull plan / clone validation) in `viewmodels/commands/` (`RemoteCommands`). Dialogs in `ui`. `nogit-askpass` is its own small executable linking only GIO and libsecret. The layering test gets the new library files. |
| Demo mode | `FakeGitBackend` keeps one `FakeRepoState` per remote as its "server" state. Fetch copies remote refs into `refs/remotes/*`; push fast-forwards remote refs or rejects; pull = fetch + merge in memory. A demo setting can require credentials, so the credential dialog can be exercised without a network. The sample repository's "1 incoming" commit becomes a real fake-remote commit that fetch / pull deliver. |

## 3. Operations and entry points

| Operation | Git | Entry points | Step |
|---|---|---|---|
| Fetch | `git fetch --progress [--prune] [--tags] <remote>`; all: `git fetch --progress --all --prune` | `repo.fetch` (toolbar Pull ▸ Fetch Only, menus), remote group context menu "Fetch", auto-fetch | 6.3 |
| Pull | NETWORK `git fetch --progress <remote>`, then WRITE `git merge --ff-only / --no-edit <upstream>` or `git rebase <upstream>` (mode from `pull.rebase` / `pull.ff` or the pull dialog), optional `--autostash` | `repo.pull` (toolbar button = default mode), "Pull (Fetch + Rebase/Merge)…" opens the pull dialog | 6.5 |
| Push | `git push --progress --porcelain <remote> <src>:<dst>`; first push `-u`; `--force-with-lease=<dst>:<oid>`; tags `--tags` or `refs/tags/<t>` | `repo.push` (toolbar, "Push Commits"), "Push To…" opens the push dialog, Commit & Push (commit dialog, Standard commit box), tag context menu "Push Tag" | 6.4 |
| Delete remote branch / tag | `git push --porcelain <remote> --delete <ref>` | remote branch context menu "Delete…", tag context menu "Delete on Remote…" | 6.4 |
| Sync | pull, then push if pull ended OK / UP_TO_DATE | `repo.sync` (Log, Working Tree toolbars and menus) | 6.5 |
| Clone | `git clone --progress [--branch B] [--depth N] [--recurse-submodules] [--no-tags] -- <url> <dir>` | repository selection "Clone…", clone wizard | 6.6 |
| Credentials | askpass prompt / `nogit-askpass credential get / store / erase` | credential dialog (`credential_helper`), clone wizard "Configure NoGit as credential helper" (writes `credential.helper` for the new repository) | 6.2 |

## 4. Steps

| Step | Content | Done when | Estimate |
|---|---|---|---|
| 6.1 | **Foundations**: remote API types, `JobKind.NETWORK` lane, stderr streaming in `GitRunner`, `ProgressParser`, push porcelain parser, network `ErrorMapper` codes, status-bar progress + cancel, fake remote model | a `fetch` from a local bare repo runs through the whole path in both backends with progress and cancel | 1.25 d |
| 6.2 | **Askpass bridge and credentials**: `nogit-askpass` (askpass + credential-helper modes), `AskpassServer`, `CredentialService`, credential dialog bound (`CredentialViewModel`), SSH yes/no and passphrase prompts | `git credential fill` through the bridge returns the dialog's answer; remembered secrets are used and erased on failure | 1.5 d |
| 6.3 | **Fetch**: fetch remote / all, prune, tags, result summary, remote group context menu, auto-fetch timer with network monitor | fetch updates branch lists and ahead/behind; auto-fetch runs, pauses offline and never prompts | 0.75 d |
| 6.4 | **Push**: push current branch (upstream / set upstream), push dialog (remote, branch, tags, force-with-lease), Commit & Push, push / delete tags and remote branches | every push variant from the UI; rejection parsed per ref | 1.25 d |
| 6.5 | **Pull and sync**: pull dialog (remote, branch, merge / rebase / ff-only, autostash), default-mode toolbar pull, conflicts handed to the state banner with Abort, sync | pull in every mode; a conflicting pull leaves MERGING / REBASING with Abort offered | 1 d |
| 6.6 | **Clone wizard**: URL validation, target directory, branch, depth, submodules, fetch all; provider tabs disabled; progress, cancel cleanup; registry + open | clone a local bare repo from the wizard and open it in the configured main window | 1 d |
| 6.7 | **Error UX**: auth failure → retry with the dialog; host key; rejected push → "Pull and Push" / "Force Push…"; network down → retry; no upstream → "Push and Set Upstream" | each error from §2 has its own message and action, tested | 0.5 d |
| 6.8 | **End-to-end, performance, two windows** | exit criteria 1, 4, 5 | 0.5 d |
| 6.9 | **Baselines, docs, CI, manual checklist** | exit criteria 6–7 | 0.5 d |

## 5. Step details

### 5.1 Foundations (6.1)

- **API** (`src/git/operations.vala`): add the request and result types from §2 and the five
  methods to `GitOperations`. `FetchRequest { remote (null = all), prune, tags }`,
  `PushRequest { remote, src_ref, dst_ref, set_upstream, force_with_lease_oid (null = no force),
  tags, delete }`, `PullRequest { remote, branch, mode: MERGE | REBASE | FF_ONLY, autostash }`,
  `CloneRequest { url, directory, branch, depth (0 = full), recurse_submodules, no_tags }`. Every
  method takes a `ProgressSink` (`report (phase, fraction, detail)`, `server_message (line)`) and a
  `Cancellable`.
- **`GitRunner`**: `RunOptions.stderr_sink` (a `GitLineSink`). When set, stderr is read in chunks
  and split on `\r` and `\n`; each piece goes to the sink and the full text is still kept for
  `ErrorMapper`. `RunOptions.extra_env` (a string map) carries the askpass variables; it is
  applied after the scrub list, so callers can't re-introduce `GIT_DIR` and the like.
  `-c credential.helper=…` needs no runner change: like `--literal-pathspecs` (5.4), it goes at
  the front of the argument list, before the subcommand.
- **`ProgressParser`** (`src/git/parsers/progress_parser.vala`, pure):
  - It recognizes `remote: Enumerating / Counting / Compressing objects`,
    `Receiving objects`, `Resolving deltas`, `Updating files` (clone checkout),
    `Enumerating / Counting objects`, `Delta compression using up to N threads`,
    `Compressing objects` and `Writing objects` (push).
  - It parses `NN% (a/b)` and the optional `, X MiB | Y MiB/s` detail.
  - The fraction is weighted per operation, so the bar doesn't jump back to 0 at each phase:
    for fetch, receiving = 0–80% and resolving = 80–100%.
  - Unknown lines and `remote:` lines that aren't progress are passed on as server messages.
- **Push porcelain parser** (`src/git/parsers/push_parser.vala`): turns stdout into
  `PushResult` (one `PushRefResult` per ref: flag, src, dst, summary, reason).
- **`JobKind.NETWORK`** in `JobQueue`:
  - A third queue per repository lane. It runs one at a time and doesn't wait for, or block,
    READ or WRITE jobs.
  - Its `refresh_after` scopes are refreshed when it ends, without suspending the watcher.
  - Test in `test_jobs.vala`: a READ job submitted during a long NETWORK job runs immediately; a
    second NETWORK job waits; a WRITE job runs in parallel.
- **`ErrorMapper`**: the codes from §2, with tests on captured stderr samples from HTTPS, SSH and
  `file://` failures.
- **Status bar**: `RepositoryStatusViewModel.network_job` (phase text, fraction, `can_cancel`) and
  `cancel_network_job ()`. The status bar shows a `Gtk.ProgressBar` and a Cancel button while it is
  set. Baselines are unchanged when no network job runs.
- **Fake remote**: `FakeRepoState.remote_states` (one per remote name, created from the
  sample's existing `origin` refs). `fetch` copies remote branch tips into `refs/remotes/<r>/*`
  and reports a few fake progress steps, through idle callbacks so they're asynchronous like the
  CLI. The incoming commit from the sample journal becomes a commit on the fake remote's
  `feature/…` branch.

Tests: `ProgressParser` (captured fetch, clone and push stderr, including `\r` runs and partial
lines split across reads), push parser, `NETWORK` lane, runner stderr streaming, CLI `fetch` from a
local bare repo with progress and cancel (a fixture large enough that fetch takes > 200 ms, then
cancel and check that refs are untouched or fully updated), fake fetch.

### 5.2 Askpass bridge and credentials (6.2)

- **`nogit-askpass`** (`src/askpass/`, its own `executable()` installed to `libexecdir`, linking
  GIO + libsecret only):
  - **Askpass mode** (`nogit-askpass "<prompt>"`). Git uses it for HTTPS usernames and passwords;
    ssh uses it for passphrases and host-key confirmation. It reads `NOGIT_ASKPASS_SOCKET` and
    `NOGIT_ASKPASS_TOKEN`, connects, and sends `{"token":…, "prompt":…}`. It prints the reply on
    stdout and exits 0, or exits 1 on cancel or on any error (missing variables, socket gone,
    unknown token). It never prints the secret anywhere else.
  - **Credential mode** (`nogit-askpass credential get | store | erase`):
    - It reads git's `key=value` lines on stdin.
    - `get` looks in libsecret and prints `username` / `password` when found.
    - `store` saves, but only if the app marked this request "remember". It asks the app over the
      socket when a token is present; without a token (terminal git, after the user enabled the
      helper) it always stores, which is how git credential helpers normally work.
    - `erase` deletes the entry.
- **`AskpassServer`** (`services`):
  - It starts lazily on the first interactive job.
  - Tokens are issued per job (`issue_token (job, interactive)`) and revoked when the job ends.
  - A request with a known token is routed to the job's `CredentialPrompt` handler, which
    `RepositoryOperations` connects to the UI.
  - Several prompts for one job (username, then password) reuse the same dialog context, so the
    dialog can show "Username" and "Password" together the second time.
- **Prompt classification** (`CredentialPrompt.classify`, pure, tested on real prompt strings):
  - `Username for 'https://host/path':` → USERNAME (URL parsed)
  - `Password for 'https://user@host/path':` → PASSWORD
  - `Enter passphrase for key '/home/u/.ssh/id_ed25519':` → SSH_PASSPHRASE
  - `Are you sure you want to continue connecting (yes/no/[fingerprint])?` → HOST_KEY_CONFIRM,
    showing the key-type and fingerprint lines ssh printed before it. Allowed answers are only
    `yes` or `no`, never the fingerprint form.
  - Anything else → GENERIC (shown verbatim, with a masked entry)
- **Credential dialog** (`credential_helper` screen, `dialog_credential_helper`):
  - Bind it to `CredentialViewModel`.
  - The mockup has a "Master Password" field and a provider drop-down. Change it to: repository URL
    (read-only, from the prompt); Username (shown for USERNAME, and pre-filled and read-only for
    PASSWORD when the URL carries a user); Password / Token (masked); "Remember in keyring"; and
    Cancel / Authenticate.
  - The provider drop-down only switches the field labels ("Personal access token" for GitHub /
    GitLab / Azure / Bitbucket hosts).
  - SSH passphrase and host-key prompts use the same dialog in two other layouts: a passphrase
    only; or a fingerprint with Accept / Reject.
  - The dialog is modal to the window that started the job. With no window (clone from the
    launcher), it is modal to the launcher.
  - Update the baseline.
- **Security rules** (tested):
  - The token is the only secret-like value in the environment.
  - `GitRunner` debug logging of argv and env masks `NOGIT_ASKPASS_TOKEN`.
  - `OperationLog`, alerts and `ErrorMapper` messages never contain the reply. Test: run a fetch
    whose askpass answer is a known marker string, then grep every captured log and outcome for
    it.
  - The socket directory is created `0700`; refuse to start if it exists with other permissions
    or another owner.
- **Clone wizard checkbox** "Configure NoGit as credential helper": after a successful clone, write
  `credential.helper` (local scope) = `!<libexecdir>/nogit-askpass credential` in the new
  repository.

Tests:

- `CredentialPrompt.classify`.
- **Bridge end to end, offline:** run
  `printf 'protocol=https\nhost=example.com\npath=team/repo.git\n\n' | git -c credential.helper= -c credential.useHttpPath=true credential fill`
  with `GIT_ASKPASS=nogit-askpass` and a test handler that answers.
  - It must print `username=alice` / `password=s3cret`.
  - Checked on git 2.56: git sends `Username for 'https://example.com/team/repo.git': ` and
    `Password for 'https://alice@example.com/team/repo.git': ` to askpass, and
    `GIT_TERMINAL_PROMPT=0` doesn't block askpass.
- Cancel → `credential fill` fails.
- Unknown token → refused.
- Credential mode `store` / `get` / `erase` against libsecret. Use a test keyring:
  `dbus-run-session` + `gnome-keyring-daemon --unlock`, or skip with a message when no Secret
  Service is available, so headless CI still passes.
- Window: the dialog's three layouts.

### 5.3 Fetch (6.3)

- `RemoteCommands.fetch (session, remote?)` → `RepositoryOperations.fetch` → NETWORK job,
  `refresh_after = REFS | STATUS`. Afterwards, the summary compares the refs from before and after:
  "origin: 2 branches updated, 1 new, 1 pruned" or "Already up to date".
- Actions:
  - `repo.fetch` fetches the current branch's remote, or all remotes when there's no upstream
    (`--all`).
  - The remote group rows in the branches panels ("origin (5)") get a context menu: "Fetch",
    "Fetch with Prune".
- Prune: `--prune` when the user picks it, or when `fetch.prune` is set (git applies that itself).
  Tags: `--tags` only when the user asks; git's default tag-following stays.
- **Auto-fetch**:
  - `AutoFetchService` (`services`) reads `auto-fetch-minutes`.
  - One timer per session that has a window.
  - It skips a run while any network job is queued or running, when
    `GLib.NetworkMonitor.network_available` is false or `network_metered` is true, or when the
    repository has no remotes.
  - It runs `fetch --all --prune` non-interactively, with the environment from §2.
  - Failures set `RepositoryStatusViewModel.background_note` ("Auto-fetch failed: authentication
    required") instead of an alert. The next successful fetch clears it.

Tests:

- CLI: fetch from a bare repo with new, updated and deleted branches, with and without prune.
- Fake: fetch delivers the sample's incoming commit, and ahead/behind updates.
- VM: the fetch summary text.
- Auto-fetch: the timer runs with an injected clock and network monitor; it pauses offline and
  when metered.
- Auth failure in auto-fetch: a bare repo behind `file://` can't require auth. Use an ssh URL to
  `127.0.0.1:1` (connection refused) to check that no prompt is requested and that the note is set.

### 5.4 Push (6.4)

- **`RemoteCommands.plan_push (session, request?)`** decides:
  - With an upstream: push `HEAD:<upstream branch>`.
  - Without one: push `HEAD:refs/heads/<branch>` to the default remote (`branch.<b>.pushRemote`,
    then `remote.pushDefault`, then the only remote, then ask) with `-u`. Push without `-u` only
    when the user unticks "Set upstream".
  - Detached HEAD: refuse, with "Create a branch first".
  - A behind-only branch (ahead 0): "Nothing to push".
- **Push dialog** (new `dialog_push` in `dialogs_workflow.ui`, screen `push_dialog`, baseline):
  - Remote (drop-down) and local branch (current by default).
  - Remote branch (entry with completion from `refs/remotes/<r>/*`).
  - "Set upstream", "Push tags" (`--follow-tags` by default; "All tags" pushes `--tags`), and
    "Force push (with lease)", which is unticked and shows a warning when ticked.
  - The commit count to be pushed (`<remote>/<dst>..HEAD`).
  - Opened by "Push To…", and by "Push…" when the plan needs a choice (no upstream and several
    remotes).
- **Force with lease**: `--force-with-lease=refs/heads/<dst>:<oid of refs/remotes/<r>/<dst> we
  last fetched>`. The confirmation names the commits that would be dropped from the remote:
  `git log --oneline HEAD..<remote>/<dst>`, count plus the first 10. Never plain `--force`. When
  the lease fails (the remote moved), the error says so and offers "Fetch".
- **Commit & Push**:
  - Commit dialog's `commit_push_btn` and the Standard commit box's Push check get enabled.
  - After a successful commit, `RemoteCommands.push_after_commit` runs the push plan. When it
    needs a choice, the push dialog opens.
  - A push failure doesn't undo the commit; the alert says the commit was made.
- **Tags**: the tag context menu gets "Push Tag" (`refs/tags/<t>:refs/tags/<t>`) and "Delete on
  Remote…" (confirm, then `push --delete`).
- **Remote branches**: the remote branch context menu gets "Delete…" (confirm naming the remote
  and branch, then `push <r> --delete <b>`). Shown greyed out for `origin/HEAD`.
- Result:
  - The success summary comes from `PushResult`: "Pushed 3 commits to origin/main",
    "Created origin/feature/x", "Deleted origin/old".
  - Server messages (pull-request links) go into an expandable "Messages from origin" in the
    status bar note.

Tests:

- CLI: push new branch with `-u`; push fast-forward; rejected non-fast-forward (porcelain `!`,
  exit 1); force-with-lease succeeds with the correct oid and fails when the remote moved; push
  tags; delete a remote branch and a remote tag.
- Remote rejection via a `pre-receive` hook in the bare repo: `exit 1` with a message, which must
  appear as `REMOTE_REJECTED` with that reason.
- Fake: the same cases.
- Commands: `plan_push` for upstream, no upstream with one or several remotes, detached HEAD,
  nothing to push.
- Window: Commit & Push from the commit dialog; the push dialog.

### 5.5 Pull and sync (6.5)

- **`RemoteCommands.plan_pull`**:
  - The mode comes from the pull dialog, else `pull.rebase` (`true` / `merges` → rebase) and
    `pull.ff=only` → ff-only, else merge.
  - Autostash: from the dialog, else `rebase.autoStash` / `merge.autoStash`.
  - With uncommitted changes and no autostash: confirm "Stash changes, pull, then restore them?"
    (that turns autostash on for this pull) or Cancel.
- **Execution**:
  - A NETWORK `fetch <remote>`, then a WRITE job running `git merge --no-edit [--ff-only]
    [--autostash] <remote>/<branch>` or `git rebase [--autostash] <remote>/<branch>`.
  - Running the second half ourselves, instead of `git pull`, keeps the network part in the
    NETWORK lane and the working-tree part in the WRITE lane.
  - Results:
    - Up to date → "Already up to date".
    - Fast-forward → "Fast-forwarded main by 3 commits".
    - Merge → "Merged origin/main".
    - Conflicts → the session state turns MERGING or REBASING; the existing banner and
      `repo.abort_operation` (5.8) offer Abort. The message says "Resolve conflicts (Conflict
      Solver arrives in Stage 7) or Abort".
    - `--ff-only` that can't fast-forward → "Can't fast-forward: your branch and origin/main have
      diverged", with "Merge" and "Rebase" buttons.
- **Pull dialog** (new `dialog_pull`, screen `pull_dialog`, baseline): remote, remote branch
  (default upstream), mode (Merge / Rebase / Fast-forward only), Autostash, plus the incoming
  commit count (`HEAD..<remote>/<branch>` after a quick fetch — or the last fetched state, labelled
  "as of last fetch").
- **Sync** (`repo.sync`): pull with the default mode, then push if the pull ended OK or UP_TO_DATE.
  Pull conflicts stop the sync before the push.

Tests:

- CLI: pull fast-forward; merge with a merge commit; rebase; ff-only diverged error; conflicting
  merge → MERGING, then abort; conflicting rebase → REBASING, then abort; autostash with a dirty
  tree.
- Fake: fast-forward and merge.
- Commands: `plan_pull` from each config combination.
- Window: toolbar Pull, the pull dialog, Sync.

### 5.6 Clone wizard (6.6)

- **`CloneViewModel`** (bound to `dialog_clone_wizard`):
  - URL, with syntactic validation from `RefNameRules.validate_remote_url` (5.9).
  - Target directory: suggested as `<default clone dir>/<repo name from URL>`. Must not exist, or
    be empty; "Browse…" uses `Gtk.FileDialog.select_folder`.
  - Branch (optional), depth (optional, 0 = full).
  - "Include Submodules" → `--recurse-submodules`.
  - "Fetch all Heads and Tags": checked = default clone; unchecked → `--single-branch --no-tags`.
  - "Configure NoGit as credential helper" (§5.2).
- The provider toggles (GitHub, GitLab, Azure DevOps, Bitbucket) and the repository list stay as
  disabled sample widgets with the tooltip "Hosting accounts arrive later", like the placeholder
  tabs in 5.9. Only "URL" works.
- **Execution**:
  - A NETWORK job in the global lane, interactive, so credential prompts work.
  - Progress is shown in the wizard (it switches to a progress page with Cancel) and in the
    launcher's status line.
  - Cancel → SIGTERM; git removes the partial directory. If the directory still exists and we
    created it, remove it only when it contains nothing but `.git`. Never remove a pre-existing
    directory.
  - Success → `services.registry.add`, then open in the configured main window
    (`MainWindowStyle`), as init does (5.9).
- Errors: `REMOTE_NOT_FOUND`, `AUTH_FAILED` (with retry), `NETWORK`, and target not empty, which is
  checked before starting.

Tests:

- CLI: clone a bare repo (branch, depth, single-branch / no-tags, submodules from a second bare
  repo); cancel a slow clone (large fixture) leaves no directory; a non-empty target is refused.
- Fake: demo clone adds an in-memory repository.
- VM: URL and target validation, the suggested directory.
- Window: clone from the wizard opens the new repository.

### 5.7 Error UX (6.7)

| Error | Message | Action |
|---|---|---|
| `AUTH_FAILED` | "Authentication to github.com failed." | "Try Again" re-runs the job; the credential helper has already erased the stored secret, so the dialog opens |
| `HOST_KEY` | "The SSH host key for host isn't trusted." | none — the confirmation happened in the dialog; this only appears if the user rejected it or the key changed. For a changed key, say so explicitly and point to `~/.ssh/known_hosts` (never offer to overwrite) |
| `REJECTED_NON_FF` | "origin/main has commits you don't have." | "Pull and Push" (sync), "Force Push…" (lease confirm) |
| `REMOTE_REJECTED` | "origin rejected the push: <reason>" (protected branch, hook) | none; server messages shown |
| `NETWORK` | "Can't reach github.com: <git's reason>" | "Retry" |
| `REMOTE_NOT_FOUND` | "Repository not found at <url> (or no access)." | "Edit Remote…" opens repository settings on the Remotes tab |
| `NO_UPSTREAM` | "main has no upstream branch." | "Push and Set Upstream" |

These are the decision results of `RemoteCommands.explain_failure (OpOutcome)` (tested
headless). The view only maps them to buttons.

### 5.8 End-to-end, performance, two windows (6.8)

- **`test_remote_workflow`** (integration suite, watcher off, Working Tree + Log windows):
  - Two bare repositories in a temp directory. Clone one through the wizard's view model.
  - Edit → commit & push → a second clone (CLI) makes a conflicting commit and pushes → our push
    is rejected → "Pull and Push" → merge → push succeeds → delete the remote branch.
  - After each step, check branch lists, ahead/behind, graph tips and the status bar summary.
- **Performance**:
  - Fixture with 20 000 commits in a bare repo (built once per test run with `git fast-import`).
  - Clone and fetch through the windows: no main-loop stall over 50 ms (harness from 4.9 / 5.10).
  - Progress updates throttled to ≤ 10 per second.
- **Two windows**: a fetch started in the Log window updates the Working Tree window's branch list
  and ahead/behind.
- **Watcher on**: a fetch causes the job's refresh plus at most one debounced watcher refresh (the
  same reasoning as the 5.10 flake fix). An external `git fetch` in a terminal during our fetch
  still arrives.

### 5.9 Baselines, docs, CI, manual checklist (6.9)

- New baselines: `push_dialog`, `pull_dialog`. Changed: `credential_helper` (new fields),
  `clone_wizard` (disabled providers), main windows only if the status bar changes when idle (it
  shouldn't).
- README (status, remote operations, credential helper), git-backend.md Stage 6 result, this
  plan's progress table.
- `./ci.sh` desktop and headless. Keyring tests skip cleanly without a Secret Service.
- The manual checklist (§7), with its result recorded in §8.

## 6. Risks

| Risk | Mitigation |
|---|---|
| OpenSSH older than 8.4 ignores `SSH_ASKPASS_REQUIRE`, and only uses askpass when `DISPLAY` is set and there is no terminal | Set `DISPLAY` to its current value or `:0` only for interactive jobs, when unset (ssh only checks that it's non-empty); document it; manual checklist on the oldest supported distribution. |
| User's own credential helpers (manager-core, libsecret, osxkeychain) | Never replaced. NoGit appends its helper for its own commands only (§2), so theirs are asked first and also store new secrets. 6.2 confirms the order with `git credential fill` and a fake "user helper" script that returns a password, which must win over ours and over askpass. The clone checkbox writes ours only to the new repository's local config. |
| Secrets leaking into logs or crash reports | Token-only environment, masked debug logging, the marker-string grep test (§5.2), and no secret in any GObject property that's logged. |
| ssh `known_hosts` prompts with fingerprints, or keyboard-interactive / 2FA prompts | Host-key prompt classified and limited to yes / no. Unknown prompts are shown verbatim with a masked entry, so OTP codes work. |
| Hanging network operations (no timeout from git) | Cancel is always available. `http.lowSpeedLimit` / `lowSpeedTime` are left to the user's config; the status bar shows how long the job has been running. |
| Fetch running in parallel with local writes (`packed-refs` lock) | Git locks refs itself. `LOCKED` (index or ref lock) gets the existing one automatic retry, then "Retry". |
| Pull merge / rebase conflicts before Stage 7 | The state banner and Abort exist since 5.8. The message is honest about Stage 7. Tests cover abort. |
| CI without a Secret Service | Keyring tests detect it and skip with a message; askpass and bridge tests don't need it. |
| Big clones and progress floods | Progress parsing on the stderr reader's side, throttled delivery (≤ 10 / s), `ChunkedListMirror` already caps list rebuilds. |
| Demo mode drifting from real git | Fake tests mirror the CLI tests case by case: fetch, push rejection, force-with-lease, pull modes. |

## 7. Manual checklist (run once, record in §8)

1. **HTTPS with a personal access token**, no helper configured: clone (dialog asks for username
   and token, "Remember" ticked); fetch again (no prompt); revoke the token on the host; fetch (an
   auth failure removes the stored secret, the dialog opens again).
2. **SSH, unknown host**: clone `git@host:org/repo.git` with a host not in `known_hosts`. The
   fingerprint dialog appears; Accept, then the passphrase dialog; clone works. A second fetch
   asks for nothing if ssh-agent holds the key.
3. **Push to a protected branch**: the remote rejection shows the host's message.
4. **Network off** during fetch: the "Can't reach" message, and Retry after the network is back.
   Auto-fetch pauses while offline (check the status bar note).
5. **Cancel a large clone** halfway: no directory left, the launcher is usable.

## 8. Progress

| Step | Status | Notes |
|---|---|---|
| 6.1 Foundations | done | `GitOperations` remote types, `ProgressParser`, `PushParser`, `ErrorMapper`, `GitRunner` scrubbed `NetworkEnv`, `CliBackend` remote ops, `FakeGitBackend` parity, `JobKind.NETWORK` lanes |
| 6.2 Askpass bridge & credentials | done | `nogit-askpass` (resolved via `NOGIT_ASKPASS_BIN` or `<libexecdir>`), `AskpassServer`, `CredentialService` (`libsecret`), `CredentialDialogView` (`CREDENTIALS`, `SSH_PASSPHRASE`, `HOST_KEY_CONFIRM`) |
| 6.3 Fetch & auto-fetch | done | `fetch` actions, `RemoteSummaries`, `AutoFetchService` (offline/metered pause, non-interactive `GIT_ASKPASS=""`, `SSH_ASKPASS=""`, `SSH_ASKPASS_REQUIRE=never`, `GIT_TERMINAL_PROMPT=0`, `GCM_INTERACTIVE=never`, and `credential --read-only`), `NetworkStatusBar` |
| 6.4 Push & Commit & Push | done | `plan_push`, `PushDialogView` (`push_dialog`), `--force-with-lease` dropped-commit preview, Commit & Push, tag push/delete, remote branch delete, server messages popover |
| 6.5 Pull & sync | done | `plan_pull`, `sync`, `PullDialogView` (`pull_dialog`), dirty autostash confirm, `--ff-only` Merge/Rebase choice, autostash re-apply conflict alert, Stage 7 honest conflict notice |
| 6.6 Clone wizard | done | `CloneViewModel` / `CloneDialogView` (`clone_wizard`), disabled provider tabs, partial `.git`-only cancel cleanup, opens configured main window |
| 6.7 Error UX | done | `RemoteCommands.explain_failure` (redacting embedded URL credentials), replayable `RepositoryOperations.retry_last_remote_op`, actionable error buttons, `RepoSettingsView.select_tab("remotes")` |
| 6.8 E2E, perf, two windows, watcher | done | `test_remote_workflow` (`file://`), 20k `fast-import` clone (`258 ms`, max stall `7 ms`) & fetch (`112 ms`, max stall `17 ms`), two-window sync, watched external fetch |
| 6.9 Baselines, docs, CI, manual checklist | done except §7 | Updated `push_dialog`, `pull_dialog`, `credential_helper`, `clone_wizard`, `repo_selection_view`; docs & CI desktop/headless verified; §7 manual checklist against live HTTPS/SSH hosts remains open |

Manual checklist (§7) status in offline sandbox environment (no external internet/SSH server in CI):
- Checklist items #1–#5 had all mechanical paths automated offline (`git credential fill`/erase order, `HOST_KEY_CONFIRM` Accept/Reject UI, pre-receive `REMOTE_REJECTED` hook message, `NETWORK` Retry + offline `AutoFetchService` pause, and slow clone SIGTERM cleanup of `.git`-only dir); live interactive QA against external HTTPS and SSH hosts (OpenSSH + token revocation) remains to be checked manually when connected to a live remote.
