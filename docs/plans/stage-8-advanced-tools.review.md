# Review — Stage 8: Investigate, reflog, agents, preferences

## Second re-check: leftovers A–C (2026-12-08)

A, B and C are fixed. **Stage 8 is done** apart from the §7 manual checklist (real Claude and
Codex runs). Suite: **64/64**, run one at a time, with no new warnings and no GTK criticals in
the log. Probes P1–P3 still pass.

- **A ✅** `append_and_emit_event` no longer calls the synchronous `events_for`.
  - While a session's history hasn't loaded, live events go into a pending list, and an off-thread
    `load_events_async` starts if one isn't already running.
  - The load reads the file only up to the size taken before the read starts, then appends the
    pending events. Lines persisted during the load are therefore neither read twice nor lost.
  - Test: resuming a never-opened session with a 12 000-event transcript returns in under 10 ms,
    and the merged list has both the file's last event and the new prompt.
- **B ✅** Blame origins get their own `InvestigateMatchKind.BLAME_ORIGIN` and no longer take the
  line-history "score 100 % when unreadable" path. Test: an unreadable origin is dropped instead
  of shown.
- **C ✅** Stdin writes go through a queue drained by one async writer. Steer appends to it while
  the first prompt is still being written, and stdin is closed only once the queue is empty.
  Test: a mock reads two lines and confirms the full first prompt arrives, then the steer
  message.
- **Remaining edge, cosmetic:** if the synchronous `events_for` (demo mode, or a session with no
  transcript file) fills the cache while an async load is still running, that load returns the
  cached list and its pending events are never merged into it. Those events stay in the
  transcript file and appear on the next reopen. Not worth a change now.

## Re-check of the fixes (2026-12-08)

**Verdict: ready to mark done**, apart from the §7 manual checklist, which needs real Claude and
Codex runs. All three must-fix and all four should-fix findings are fixed, and each fix has a
test. The probes that showed them now pass. Exit criteria 1–6 are met.

**Suite:** clean scratch build of the current tree, no new Vala warnings in `src/`. **64/64
pass**, run one at a time.

**Probes, re-run:**

| # | Finding | Before | Now |
|---|---|---|---|
| P1 | 3 large diff | `Argument list too long` at 132 KiB | prompt goes over stdin; reply "Add big file" |
| P2 | 1 Keep Branch | worktree left on disk and registered; branch couldn't be checked out | worktree removed; `git switch` to the kept branch works |
| P3 | 4 shared flag | steer support false after a one-shot | stays true |
| P4 | 5 transcript | 918 ms, 113 055 events | 5 000-event tail; the UI path loads it off-thread (see A) |

**Per finding:**

1. ✅ `delete_session_async` now takes `remove_worktree` and `delete_branch` separately.
   - Keep Branch removes the worktree (non-force) and keeps the branch.
   - With a dirty worktree, Keep Branch refuses and says why; Delete Everything still asks a second
     time.
   - Tests in `services_agents` and `advanced_workflow` switch to the kept branch afterwards.
2. ✅ The checks moved into `confirm_session_launch_async`, which the composer and the Audit /
   Write Tests presets both call. Cancelling a preset deletes its draft. The `advanced_workflow`
   test sets the default sandbox to Full Access and asserts both dialogs appear, and that the
   first-session dialog shows the command and working directory.
3. ✅ One-shot prompts go to stdin for both providers (Claude `-p` with no positional prompt;
   Codex `exec … -`). Stdin is closed after the write. Tested with a 195 KiB prompt through a mock
   binary that counts the bytes it receives.
4. ✅ `force_one_shot` is gone. One-shot mode comes from `req.max_turns`, both in the provider and
   in `AgentProcess.send_steer`.
5. ✅ Transcripts are read from the end: the last 5 000 events, older ones paged in 500 at a time
   when the user scrolls to the top. `rebuild_rows` uses `load_events_async`, off-thread.
   - Tested on 12 000 events: dispatch under 10 ms, longest main-loop stall under 100 ms, and the
     older page lines up correctly.
   - The in-memory list and the row list are both capped. The launch-parameters row is kept when
     old rows are dropped.
6. ✅ README corrected: the list of scrubbed variables matches the code, and it says
   `SSH_AUTH_SOCK` is kept on purpose.
7. ✅ With nothing staged, "Generate commit message" now says "Stage changes first". The consent
   dialog lists up to 8 file names, then "+n more".
8. ✅ Blame hunks whose `orig_path` differs become candidates. Search hits that score under 35 %
   are re-read from the first parent (using the old path for renames), which catches the source
   side of a move.
9. ✅ A failed identity write shows "Unable to Save Git Identity" and keeps the wizard open
   (tested by pointing `GIT_CONFIG_GLOBAL` at a directory).
10. ✅ Per-provider model lists. Effort goes up to `xhigh` / `max` for Claude and `xhigh` for Codex
    (`max` is mapped to `xhigh` for Codex). Preferences offers the same five levels.
11. ✅ Stdout is read as raw lines and repaired with `make_valid`. Tested: an invalid line between
    two valid ones no longer stops the reader.
12. ✅ The startup prune and the missing-worktree prune both run as `WorktreePruneJob` write jobs.
13. ✅ The plan's branch naming now says `nogit/agent/<slug>-<id>`. The §7 checklist is still
    pending.

**Baselines:** six changed. The pixel differences are small and confined to the agent composer
drop-downs, the Investigate candidate list (one more candidate from the blame source), the
Repository Settings header and two agent-list rows in the Standard window. I looked at
`investigate.png` before and after; the demo data was already weak (every candidate 68 % on the
same lines), and that's unchanged.

**Left, all minor:**

- **A.** The synchronous `events_for` is still used when an event arrives for a session whose
  rows were never loaded (`append_and_emit_event`, `agent_service.vala:1121`), and by demo mode.
  On a 40 MiB transcript it takes **101 ms** on the main thread (P4), down from 918 ms. That can
  only happen if a session is resumed before its transcript finished loading. Using the async
  load there too, or just appending to an empty list until the load completes, would remove it.
- **B.** Blame-origin candidates are created with `from_line_history = (orig_path != path)`
  (`investigate_service.vala:414`). This flag means "line history", so a
  moved-code candidate whose blob can't be read is shown as a 100 % match, the same as a
  line-history entry. The kind isn't shown in the UI, so only that edge case is visible. Use a
  separate flag or match kind for blame origins.
- **C.** A Steer sent while the initial prompt is still being written asynchronously to stdin
  hits "stream has outstanding operation" and returns false, with the prompt already shown in
  the transcript. This needs a very large first prompt or a slow child; queueing the steer
  behind the initial write would close it.

---

## Original review (2026-12-08)

Reviewed on 2026-12-08 against [stage-8-advanced-tools.md](stage-8-advanced-tools.md).
Stage 8 is **uncommitted**: 73 modified and 23 new files, about +6 200 / −320, on top of
`603f642`.

**Suite:** clean scratch build, no new Vala warnings in `src/`. **64/64 pass**, run one at a
time. The new suites are `services_agents` and `advanced_workflow`.

**Verdict: close, but not ready to mark done.** Most of the stage works:

- Investigate: line history across renames, pickaxe plus similarity scoring, five perspectives,
  breadcrumbs;
- the reflog and recyclable-commit groups, with "Restore as Branch…";
- the agent runtime: process groups, stop escalation, environment scrubbing, transcript
  persistence, restart recovery, providers off by default;
- the Preferences draft/apply model, the welcome wizard's steps 1 and 3, and the new Repository
  Settings tabs.

Three things block it:

- The **default** delete option leaves the agent's worktree behind with no session pointing at
  it, and the "kept" branch can't be checked out (finding 1).
- The Audit and Write Tests presets start a full agent session that skips both the first-session
  confirmation and the Full Access confirmation (finding 2). That breaks exit criterion 3 and
  the plan's "Full access needs a separate confirmation each time" rule.
- "Generate commit message" fails on any staged diff over about 128 KiB, below the 200 KiB cap
  the preset itself applies (finding 3).

Probes: `tests/test_probe8.vala`, a throwaway executable in a scratch copy. Each probe is quoted
under its finding. Findings marked "from code" were read, not run.

---

## Must fix

### 1. "Delete Session, Keep Branch" orphans the worktree and locks the branch

`delete_session_flow` (`agent_pane_binder.vala:939`) offers "Delete Session, Keep Branch" as the
**default** button. It calls `delete_session_async (…, remove_worktree_and_branch = false)`,
which skips `worktree remove` entirely (`agent_service.vala:582`). It then deletes the session
folder, so NoGit forgets the worktree exists.

```
PROBE2 'Delete Session, Keep Branch': sessions left=0 worktree dir exists=true still registered=true
       | git switch nogit/agent/claude-pq9dr0 -> now on main
```

- The worktree under `$XDG_DATA_HOME/nogit/worktrees/…` stays on disk and in
  `git worktree list` forever. `reconcile_repository_async` only prunes worktrees whose folder is
  gone, so it never cleans this up.
- The branch the user chose to keep can't be checked out in the main repository, because git
  refuses a branch that another worktree holds. The switch silently stayed on `main`.
- Any uncommitted work in that worktree is now in a hidden folder nothing in the UI points to.
- **Fix:**
  - "Keep Branch" should run `worktree remove` (non-force) and keep only the branch.
  - If the worktree is dirty, either refuse and say so, or keep the session (status "Worktree
    kept").
  - Add a test that deletes with Keep Branch and then switches to the branch.

### 2. The Audit / Write Tests presets skip the first-session and Full Access confirmations

From code. `run_preset` (`agent_pane_binder.vala:517`) handles the worktree presets with
`tab.create_draft (prov)` and then `tab.send_or_steer_async (vm, preview.prompt)`. That goes
straight to `start_session_async`. The two confirmations live only in `submit_composer_async`
(`:758` Full Access, `:770` first session), which this path never calls.

- The draft takes its sandbox from `ai-default-sandbox` (`create_draft_session`,
  `agent_service.vala:280`). If the user picked Full Access as the default in Preferences, a
  preset starts a `--permission-mode bypassPermissions` session with no confirmation at all.
- The preset's own consent dialog shows the prompt text, not the command line and working
  directory that exit criterion 3 requires for the first session.
- **Fix:** move both checks into one helper that every path calls before
  `start_session_async` / `resume_session_async`: the composer, the presets, and anything added
  later. Test it with the default sandbox set to Full Access.

### 3. "Generate commit message" fails on staged diffs over ~128 KiB

`ClaudeCodeProvider.build_command` passes the one-shot prompt as a single argv element after `--`
(`claude_code_provider.vala:76`). `CodexProvider` does the same (`codex_provider.vala:69`).
Linux limits one argument to 128 KiB (`MAX_ARG_STRLEN`), but `PromptPresets` caps the diff at
200 KiB (`prompt_presets.vala:77`), so prompts between the two sizes can't be launched.

```
PROBE1 prompt bytes=132177 reply=[] error=[Failed to execute child process "…/claude" (Argument list too long)]
```

That's a 3 000-line staged file. The same failure hits "Explain current diff".

- **Fix:** send one-shot prompts on stdin. `claude -p` reads the prompt from stdin when none is
  given on the command line. Keep argv for flags only, and add a test with a ~190 KiB diff.

---

## Should fix

### 4. Running a one-shot preset breaks steering of every running Claude session

`ClaudeCodeProvider` stores `force_one_shot` on the provider object (`claude_code_provider.vala:10`,
`:39`), and `supports_stdin_steer ()` returns `!force_one_shot`. `AgentService` keeps one shared
provider instance (`agent_service.vala:37`), so a one-shot run flips the flag for every session.

```
PROBE3 long session steer supported before one-shot=true, after a one-shot on the same provider=false
```

After any "Generate commit message" or "Explain diff", Steer on a running Claude session:

- fails in `AgentProcess.send_steer` (it re-checks the provider);
- makes `steer_session_async` take the Codex path: stop the turn, then `--resume`.

So the user's in-flight turn is interrupted instead of steered. `build_launch_preview` also calls
`build_command` on the shared instance, which flips the flag back.

- **Fix:** derive one-shot mode from the request (`req.max_turns == 1`), or store it on the
  `AgentProcess`. Never keep it on the provider.

### 5. Opening a session with a large transcript blocks the main loop for about a second

`events_for` (`agent_service.vala:627`) reads all of `events.jsonl` with `FileUtils.get_contents`
and parses every line on the main thread.

```
PROBE4 events_for on a 40 MiB transcript: 113055 events, 918 ms blocking the main thread
```

The cap is 50 MiB. This fails exit criterion 5's "never stalls over 50 ms", and the plan's "the UI
keeps at most 5 000 rows per session and loads older ones on scroll-up" isn't implemented.

- **Fix:** parse off-thread, and keep only the last N events in the list.

### 6. README claims environment scrubbing that doesn't happen

README §"AI Agents & Privacy Defaults" says provider processes strip `SSH_AUTH_SOCK` and
`DBUS_SESSION_BUS_ADDRESS`. `AgentProcess.is_scrubbed_key` (`agent_process.vala:53`) removes
only `NOGIT_*`, `GIT_ASKPASS`, `SSH_ASKPASS`, `SSH_ASKPASS_REQUIRE`, `GIT_EDITOR` and
`GIT_SEQUENCE_EDITOR`, and no provider overrides `configure_env`.

- The plan says everything else is inherited on purpose: agents need the SSH agent to push.
- The README also says Full Access asks "on every turn". That's true only for composer turns
  (finding 2).
- **Fix:** correct the README. If some of these variables really should be removed, decide that
  explicitly; don't let the README imply it.

### 7. "Generate commit message" silently falls back to unstaged changes

From code. `build_commit_message_preview` (`prompt_presets.vala:170`) sends the worktree-vs-HEAD
diff when nothing is staged. The plan says the staged diff only. The consent dialog shows only a
file count, so a user with nothing staged sends files they didn't choose. That matters most for
files they deliberately keep unstaged, such as local configuration.

- **Fix:** with nothing staged, say "Stage changes first", or name the files the dialog will
  send.

---

## Smaller findings

8. **Investigate doesn't use blame's move/copy origins as candidates.**
   - The plan's source (1) was blame `-C -C -M` hunks with a different `orig_path` becoming
     MOVED / COPIED candidates. That blame runs only for display (`load_file_blame`).
   - Pickaxe also reads the blob at `commit` rather than `commit^` for commits that *removed*
     the text (`investigate_service.vala:418`). The move commit's source side therefore scores
     zero and drops out.
   - The E2E test still passes because pickaxe finds the original adding commit. A moved block
     whose distinctive line also appears elsewhere ranks worse than it should.
9. **The welcome wizard ignores a failed identity write.** `finish_flow` calls
   `write_global_identity_async` and then `vm.finish ()` regardless of the result
   (`welcome_wizard_view.vala:178`). `git_error` is set, but the window closes, and the user
   believes the identity was saved.
10. **Agent composer drop-downs:**
    - The model list is the same for both providers: `sonnet`, `opus`, `haiku`, `o4-mini`,
      `gpt-5.3-codex`, `o3` (`agent_pane_binder.vala:527`). Picking a Codex model for a Claude
      session fails at launch.
    - Effort offers only low / medium / high, though Claude accepts `xhigh` and `max` (checked
      in 2.1.335 `--help`).
11. **`AgentProcess` stops reading stdout on the first invalid UTF-8 line.**
    - `read_line_utf8_async` throws, and the loop's `catch` treats it as end of stream
      (`agent_process.vala:334`).
    - The child can then block once the pipe fills, until Stop. From code; JSON output should
      always be valid UTF-8, so this is unlikely.
    - Read raw lines and decode with replacement instead.
12. **`worktree_prune` from `reconcile_repository_async` runs outside the job queue**
    (`agent_service.vala:230`). It isn't serialized with other writes and doesn't suspend the
    watcher, unlike `WorktreeAddJob` / `WorktreeRemoveJob`.
13. **Docs:**
    - The plan says branches are `agent/<provider>-<id>`; the code and README use
      `nogit/agent/<slug>-<id>`. Update the plan's §2 row.
    - §7's manual checklist is still pending. The Claude parser fixtures are hand-written
      (`cwd: /tmp/wt`), as the plan allowed, until the first real recording.

---

## Exit criteria

| # | Status | Notes |
|---|---|---|
| 1 End-to-end workflows | ✅ | `advanced_workflow` covers Investigate, reflog restore, the fake agent lifecycle, the prompt preset, Preferences and the wizard. Gap: the Keep Branch delete path (1). |
| 2 Tests at every layer | ✅ | CLI, fake and view-model tests for the new calls, and parser tests on fixtures. |
| 3 Nothing sent by default | partly | Providers are off by default, and the privacy test with a `PATH` shim passes. The presets bypass the first-session consent (2). |
| 4 No data loss | partly | Force paths need a second, explicit confirmation. Keep Branch hides the worktree (1). |
| 5 Responsive | partly | The Investigate and reflog targets pass in `advanced_perf_targets`. A large transcript stalls for about 1 s (5). |
| 6 Demo / tests offline | ✅ | `FakeAgentProvider`; no test needs a provider binary. |
| 7 CI and manual checks | partly | Suite and baselines green; §7 manual checklist pending. |

---

## What I checked and found fine

- **Agent process:**
  - `setpgid (0, 0)` in the child; SIGINT, then SIGTERM, then SIGKILL to the group, with
    timers.
  - The 64 KiB stderr ring buffer; lines over 64 KiB parsed off-thread.
  - Stdin closed after the last result, so Claude exits when idle.
- **Claude argv:** checked against `claude --help` 2.1.335: `-p`, `--output-format` and
  `--input-format stream-json`, `--verbose`, `--include-partial-messages`, `--effort`,
  `--permission-mode` (plan / acceptEdits / bypassPermissions), `--resume`, `--continue`,
  `--tools ""`. `--max-turns` is accepted, though not listed. The parser maps every documented
  event and keeps unknown lines as progress rows.
- **Provider gate:** `start`, `resume` and `run_one_shot` all refuse a disabled provider.
  Preferences detects whether each provider is installed.
- **Delete safety:** a non-force delete refuses a dirty worktree (`git worktree remove` fails, and
  the session stays). The second confirmation lists every dirty file and unmerged commit, and
  only then passes `--force` / `-D`.
- **Worktree prune:** touches only prunable worktrees under NoGit's own root, falling back to
  removing individual admin entries when unrelated prunable worktrees exist.
- **Restart recovery:** RUNNING becomes STOPPED, and a missing worktree becomes
  WORKTREE_MISSING.
- **Recyclable tips:** one `--no-walk=unsorted` pass, tips with "+n below", sorted newest first.
  "Restore as Branch…" goes through the Add Branch dialog and never resets a branch.
- **Investigate** (ignoring finding 8): `log -L` follows renames; pickaxe uses `-S<text>` as one
  argv element, so there's no option injection; candidates are deduplicated, scored off-thread for
  large blobs, filtered under 35 % and capped at 50. Go deeper and Back keep the frames' cached
  blame.
- **Preferences:** the draft model; OK disabled with an inline error on invalid input;
  global config writes only for changed keys, in order, through `AppServices.set_global_config`;
  an empty value unsets the key; origins shown with `--show-origin --show-scope`.
- **Welcome wizard:** git ≥ 2.38 check through the chosen path; identity written only after a
  confirmation that shows the exact values.
- **Repository Settings:** Credential Helper uses the existing `configure_local_credential_helper`;
  tag grouping is stored as `nogit.tagGroup.*` and used by the branches panel.
