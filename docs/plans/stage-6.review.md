# Stage 6 review — Remotes, network and credentials

Reviewed on 2026-12-07 against [stage-6-remotes.md](stage-6-remotes.md). Stage 6 is entirely
**uncommitted** in the working tree, on top of `c8f32b1`: 57 modified files (+5849 / −425) and 25
new ones. I read the new git, services, askpass, view-model and UI code. I checked the suspect git
behaviours in scratch repositories.

Suite status: clean build in a fresh directory (`CC=gcc`); **60/61 pass**. The one failure is
`local_workflow`, and it's environmental, not a Stage 6 regression:

- GTK warns "Trying to snapshot GtkGizmo … without a current allocation" for the scrollbar of the
  Working Tree Changes panel, and the tests treat warnings as fatal.
- The Stage 5 binary built this morning (`build-s5`) now fails the same way, 3 runs out of 3. A
  scratch copy without the Stage 6 lines in `WorkingTreeView` fails too, 4 runs out of 4.
- This morning it was green, so something in this machine's display or GTK state changed. It's
  worth hardening that test against layout timing, but it's not part of this stage.

**Verdict:**
- The remote workflow works end to end. Fetch, push, pull, sync and clone are covered at every
  layer, the NETWORK lane behaves as planned, and progress and cancel work.
- The **credential handling has three problems to fix before this ships**:
  - background fetch can open the desktop's password prompt (1);
  - NoGit silently copies secrets from the user's own helpers into its keyring (2);
  - the askpass path baked in from the build tree (6).
- Findings 3–5 and 7 are correctness bugs in the remote flows.

---

## Re-check of the fixes (2026-12-07, afternoon)

I compared the tree against the copy taken before the fixes, rebuilt from scratch (`CC=gcc`) and
ran the suite: **60/61 pass**. `local_workflow` still aborts on the same GtkGizmo scrollbar warning,
which is environmental, as above. The new tests all pass: `/cli_ops/pull_autostash_conflict_and_lease`,
`/viewmodels/remote_review_findings`, `/credentials/non_interactive_blocks_all_askpass`,
`/credentials/real_fetch_never_leaks_secret_marker` and the isolated `keyring_store_get_erase`. I
traced the keyring test's processes: it runs under its own `dbus-run-session` and
`gnome-keyring-daemon`.

| # | Status | Notes |
|---|---|---|
| 1 | ✅ | Non-interactive jobs set `GIT_ASKPASS=""`, `SSH_ASKPASS=""`, `SSH_ASKPASS_REQUIRE=never` and `GCM_INTERACTIVE=never`. `GitRunner` now keeps an empty value (with a separate `unset_env`), and no other `extra_env` caller relied on "empty means unset". The test drives `credential fill` with `SSH_ASKPASS` and `core.askPass` pointing at a probe: rc 128, and the probe is never called. The §8 note is corrected. |
| 2 | ✅ (side effect fixed in R2) | `remember` defaults to `false`, and the test checks that a user helper's credential isn't copied on `approve`. |
| 3 | ✅ after R1 | The askpass `--read-only` mode is correct and tested: `get` without UNLOCK, a locked item is skipped, `store` and `erase` do nothing. Auto-fetch now gets it too (see R1). |
| 4 | ✅ | `DroppedCommitsInfo.lease_oid` is captured with the preview, and the preview uses `<local>..<oid>`. Both the push dialog and the error-dialog force push pass that oid. Tested in the CLI and fake backends. |
| 5 | ✅ | `PullStatus.AUTOSTASH_CONFLICT` comes from "resulted in conflicts" or unmerged entries. It raises `STASH_CONFLICT`, which produces the "Pulled With Conflicts" alert. The refresh now includes `STASHES` and runs after the error, and the duplicate "Pull Stopped" dialog is skipped. Tested for merge and rebase. |
| 6 | ✅ | `NOGIT_BUILD_ASKPASS_BIN` is removed, so the helper is found only through `NOGIT_ASKPASS_BIN` or `<libexecdir>`. `./nogit` and every test that needs it set the variable. |
| 7 | ✅ | The default is applied once per `local_branch` (`upstream_init_branch`), and a gone upstream counts as having no upstream. Tested with an untick followed by `refresh_now (ALL)`. |
| 8 | ✅ | A gone upstream gives `READY` with `-u` to the same remote branch. |
| 9 | ✅ (R3) | Real fetch against a local HTTP 401 server through `RepositoryOperations`, with the scripted handler answering the marker. It greps the outcome, the log, captured debug output and `explain_failure`. |
| 10 | ✅ | Isolated keyring (above). It is skipped when the tools are missing, unless `NOGIT_TEST_KEYRING=1` is set. |
| 11 | ✅ | `pick_prompt_parent` picks the repository's window, or a clone or setup window for a clone, and falls back to the active window. |
| 12 | ✅ | `RefNameRules.redact_url` strips userinfo, and the test checks that `tok_secret123` is gone. |
| 13 | ✅ | The action now takes `(ss)` from the ref's `remote_name`, and `split_remote_branch` prefers the longest configured remote. The only other activator, `test_remote_workflow`, is updated. |
| 14 | ✅ | 6.9 is "done except §7", and the `BatchMode` claim is replaced in both docs. |

### Second re-check: R1–R3 fixed

Rebuilt and re-ran the whole suite: **61/61 pass**. `local_workflow` passed this run too, which
fits the earlier failure being caused by this machine's display state.

- **R1 ✅** `run_op` now calls `credentials.prepare_network_env (interactive, …)` for every network
  job, so background fetches get `credential --read-only` and no token. The new
  `/credentials/non_interactive_fetch_uses_read_only_helper` goes through
  `RepositoryOperations.fetch (interactive = false)` against the HTTP 401 server. It asserts that
  the debug line has `credential --read-only` and an empty `GIT_ASKPASS`, and that nothing prompted.
- **R2 ✅** `JobAuthContext.has_answered_prompt`, set when the dialog answers. The box starts ticked
  until the dialog has been answered, and `ctx.remember` stays `false`.
- **R3 ✅** The shared `run_isolated_http_401_fetch` helper sets `GIT_CONFIG_GLOBAL=/dev/null` and
  `GIT_CONFIG_NOSYSTEM=1`, and points the session bus at a dead address, so no user helper or
  keyring is touched. It restores the variables afterwards.

All Stage 6 review findings are now fixed. Exit criteria 3 and 6 are met. Criterion 7 is still open
only for the §7 manual checklist against live HTTPS and SSH hosts.

### R1. Auto-fetch still never uses NoGit-stored credentials (finding 3)

The read-only helper is only added when the `NetworkEnv` carries `askpass_path` and
`append_credential_helper`. Only `CredentialService.prepare_network_env (false, …)` builds such an
env, and nothing calls it with `false`:

- `AutoFetchService` calls `ops.fetch (req, null, false, true, false)` (`auto_fetch_service.vala:222`).
- `RepositoryOperations.fetch` builds `new NetworkEnv () { interactive = false }` (`:899`).
- `run_op` replaces it with another bare `new NetworkEnv () { interactive = false }`
  (`repository_operations.vala:349`), with no helper and no askpass path.

So background fetches still run without our helper. The new test calls
`CliOperations.apply_network_env_to_options` directly with a hand-built env, so it doesn't catch this.

**Fix:** in `run_op`, for non-interactive network jobs with `credentials != null`, use
`credentials.prepare_network_env (false, session.repo_key, job.get_cancellable (), out issued_token)`.
No token is issued on that path.

**Test:** go through `RepositoryOperations.fetch (…, interactive = false, …)` against the local HTTP
401 server and capture the `NOGIT_DEBUG=git` line. It must contain `credential --read-only` and an
empty `GIT_ASKPASS`, and the scripted handler must not be called.

### R2. The "Remember in keyring" box now starts unticked

`CredentialViewModel.apply_prompt` sets `remember = ctx.remember` (`credential_vm.vala:83`) so the
choice carries over between prompts of one job. Now that `ctx.remember` defaults to `false`, the
first prompt shows the box unticked, whereas before the fix it was ticked. If ticked is still the
intended default, use `remember = (ctx != null && ctx.prompt_count > 0) ? ctx.remember : true`.
`ctx.remember` itself should stay `false` until the dialog answers.

### R3. The leak test uses the developer's own git config (nit)

`real_fetch_never_leaks_secret_marker` runs a real interactive fetch to `127.0.0.1:<port>` with the
real `~/.gitconfig` and login keyring:

- Our helper's `get` searches the login keyring with `UNLOCK`, so a locked keyring shows its unlock
  prompt during `meson test`.
- On a machine with GCM or another helper configured, that helper is asked, and may show UI, then
  receives `erase`.

It made no difference here, because no helpers are configured. Set `GIT_CONFIG_GLOBAL=/dev/null`
and `GIT_CONFIG_NOSYSTEM=1` for that test, as `run_bridge_git` already does, and give it the
isolated keyring or no Secret Service.

---

## Exit criteria

| # | Criterion | Status |
|---|---|---|
| 1 | End-to-end workflow test | ✅ `/integration/remote_workflow`: clone → commit & push → conflicting push from a second clone → rejected → Pull and Push → merge → push → delete the remote branch. Branch lists, ahead/behind and the graph are checked after each step. |
| 2 | CLI, fake and headless command tests for every operation | ✅ `cli_ops/*fetch*`, `*push*`, `*pull*`, `*clone*`; `fake_ops/fetch_remote_model`, `push_modes_and_deletes`, `pull_ff_and_merge_modes`, `clone_adds_repository`; `viewmodels/push_commands…`, `pull_commands…`, `remote_error_explain_failure`. |
| 3 | Credentials are safe | ✅ after the fixes (originally ❌: findings 1, 2 and 6). The marker-string test doesn't test what the plan describes (finding 9). |
| 4 | Progress and cancel; cancelled clone leaves nothing | ✅ Throttled progress (100 ms), `CancelWatch` SIGTERM, cleanup of a directory holding only `.git`, all tested. |
| 5 | No stall over 50 ms on a 20k-commit fixture | ✅ `/integration/perf_20k_clone_and_fetch` passes (the plan reports a 7 ms maximum stall for clone and 17 ms for fetch). |
| 6 | Demo mode and tests offline | ⚠️ Everything is offline, but the keyring test writes to the developer's real login keyring when a Secret Service is running. It did on this machine (finding 10). |
| 7 | CI green, baselines, manual checklist | ⚠️ `meson test` passes apart from the environmental `local_workflow` failure. I didn't re-run `./ci.sh`, which writes into the project. The manual checklist (§7) **hasn't been run**: §8 says so, yet still marks 6.9 "done" (finding 14). |

---

## Should fix

### 1. Auto-fetch can open the desktop's password dialog

`build_network_options` (`src/git/cli/cli_operations.vala:905`) only sets
`SSH_ASKPASS_REQUIRE=never` for non-interactive jobs. That variable only affects ssh. For HTTPS,
git looks for a prompt program itself, in this order:

1. `GIT_ASKPASS`
2. `core.askPass`
3. `SSH_ASKPASS`

KDE (including Manjaro KDE) exports `SSH_ASKPASS=ksshaskpass`, and many setups have one of the
three set. Checked on git 2.56.1:

```
SSH_ASKPASS=<logging script> SSH_ASKPASS_REQUIRE=never GIT_TERMINAL_PROMPT=0 \
  git -c credential.helper= credential fill   →  script called for Username and Password, rc 0
```

So every auto-fetch of an HTTPS remote that needs a login opens a desktop password window, every
N minutes. That breaks "background operations never open a dialog".

Also, §8 says auto-fetch uses "non-interactive `BatchMode=yes`", but nothing in `src/` sets
`BatchMode`.

**Fix:**
- For non-interactive jobs, set `GIT_ASKPASS` to the empty string. I checked that an empty-but-set
  `GIT_ASKPASS` makes git skip `core.askPass` and `SSH_ASKPASS`, and fail with "terminal prompts
  disabled".
- `GitRunner.apply_extra_env` (`git_runner.vala:129`) currently turns an empty value into
  `unsetenv`. It needs a way to set an empty value: an explicit unset list, or a sentinel.
- Optionally add `GCM_INTERACTIVE=never` for Git Credential Manager users.
- Correct the §8 note.

**Test:** run the non-interactive environment through `git credential fill`, with `SSH_ASKPASS` and
`-c core.askPass` both pointing at a logging script. The script must not be called and the exit
code must be 128.

### 2. NoGit copies credentials from the user's own helpers into its keyring

`JobAuthContext.remember` defaults to `true` (`src/services/auth/askpass_server.vala:21`), and
`should_remember` simply returns it. When the user's own helper supplies the credential (no dialog
is shown), git still calls `store` on **every** helper after a successful login. Checked:
`credential approve` with a user helper plus ours → ours receives `store`.

So for every interactive fetch or push, NoGit stores a copy of whatever `git-credential-store`,
GCM, `git-credential-libsecret` and so on returned, under `dev.nogit.NoGit.Credential`, without
asking. That breaks the plan's rule that the "Remember" box decides what our `store` keeps.

**Fix:**
- Default `remember` to `false`.
- Set it to `true` only when the dialog was answered with "Remember in keyring" ticked.

**Test:** in the bridge test, a user helper returns a password and the token's context has never
prompted. After `credential approve`, there must be no NoGit keyring entry. Skip when no Secret
Service is available.

### 3. Auto-fetch never uses credentials NoGit remembered

The non-interactive path doesn't append our helper, because `append_credential_helper` is only
honoured inside `if (env.interactive)`.

So for an HTTPS repository whose password lives only in NoGit's keyring (the normal case after
"Remember" in the dialog), every auto-fetch fails with "Auto-fetch failed: authentication
required", even though the secret is stored. The exception is a repository cloned with "Configure
NoGit as credential helper".

**Fix:**
- Append our helper for background jobs too, in a read-only mode: `get` only, and `store` / `erase`
  do nothing. Use an argument such as `credential --read-only`, or an environment flag.
- In that mode, search without `Secret.SearchFlags.UNLOCK`, so a locked keyring fails quietly
  instead of showing the keyring's unlock prompt.
- Read-only matters because of finding 2: without a token, `store` currently always stores, so a
  plain append would copy the user's helper secrets in the background.

**Test:** a stored entry is returned by `get` in read-only mode, and `store` in read-only mode
writes nothing.

### 4. Force-with-lease reads the lease oid after the confirmation

Both force-push paths compute the "commits that would be dropped" preview first, show the
confirmation, and only then read the remote-tracking oid used for the lease:

- `RemoteActions.run_force_push_from_error` (`src/ui/factories/remote_actions.vala:481`)
- `PushDialogViewModel.push` (`src/viewmodels/dialogs/push_dialog_vm.vala:234`)

If auto-fetch (or a fetch in another window) updates `refs/remotes/<r>/<b>` while the confirmation
is open, the lease takes the new tip. The push then overwrites commits that were never listed in
the preview. This is the weakness the git documentation describes for `--force-with-lease` combined
with background fetching.

**Fix:**
- Read the tracking oid once, before building the preview.
- Compute the preview as `<local>..<oid>`, not `..refs/remotes/…`.
- Pass that same oid to `--force-with-lease=<dst>:<oid>`.
- Carry the oid in `DroppedCommitsInfo`.

**Test:** take the preview, move the tracking ref (simulating a fetch), confirm. The push must be
rejected with "stale info", in both the CLI and the fake backend.

### 5. A pull whose autostash doesn't reapply cleanly is reported as success

`git merge --autostash` and `git rebase --autostash` exit **0** when reapplying the stash
conflicts. Checked:

```
merge --ff-only --autostash origin/main  →  "Fast-forward … applying them resulted in conflicts"
rc 0, stash@{0}: autostash, f.txt is UU
```

`pull_integrate` (`src/git/cli/cli_operations.vala:1117` onwards) returns `OK` with "Fast-forwarded
by 1 commit". The user isn't told that their changes are now conflict markers and a kept stash.
There's no MERGE_HEAD either, so no state banner appears.

**Fix:**
- After an exit status of 0 with autostash requested, check for "resulted in conflicts" in the
  output and for unmerged entries.
- In that case return a distinct result, for example `PullStatus.AUTOSTASH_CONFLICT`, with the
  message "Pulled, but your local changes conflicted. They are kept in the stash."
- Map it to the same alert as `STASH_CONFLICT` (with the Conflict Solver button).

**Test:** a CLI test for both merge and rebase.

### 6. The askpass binary path from the build tree is baked into installed binaries

`CredentialPrompt.resolve_askpass_binary` (`src/git/auth/credential_prompt.vala:130`) tries
`NOGIT_BUILD_ASKPASS_BIN` before `libexecdir`. That constant is the absolute build directory path,
compiled in through `build_config.vala.in`.

An installed NoGit therefore uses whatever executable exists at that path. That executable becomes
`GIT_ASKPASS` and `SSH_ASKPASS` and our `credential.helper`, so it receives every password typed in
the dialog. The clone wizard also writes the path permanently into the new repository's
`credential.helper`.

A build directory under `/tmp`, or a shared machine, makes this a credential-theft path. At best,
it makes cloned repositories point into a developer's build tree.

**Fix:**
- Installed builds resolve only `<libexecdir>/nogit-askpass`.
- Tests and uninstalled runs use the existing `NOGIT_ASKPASS_BIN` override, which
  `tests/meson.build` can set.
- Drop `BUILD_ASKPASS_BIN` from `build_config`, or honour it only when an explicit "uninstalled"
  environment flag is set.

### 7. The push dialog re-ticks "Set upstream" on every refresh

`PushDialogViewModel.reload_from_session` runs on every `on_state_changed`, and line 99 does
`if (!has_up && !set_upstream) set_upstream = true`.

When the user unticks "Set upstream" and any refresh happens while the dialog is open (the watcher,
auto-fetch, the other window), the box is silently ticked again. The push then runs with `-u`.
The plan says to push without `-u` "only when the user unticks", so the user's choice must stick.

**Fix:** apply the default once, on the first load or when `local_branch` changes. Keep the user's
choice on later refreshes.

**Test:** in the view model, untick, call `session.refresh_now`, and assert that `set_upstream` is
still `false`.

---

## Smaller findings

8. **"Nothing to push" for a branch whose upstream is gone.**
   - `plan_push` (`src/viewmodels/commands/remote_commands.vala:265`) uses `upstream.ahead`, which
     is 0 when the remote branch was deleted (`[gone]`).
   - The toolbar Push then says "Nothing to push" instead of recreating the branch.
   - Fix: treat `upstream.gone` like having no upstream: push `HEAD:refs/heads/<b>` with the same
     upstream branch name.
9. **The secret-leak test doesn't match the plan.**
   - The plan's test runs a fetch whose askpass answer is a marker string, then greps
     `OperationLog`, the outcome, the error text and the debug logs for it.
   - `test_credentials.vala:269` only checks `GitRunner.format_debug_line` on a hand-built
     environment map.
   - Fix: add the real version. Run an operation through `RepositoryOperations` with the CLI
     backend and a scripted handler answering the marker, against a failing remote such as
     `file:///nonexistent` or `credential fill`. Then grep `ops.log`, `outcome.error.message` and
     the server messages.
10. **The keyring test uses the real login keyring.**
    - `test_keyring_store_get_erase` (`test_credentials.vala:303`) ran against this machine's
      Secret Service. It stores and erases `host=nogit-test.invalid` in the default collection.
    - If an assertion fails midway, the entry stays, and a locked keyring would show an unlock
      prompt during `meson test`.
    - Fix: run it under `dbus-run-session` with a throwaway `gnome-keyring-daemon --unlock`, as
      planned. Otherwise only run it when an opt-in environment variable is set.
11. **The credential dialog uses the active window as its parent.**
    - `AppPromptHandler` (`src/app/application.vala:134`) uses `get_active_window ()`.
    - With two repositories open, the prompt for a fetch in window A can attach to window B.
    - `JobAuthContext.repo_key` is available: pick a window of that repository, or the launcher
      for a clone, as §5.2 says.
12. **A remote URL with an embedded token is shown verbatim.**
    - The `REMOTE_NOT_FOUND` explanation (`remote_commands.vala:693`) prints `remote.<r>.url` from
      the config.
    - For `https://user:token@host/…`, that puts the token in an alert and in the outcome text.
    - Fix: strip userinfo before display, with a small `redact_url` helper in `git`.
13. **Deleting a remote branch splits `remote/branch` at the first slash.**
    - `run_delete_remote_branch` (`remote_actions.vala:383`) does this, so remote names that
      contain `/` (git allows them) delete the wrong ref name.
    - Fix: pass the remote and the branch separately: the remote branch `Ref` has both.
14. **§8 overstates the progress.**
    - The `BatchMode=yes` claim is wrong (finding 1).
    - 6.9 is "done" although exit criterion 7 requires the manual checklist, which hasn't been run.
    - Fix: mark 6.9 as "done except §7".

---

## What I checked and found fine

- **NETWORK lane** (`job_queue.vala`): one network job at a time per repository, in parallel with
  READ and WRITE. It's refreshed with `request_refresh` instead of suspending the watcher, and
  `cancel` and `cancel_all` cover pending network jobs.
- **Pull** is split into a NETWORK fetch plus a WRITE `merge` / `rebase`. Conflicts → `CONFLICTS`
  with the Stage 7 message. `--ff-only` divergence → `NOT_FAST_FORWARD` with a Merge / Rebase
  choice.
- **Push** uses `--porcelain` with exit codes 0 and 1. Per-ref rejection maps to `REJECTED_NON_FF`
  or `REMOTE_REJECTED` with server messages. Force is always `--force-with-lease=<dst>:<oid>`.
- **Askpass server:**
  - It checks the directory's owner and `0700` mode, and the socket is `0600`.
  - The 128-bit token comes from `/dev/urandom`.
  - Unknown tokens are refused, and tokens are revoked when the job ends.
  - Host-key answers are limited to `yes` / `no`.
  - The token is masked in debug lines.
- **Clone:** non-empty targets are refused up front. A cancelled clone removes only a directory we
  created that holds nothing but `.git`. The registry and main window open as for init.
- **ErrorMapper ordering:** host key and auth are matched before the generic "could not read from
  remote repository" → `NETWORK`, so SSH auth and not-found failures aren't misreported as network
  errors.
