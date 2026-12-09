# Stage 8 — Advanced tools: Investigate, reflog, agents, preferences: implementation plan

**Date:** 2026-12-08
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 8
**Starts from:** Stage 7, committed as `603f642` (review findings fixed, 62 green tests). What
already exists:

- **Blame:** `BlameViewModel` with porcelain blame (`-w`, `-M`, `-C`×n, `-L`). Its line history
  walks `previous` one blame call at a time. The Blame window's menu already has an
  `Investigate...` item (`repo.investigate`), but nothing implements that action.
- **Reflog and recyclable commits:**
  - `GitBackend.reflog (ref, max)` and `ReflogParser`.
  - `ReflogListViewModel`: the last 50 HEAD entries, shown only in the Standard History window.
  - `recyclable_commits` (`log --reflog --not --branches --tags --remotes`, stash tips excluded
    over stdin).
  - The graph's `view.show_recyclable` toggle.
  - Every write records the pre-operation HEAD in `OperationLog`.
- **Worktrees:** the only support is `ErrorMapper` turning "used by worktree at" into a friendly
  error. There's no `worktree` read or write operation.
- **Settings:** `SettingsService` (GSettings `dev.nogit.NoGit`, 17 keys, an in-memory fallback
  when the schema is missing).
- **Repository Settings:** Identity and Remotes tabs work. Credential Helper and Tag-Grouping are
  disabled placeholders.
- **Welcome wizard:** only "Step 2 of 3" (window style and theme) is real.
- **Mock screens on `SampleData`:** `investigate`, `agent_window`, the Standard window's Agents
  mode, and `prefs_window`. Of the 16 Preferences categories, only "User Interface" has a page,
  and its OK and Cancel just close the window.
- **Unwired menu items:** `app.preferences`, `app.agent_window`, `repo.investigate`, and the
  prompt presets `view.prompt_commit`, `view.prompt_diff`, `view.prompt_audit` and
  `view.prompt_tests`.
- **Tools on this machine:** git 2.56.1. Claude Code 2.1.335 is installed; its `--help` was read,
  but no prompts were sent. Codex isn't installed.

**Estimate:** 11–13 working days (steps 8.1–8.11). The roadmap says 5–7. Two parts are each as
large as a Stage 7 step:

- the agent runtime: long-lived provider processes, streamed events, worktree lifecycle, and
  restart recovery;
- Investigate's origin search, which runs several git queries per selection and scores the
  results.

## 1. Goal

NoGit gets four new capabilities:

- **Investigate:** select lines and find where the code came from: the commit that last touched
  each line, older commits in other files it was moved or copied from, and the full line history,
  with each candidate scored by similarity.
- **Recover:** browse the reflog of any ref, and the commits that no branch, tag or remote still
  reaches. Restore any of them as a branch, or check out, cherry-pick or compare them.
- **Agents:** run Claude Code (and Codex, when installed) sessions, each in its own git worktree
  and branch. Watch the conversation, tool uses and shell commands live. Steer, stop and resume a
  session, then compare its branch with the base and merge it back through the Stage 7
  operations.
- **Configure:** a working Preferences window, the remaining Repository Settings tabs, and the
  rest of the welcome wizard (git executable check, global identity).

Not in this stage:

- Git LFS management. The LFS tab shows read-only status; installing, tracking and migrating are
  Stage 9 robustness work.
- A general worktree manager UI. Worktrees are listed and handled only where agents need them,
  plus the existing friendly error when a branch is checked out elsewhere. Stage 9 adds the rest.
- Keyboard-shortcut editing and the shortcuts window (Stage 9 accessibility).
- Voice input. The composer's Mic button is hidden.
- Any agent provider other than Claude Code and Codex, any NoGit-side sandbox, and remote or cloud
  agent sessions.
- Spell checking, hosting-provider integrations, a proxy page (git's `http.proxy` is on the Git
  Config page instead), and an update checker.
- `git fsck` dangling-object recovery. Recyclable commits come from reflogs only; unreachable
  objects that no reflog mentions stay invisible.

**Exit criteria**

1. **End-to-end workflows.** An integration test drives the window actions against fixture
   repositories. Each workflow must pass:
   - **Investigate:** blame → select lines → Investigate. The candidates include the original file
     the block was moved from, with ≥ 90 % similarity. "Go deeper" moves to that origin, and the
     Log perspective lists the block's line history across a rename.
   - **Reflog:** a hard reset that drops two commits → the dropped tip appears under Recyclable
     Commits → "Restore as Branch…" → the branch points at it. The reflog of `main` lists the
     reset.
   - **Agents (fake provider):** start a session → a worktree and an `agent/fake-<id>` branch are
     created → streamed messages, a tool use and a bash command appear → Steer → Stop → Resume →
     the agent's commit is visible → Compare with base → Merge back into `main` → Delete session
     removes the worktree and the merged branch.
   - **Prompt preset:** "Generate commit message" fills the commit dialog from the staged diff
     (fake provider).
   - **Preferences:** change the theme, diff context lines, pull strategy and the global
     `user.email` → OK → settings and `git config --global` change. Cancel changes nothing.
   - **Welcome wizard:** with no global identity, step 3 asks for one and writes it only after an
     explicit confirmation.
2. **Tests at every layer.** Each new git operation (`worktree_*`, `global_config` read and
   write, `line_history`, `pickaxe`, reflog walking in `log`) has a `CliBackend` / `CliOperations` test on a
   real repository and a `FakeGitBackend` test. Each new view model has headless tests, and each
   provider adapter has recorded-transcript parser tests.
3. **Nothing is sent anywhere by default.** No provider process starts until the user turns that
   provider on in Preferences → AI Integration. The first session and the first prompt preset each
   show the exact command line and the working directory once, and ask for confirmation. Tests
   assert that no provider binary runs while providers are off.
4. **No data loss.**
   - Deleting a session never removes a worktree with uncommitted changes or a branch with
     unmerged commits without a separate, explicit confirmation that names them.
   - Every restore from the reflog or recyclable commits creates a branch or switches to it; none
     resets an existing branch.
   - Preferences and the welcome wizard never write `git config --global` without showing the
     key and new value.
5. **Responsive.**
   - Investigate shows the blame perspective for a 50-line selection in a 20 000-line file within
     500 ms. Candidates stream in afterwards, and Cancel stops the search at once.
   - An agent session streaming 1 000 events per second never stalls the main loop over 50 ms.
   - The Recyclable Commits group loads for a repository with 5 000 reflog entries within 300 ms.
6. **Demo mode and tests stay offline.** Demo mode uses `FakeAgentProvider` and
   `FakeGitBackend`. No test needs network access, a provider account or an installed provider
   binary.
7. **CI and manual checks.**
   - `./ci.sh` is green desktop and headless.
   - Inspected baselines for `investigate`, `agent_window`, `standard_agents`, `prefs_window` (one
     per implemented category page), `welcome_wizard` steps 1 and 3, and `repo_settings`.
   - The manual checklist (§7) is run once and recorded in §8.

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| Layering | New services: `InvestigateService` and `AgentService` (in `services`); `AgentProvider` adapters in `services/agents/providers/`. New core models: `WorktreeInfo`, `LineRange`, `OriginCandidate`, `AgentSessionInfo`, `AgentEvent`. Pure scoring code goes in `core/util/similarity.vala`, testable with no git. Views only bind view models, as in Stages 4–7. |
| Read API additions | `GitBackend` gets `worktrees ()` (`worktree list --porcelain -z`); `line_history (path, range, rev)` (`log -L<s>,<e>:<path> -s --format=<NUL record>`); `pickaxe (PickaxeQuery)` (`log -S`/`-G` with `--name-only -z`, a max count, optional `--all`); and `global_config ()` (`config --global -z --list`; an empty result when the file doesn't exist). `log -L` follows renames by itself (checked on 2.56.1: an `x.txt` → `z.txt` rename is followed). `-s` with `-L` was checked on 2.56.1; on older git that rejects it, fall back to parsing the patch output with `DiffParser`. |
| Write API additions | `GitOperations` gets `worktree_add (path, new_branch, start)` (`worktree add -b`), `worktree_remove (path, force)`, `worktree_prune ()` and `set_global_config (key, value?)` (`config --global [--unset]`). Worktree writes are `JobKind.WRITE` jobs on the owning session. Global config writes run as a session-less write job in the global lane, so two Preferences windows can't race. |
| Investigate search | Three sources, run as one cancellable read job that streams results: **(1)** `blame -w? -M -C -C --porcelain -L<range>`: each line's last commit and, for moved or copied lines, the source file and line. **(2)** `line_history` for the range: the commits that changed the block, across renames. **(3)** pickaxe `-S<most distinctive line>`, capped at 200 commits, finds commits that added or removed that text in *other* files. For each (commit, file) found, the matching window is read from the blob (`commit:file`, or `commit^:file` for a removal) and scored. **Why (3) is needed:** blame's copy detection ignores blocks under about 40 alphanumeric characters (checked: a 3-line copy wasn't attributed), so short moved blocks have to be found by pickaxe and scoring. |
| Similarity | `Similarity.score (a_lines, b_lines, ignore_ws)` is the average of token-set Jaccard (identifiers, numbers, punctuation) and line LCS ratio, as a whole percentage. A candidate window is the best-scoring window of the same line count ±25 % in the blob. Candidates with the same (commit, path, range) are merged and sorted by score, then date. Scores at or above 90 % get the "pass" pill, 60–89 % "ahead", lower "remote" (the mockup's colours). |
| Investigate navigation | Each "Blame (go deeper)" pushes a step onto a breadcrumb stack: (revision, path, range). The step for a candidate is `candidate.commit^`, candidate path, candidate range. The navigation canvas draws the stack as a short commit chain, with the files as labels ("propulsion.html ← controls.html"). Back pops a step. |
| Reflog UI | The live branches panel gets the two groups the mockup already shows: **Reflog** (HEAD, last 50 entries, then "Show all…") and **Recyclable Commits**. Recyclable Commits lists only *tips*: recyclable commits that no other recyclable commit has as a parent, with subject, date and how many commits hang below each. Selecting either kind of row selects the commit in the graph and turns on `show_recyclable` when needed. Per-branch reflog: branch context menu → "Show Reflog" opens the existing `scoped_git_log` window with a reflog scope. Its `GraphPanelViewModel` then walks `log -g <ref>`: a flat list with no lanes, each row showing the selector and reflog message. The commit details, files and changes panels work unchanged, and there's no new screen. |
| Restore rules | From any reflog or recyclable row: **Restore as Branch…** (Add Branch dialog prefilled with `restore/<short-oid>`), **Check Out (detached)**, **Cherry-Pick onto current**, **Show Changes** (selects the commit; the files and changes panels show its diff), **Copy ID**. NoGit never resets an existing branch from these menus; that stays in the graph's Reset menu, with its existing confirmation. |
| Worktree location | Agent worktrees go in `$XDG_DATA_HOME/nogit/worktrees/<repo-name>-<hash8 of git common dir>/<session-id>`. That keeps them out of the user's project folders, unlike `../<repo>-agent-<id>`, and out of `/tmp`, so they survive a reboot. The location is configurable in Preferences → AI Integration. `worktree add` runs on the main repository, and the path is recorded in the session file. On startup NoGit runs `worktree prune` (dry run first) only for worktrees under its own folder that no longer exist on disk. |
| Branch naming | `nogit/agent/<slug>-<id>`, where `<id>` is the session's 6-character base-36 ID (`nogit/agent/claude-k3x9q2`). `RefNameRules` checks the name. If it collides, a suffix is added. The base is the current branch, or a branch picked in the new-session form. It is recorded in the session file, since Compare and Merge back need it. |
| Provider processes | `AgentProvider.spawn (AgentLaunch) → AgentProcess`. Each adapter builds an argv (no shell), working directory = the worktree. Stdout is read line by line on the main context with `GLib.DataInputStream.read_line_async`. Each line is parsed into `AgentEvent`s off-thread when it's over 64 KiB, otherwise inline. Stderr is kept in a 64 KiB ring buffer for error reports. The child gets its own process group, so Stop can send SIGINT, then SIGTERM after 3 s, then SIGKILL after 10 s, to the group. NoGit's own variables are removed from the child environment: askpass socket, `GIT_ASKPASS`, `GIT_EDITOR`, `GIT_SEQUENCE_EDITOR`, `NOGIT_*`. Everything else, such as `HOME`, `PATH` and the provider's own authentication, is inherited. |
| Claude Code adapter | Checked against `claude --help` 2.1.335. Command: `claude -p --output-format stream-json --input-format stream-json --verbose --model <m> --effort <low…max> --permission-mode <mode> [--resume <id>]`. The prompt and any later Steer messages are written to stdin as stream-json user messages, so Steer doesn't restart the process. Events: `system/init` (session id, model, tools), `assistant` (text and `tool_use` blocks), `user` (`tool_result`), `result` (success or error, cost, turns). Sandbox choice → `--permission-mode`: Read only → `plan`; Workspace write → `acceptEdits`; Full access → `bypassPermissions`, which needs its own confirmation each time it's chosen. **Unverified until the manual checklist:** the exact event JSON, which is recorded once into `tests/fixtures/agents/claude-*.jsonl`. Parser tests use those recordings. |
| Codex adapter | Codex isn't installed here, so the adapter is written from Codex's documented `codex exec --json` JSONL format (`thread.started`, `turn.*`, `item.*` of type `agent_message` / `reasoning` / `command_execution` / `file_change`, `error`) with `-m`, `--sandbox read-only\|workspace-write\|danger-full-access`, `-c model_reasoning_effort=…`, `-C <dir>`, and `codex exec resume <id>` for Resume. Codex exec has no streaming input, so Steer is "stop, then resume with the new message". The UI labels it "Steer (restarts the turn)". The adapter is marked **experimental** until a manual check against an installed Codex. If `codex --version` fails, the provider is shown as "Not installed" and can't be turned on. |
| Unknown events | Each adapter maps what it knows. Any other line becomes a collapsed "Raw event" row with the JSON, rather than an error, so a provider update degrades instead of breaking. A non-JSON stdout line becomes a plain text row. The adapters check the provider version at startup and log it with each session. |
| Session persistence | Each session is a folder under `$XDG_DATA_HOME/nogit/agents/<repo-key>/<session-id>/`: `session.json` (provider, model, effort, sandbox, base branch, worktree path, agent branch, provider session id, status, timestamps, title) and `events.jsonl` (raw provider lines, append-only, capped at 50 MiB with a "transcript truncated" marker). After a restart the transcript is replayed, and a session that was running becomes "Stopped (NoGit closed)" and can be resumed with the provider session id. Nothing is stored in the repository. |
| Quit with running sessions | Closing the last window while sessions run asks "Stop 2 running agent sessions?". Stop all stops them and quits; Cancel keeps the window open. NoGit doesn't detach provider processes. |
| Prompt presets | Presets are one-shot, tool-less runs. **Generate commit message**: `git diff --cached` (capped at 200 KiB, binary files listed by name only) goes to the provider with a fixed instruction, and the reply fills the commit dialog's message, never commits. **Explain current diff**: the selected diff is sent and the answer shows in a new session row without a worktree. **Audit / Write tests**: start a full worktree session with the preset prompt. Every preset shows what will be sent (size, file count) the first time, with "Don't ask again for this preset". |
| Preferences model | `PrefsViewModel` keeps a draft copy of every setting it shows. OK applies the draft (GSettings plus queued global git config writes) and closes; Cancel drops it; Apply-on-OK only. Validation (git path runs, numbers in range, a valid email) disables OK with an inline message. A setting marked "*" says it needs a restart, as in the mockup. |
| Settings additions | New GSettings keys: `date-format`, `time-format`, `double-click-action`, `filename-matching`, `show-welcome`, `suppressed-confirmations` (as), `ai-providers-enabled` (as), `ai-claude-path`, `ai-codex-path`, `ai-default-provider`, `ai-default-model` (a{ss}), `ai-default-effort`, `ai-default-sandbox`, `ai-worktree-root`, `ai-confirmed-presets` (as), `investigate-follow-renames`, `investigate-ignore-ws`. The in-memory fallback gets the same keys. |
| Not-yet categories | Preferences shows only implemented categories: User Interface, Built-In Text Editors, Commands, Git Executable, Git Config, Authentication, AI Integration, Privacy, Low-level Properties. The other seven rows of the mockup's list are hidden, not disabled. The footer's "preferences.yml" label becomes "Stored in GSettings (dev.nogit.NoGit)". |

## 3. Features and entry points

| Feature | Git / process | Entry points | Result handling |
|---|---|---|---|
| Investigate selection | blame `-M -C -C`, `log -L`, `log -S` (§2) | Blame window menu Investigate... and a new selection context-menu item; Log / Working Tree / Standard file context menu Investigate...; `investigate_open_btn` | Opens `investigate` on the file and range; candidates stream in; status bar "4 candidates · 94 % top match" |
| Go deeper / back | the same three queries at `commit^` | `investigate_deeper_btn`, double-click a candidate, a Back button on the navigation strip | The breadcrumb and canvas update |
| Perspectives | — | `investigate_persp_*` radio buttons | Blame / Blame+Origins / Origins / Diff / Log layouts (§5.2) |
| Reflog group | `reflog HEAD` | Branches panel in Log and Standard History | Select → graph selection; context menu with the §2 restore actions |
| Branch reflog | `log -g <ref>` | Branch context menu Show Reflog | `scoped_git_log` with a reflog scope |
| Recyclable Commits | `recyclable_commits` + parent links | Branches panel group; the graph toggle (exists) | Tips with "+3 below"; restore actions |
| Agent session | `worktree add -b`, provider CLI | Agent window New Claude / New Codex Conversation; Standard Agents mode; `app.agent_window` | Session row with live status (Starting / Running / Waiting / Stopped / Failed / Done) |
| Steer / Stop / Resume | provider stdin, signals, `--resume` | Composer and header buttons | Messages append; status updates |
| Open Worktree / Compare / Merge back | `Gtk.FileLauncher` on the folder, the graph filtered to base and agent branch, Stage 7 merge | Session header buttons and context menu | Opens the file manager / Log window showing the two branches / MRC dialog prefilled |
| Delete session | stop, `worktree remove`, `branch -d` | Session context menu | Confirmation lists uncommitted files and unmerged commits; force options need a second confirmation |
| Prompt presets | provider one-shot | Prompts ▾ menu (agent window, Standard composer); a new "Generate Message" button in the commit dialog | §2 |
| Preferences | GSettings, `config --global` | `app.preferences` in every window's menu | §5.9 |
| Welcome wizard | `git --version`, `config --global user.*` | First run | §5.10 |
| Repository Settings tabs | `config --local credential.helper`, `nogit.tagGroup.*`, `.gitattributes` | `repo_settings` | §5.10 |

## 4. Steps

| Step | Content | Done when | Estimate |
|---|---|---|---|
| 8.1 | **Foundations**: core models, the read and write API additions from §2 in CLI and fake backends, `Similarity`, new GSettings keys, `RefNameRules` for agent branches | CLI and fake tests for every new call; similarity unit tests | 1 d |
| 8.2 | **Investigate service and view model**: `InvestigateService` (three sources, streaming, cancel, breadcrumb), `InvestigateViewModel` (perspectives, candidates, selected candidate diff, line history, status) | the Investigate workflow in exit criterion 1 passes headless on a fixture; perf target met | 1.5 d |
| 8.3 | **Investigate window**: bind `tool_investigate.ui` (navigation canvas, blame with selection, candidates list, diff pane, perspective layouts, toolbar toggles), `repo.investigate` from every entry point | the window workflow; baseline inspected | 1 d |
| 8.4 | **Reflog and recyclable commits**: live Reflog and Recyclable Commits groups, tip computation, restore actions, `scoped_git_log` reflog scope (`log -g`), "Show all…" | the reflog workflow passes in Log and Standard windows | 1 d |
| 8.5 | **Agent runtime**: `AgentProvider` interface, `ClaudeCodeProvider`, `CodexProvider`, `FakeAgentProvider` (scripted JSONL), `AgentProcess` (line reader, process group, stop escalation, environment scrubbing), event parsers with recorded fixtures | parser tests on recordings; the fake provider drives start / steer / stop / resume; 1 000 events/s stall test | 1.5 d |
| 8.6 | **Agent service**: `AgentService` (per-repository session registry, worktree and branch lifecycle, persistence and replay, restart recovery, quit prompt), consent gate | the service-level agent workflow headless; restart replays a transcript | 1.25 d |
| 8.7 | **Agent UI**: `AgentWindowViewModel`, `AgentSessionViewModel` (message rows, collapsed tool-use and bash groups, raw rows), composer (model, effort, sandbox), bind `tool_agent_window.ui` with repo tabs, and the Standard window's Agents mode using the same view models; Open Worktree / Compare / Merge back / Delete | the agent window workflow in both places; baseline inspected | 1.5 d |
| 8.8 | **Prompt presets**: the four presets, commit dialog "Generate Message", consent and size preview | the prompt-preset workflow | 0.5 d |
| 8.9 | **Preferences**: `PrefsViewModel` with draft and apply, nine category pages, global git config page through the global write lane, validation | the preferences workflow; baselines per page | 1.25 d |
| 8.10 | **Welcome wizard and Repository Settings**: wizard steps 1 and 3, Credential Helper / Tag-Grouping / Git LFS (read-only) tabs, tag grouping applied in the branches panel | the wizard workflow; tabs saved and reloaded | 0.75 d |
| 8.11 | **End-to-end, performance, baselines, docs, CI, manual checklist** | exit criteria 1, 5, 6, 7 | 0.75 d |

Order: 8.1 first. 8.2 → 8.3 and 8.5 → 8.6 → 8.7 → 8.8 are two independent chains, and 8.4,
8.9 and 8.10 depend only on 8.1. 8.11 last.

## 5. Step details

### 5.1 Foundations (8.1)

- **Core models:**
  - `WorktreeInfo { path, head (Oid?), branch?, detached, bare, locked (reason?), prunable (reason?) }`.
  - `LineRange { start, end }` (1-based, inclusive, validated).
  - `PickaxeQuery { text, regex (bool), paths, max_count, all_refs }`.
  - `LineHistoryEntry { commit, path_at_commit, hunk (FileDiff?) }`.
  - `OriginCandidate { commit, path, range, snippet, score, source (BLAME / HISTORY / PICKAXE), relation (SAME_FILE / MOVED / COPIED / REMOVED_FROM) }`.
  - `AgentSessionInfo` and `AgentEvent` (kind: SESSION_STARTED, TEXT, TEXT_DELTA, TOOL_USE, TOOL_RESULT, COMMAND, FILE_CHANGE, REASONING, RESULT, ERROR, RAW; plus fields).
- **`CliBackend`:**
  - `worktrees`: porcelain `-z` records split on the empty field (checked on 2.56.1: `worktree <path>\0HEAD <oid>\0branch <ref>\0\0`). Accept `detached`, `bare`, `locked [reason]` and `prunable [reason]`.
  - `line_history`: `log -L<s>,<e>:<path> -s --format=%x1e<log format>` after `--end-of-options`. Use the patch-parsing fallback when git rejects `-s` with `-L`; probe this once per `CliBackend` instance and cache the answer next to the detected `GitVersion`.
  - `pickaxe`: `log -S<text>|-G<regex> --format=<record> --name-only -z -n <max>`. The text goes after `-S` as one argv element; never through a shell.
  - `log` with `LogQuery.walk_reflogs`: adds `-g` and the `%gd`/`%gs` fields (§5.4).
  - `global_config`: `config --global -z --list`. Exit 1 with no file means an empty result.
- **`CliOperations`:**
  - `worktree_add`, `worktree_remove` (`--force` only when asked), `worktree_prune` (`--dry-run` first, then the real run only for the listed paths under NoGit's root), `set_global_config`.
  - New `ErrorMapper` cases: "already exists" for the worktree path, "contains modified or untracked files" (`WORKTREE_DIRTY`), "is not a working tree".
- **`FakeGitBackend`:** worktrees as extra checkouts sharing the fake object store and refs; the line history of sample files; pickaxe over sample blobs; a global config map.
- **`Similarity`:** tokenizer, Jaccard, LCS ratio, best window. Tests cover identical, reindented (with and without ignore-ws), renamed identifiers, 3-line blocks, and empty input.

### 5.2 Investigate service and view model (8.2)

- **`InvestigateService.run (InvestigateRequest, CandidateSink, Cancellable)`**, where the request
  is { path, revision?, range, follow_renames, ignore_ws }:
  1. Blame the range. Emit `blame_ready (lines)` straight away; the Blame perspective needs only
     this.
  2. Turn blame hunks whose `orig_path` ≠ `path` into MOVED or COPIED candidates. For hunks in the
     same file, keep the newest commit as the SAME_FILE candidate. Read each snippet from
     `commit:orig_path` lines `orig_line…`.
  3. Run `line_history` for the range and emit `history_ready (entries)` (the Log perspective).
  4. Pick the most distinctive line: the longest line with the most non-common tokens, ignoring
     lines shorter than 8 characters. Run `pickaxe -S` with `max_count 200` on the current
     branch's history, or on all refs when "Follow Renames" is on. For each (commit, file) other
     than the investigated file, read the blob at `commit` (for an addition) or `commit^` (for a
     removal), find the best window, score it, and emit the candidate.
  5. Stop at 50 candidates, with "Showing top 50" in the status.
- **Running:** each source is a `JobKind.READ` job on the session, so they run in parallel with
  normal refreshes and are cancelled together. Blobs are read through `CachedGitBackend`.
- **`InvestigateViewModel`:**
  - Properties: `perspective`, `breadcrumb` (ListStore), `blame_lines`, `selection`,
    `candidates` (ListStore, kept sorted on insert), `selected_candidate`, `diff_text` (unified
    diff between the selection and the selected candidate's snippet, from `PatchBuilder` text
    diff), `history` (ListStore), `summary_text`, `status_text`, `searching`.
  - Commands: `investigate (range)`, `go_deeper ()`, `back ()`, `cancel ()`,
    `open_candidate_in_blame ()`, `copy_candidate_id ()`.
  - The toggles `follow_renames` and `ignore_whitespace` rerun the search and are saved to
    settings.
- **Perf test:** a generated 20 000-line file whose 50-line block was moved from another file 30
  commits earlier, plus 500 unrelated commits. Blame perspective < 500 ms; candidates complete
  < 3 s; Cancel ends all jobs within 100 ms.

### 5.3 Investigate window (8.3)

- **Bind `tool_investigate.ui`:**
  - Window and header titles: "Investigate — <file> (<perspective>)".
  - Navigation canvas from the breadcrumb (reuse `draw_commit_graph` with one lane and file
    labels).
  - Blame view: the existing `populate_blame_code_view` fed by view-model rows, with the selected
    block highlighted and the "Selected block: lines 11–15" label.
  - Candidates list: the mockup's row layout, with score pill, short ID, path, date, then author ·
    lines · subject.
  - Diff pane: the unified diff view, with the "a → b · 94 % similarity" header.
  - Status bar.
- **Perspective layouts** (pane visibility only, no new widgets):
  - Blame: blame only.
  - Blame+Origins: everything.
  - Origins: candidates and diff.
  - Diff: diff full height.
  - Log: the candidates list area shows the line history (commit, path at the time, subject), and
    the diff shows the selected history entry's hunk.
- **Selection:** dragging in the blame view selects lines; "Investigate Selection" (Ctrl+I)
  reruns. When the window is opened from another window, the `FileTarget` carries the range
  (`FileTarget.line_range`, new and optional).
- **Entry points:** `repo.investigate` in the Blame window (current selection), and in Log /
  Working Tree / Standard file context menus (whole file, which opens the Blame perspective until
  a selection is made). `investigate_open_btn` opens a file picker restricted to the repository.

### 5.4 Reflog and recyclable commits (8.4)

- **`BranchesPanelViewModel`** gets `reflog_rows` (from `ReflogListViewModel`, moved into the
  panel) and `recyclable_rows`.
- **Tips:** run `recyclable_commits` and load parents for those oids with one
  `log --no-walk=unsorted --format=%H %P --stdin`. A tip is a commit no other recyclable commit
  names as a parent. `below` is the size of its recyclable ancestry. The work is off-thread and
  reloads on refs or HEAD changes, debounced as the graph is.
- **View:** the groups are collapsed by default and show counts ("Recyclable Commits (2)"). Row
  text: subject, short ID, relative date, "+3 below".
- **Context menu:** the restore actions from §2. "Restore as Branch…" reuses the Add Branch
  dialog with the start point fixed. "Cherry-Pick" uses `HistoryCommands.plan_cherry_pick`.
  "Show Changes" selects the commit in the graph, so the existing details, files and changes
  panels show it. A commit-vs-commit Compare isn't needed for this and isn't added.
- **`scoped_git_log` reflog scope:** a new optional `FileTarget.reflog_ref`. `ScopedLogView`
  passes it to `GraphPanelViewModel` as a reflog scope, which builds a `LogQuery` with the new
  `walk_reflogs` flag. `CliBackend.log` adds `-g` and the `%gd`/`%gs` fields, and `LogParser`
  reads them into two new optional `Commit` fields (`reflog_selector`, `reflog_subject`). Rows are
  flat (no lanes) and show the selector and message, with the same restore context menu. The title
  is "Reflog — main".
- **Show all:** opens the same window for `HEAD`. It streams like the normal graph, so there's no
  50-row cap.
- The Standard History window's existing reflog list stays, bound to the same view model.

### 5.5 Agent runtime (8.5)

- **Interface:**
  ```vala
  public interface AgentProvider : Object {
      public abstract string id { get; }            // "claude", "codex", "fake"
      public abstract string display_name { get; }
      public abstract async ProviderStatus detect (Cancellable? c);   // installed? version?
      public abstract AgentCapabilities capabilities { get; }        // streaming steer, efforts, sandboxes, models
      public abstract AgentProcess spawn (AgentLaunch launch) throws Error;
      public abstract AgentProcess run_one_shot (OneShotLaunch launch) throws Error;
  }
  ```
- **`AgentLaunch`:** worktree path, prompt, model, effort, sandbox, resume id?, extra
  instructions.
- **`AgentProcess`:** signal `event (AgentEvent)`, signal `exited (int status, string stderr_tail)`;
  methods `send_user_message (string)` (streaming providers only), `stop ()` (escalation as in §2),
  and property `state`.
- **`ClaudeCodeProvider`:**
  - argv as in §2. stdin is kept open for Steer and closed after the `result` event when no Steer
    is pending.
  - Parser: one JSON object per line. `system/init` → SESSION_STARTED (provider session id,
    model). `assistant.message.content[]` → TEXT / TOOL_USE (a `Bash` tool → COMMAND with the
    command text). `user.message.content[].tool_result` → TOOL_RESULT (truncated to 4 KiB for
    display, full in the transcript). `result` → RESULT (is_error, total cost, number of turns).
  - With `--include-partial-messages`, `stream_event` deltas → TEXT_DELTA, coalesced at 30 Hz.
- **`CodexProvider`:** argv as in §2; the parser for `item.*` and `turn.*` events. Steer = stop,
  then `exec resume <id> "<message>"`. Marked experimental.
- **`FakeAgentProvider`:**
  - Plays a scripted JSONL file with delays, from `tests/fixtures/agents/fake-*.jsonl` or the demo
    resources.
  - Can make a real commit in the worktree when the script says `{"fake":"commit", …}`, so the
    E2E merge-back path is real.
  - Answers Steer by appending the scripted reply.
- **Tests:**
  - Parser tests on the recorded Claude fixture (recorded in the manual checklist; until then a
    hand-written fixture following the documented schema, marked as such), on a Codex fixture,
    and on garbage lines (→ RAW).
  - A stop-escalation test with a child that ignores SIGINT.
  - Environment-scrubbing test: the child prints its environment.
  - A 1 000 events/s stall test using a fake child process.

### 5.6 Agent service (8.6)

- **`AgentService`** (one per `AppServices`): `sessions_for (repo_key) → ListStore`,
  `start (session, AgentStartRequest) → AgentSession`, `steer`, `stop`, `resume`, `delete`,
  `open_worktree`, `compare_branches (session) → (base, agent branch)`.
- **Start:**
  1. Consent check (exit criterion 3).
  2. Choose the ID and branch, then run `worktree_add` as a write job on the repository's session.
  3. Write `session.json`, spawn the provider, and append raw lines to `events.jsonl`.
  4. Status changes are mirrored into `session.json`.
- **Worktree session:** NoGit does not open a full `RepositorySession` for the worktree. It runs
  a light `status` on the worktree only to show "3 changed files" in the session header, refreshed
  on `RESULT` events and on demand.
- **Delete:**
  1. Stop the session if it's running.
  2. Run `status` in the worktree, and `log base..agent-branch` to find unmerged commits.
  3. Confirm: "Delete session 'X'? The worktree has 2 uncommitted files; branch agent/claude-k3x9q2
     has 3 commits not in main." Options: "Delete Session, Keep Branch" (the default),
     "Delete Everything…" (asks a second time and names the commits), Cancel.
  4. Then `worktree_remove` (force only on the second confirmation), `delete_branch` (`-d`, or `-D`
     after the second confirmation), and remove the session folder.
- **Recovery:** on startup, list the session folders for the opened repository. If a session's
  worktree is missing from `worktrees ()`, it becomes "Worktree missing" with Delete only.
  Running sessions become "Stopped (NoGit closed)".
- **Quit prompt:** `Application.window-removed` → if the last window closes and
  `AgentService.running_count > 0`, ask before quitting (§2).

### 5.7 Agent UI (8.7)

- **`AgentWindowViewModel`:** repo tabs (open sessions, plus "Open repository tab"), the selected
  session, and counts for the status bar ("2 active sessions · 1 draft").
- **`AgentSessionViewModel`:**
  - `rows` (ListStore of `AgentRow`: launch parameters, message, tool-use group, bash group, file
    change, result, raw, error), `status`, `title` (the first prompt line, editable).
  - Composer state: `model`, `effort`, `sandbox`, `draft_prompt`. Drafts are kept in
    `session.json` before start.
  - Consecutive tool uses and bash commands fold into one group row, with counts ("Bash 4",
    "Tool Uses 6") as in the mockup.
  - Markdown text is rendered with the existing `Widgets` label helpers: paragraphs, bullets and
    code spans only; anything else is shown as plain text.
- **View:**
  - Bind `tool_agent_window.ui`: the sessions list with status pills (Running / Unread / Draft /
    Stopped / Failed), the log box (rows appended, scrolled to the bottom unless the user scrolled
    up), and the composer.
  - "New Claude Conversation" and "New Codex Conversation" are disabled with a tooltip when the
    provider is off or not installed.
  - The Mic button is hidden.
- **Standard window Agents mode:** the same view models in `std_agents_panel_sessions`,
  `std_agents_panel_conversation` and `std_agents_panel_composer`, replacing the sample data.
  `standard_history_agents_list` shows the sessions of the current repository.
- **Session actions:** Open Worktree (`Gtk.FileLauncher`), Compare with base (opens the Log
  window and selects the agent branch tip; the graph's existing hidden-branches filter, via
  `set_hidden_branches`, hides every local branch except the base and `agent/x`), Merge back (MRC dialog in Merge mode, target
  `agent/x` into base, run from the main repository, so the Stage 7 banner and solver apply),
  Rename, Delete.

### 5.8 Prompt presets (8.8)

- **`PromptPresets`** (view-model layer) builds each preset's input. It runs `diff --cached` or
  the selected diff through the existing diff calls; caps it (§2); one-shot runs use
  `--permission-mode plan` with no tools for Claude, and `--sandbox read-only` for Codex.
- **Commit dialog:** a "Generate Message" button next to the message field, shown only when a
  provider is on. While it runs it becomes Cancel. The result replaces the message only if the
  user hasn't typed since starting; otherwise it's offered in a popover ("Use generated
  message").
- **Errors** (provider failure, empty reply, timeout after 120 s) show inline in the dialog and
  never block committing.

### 5.9 Preferences (8.9)

- **`PrefsViewModel`:** `categories` (only the implemented ones), `search` (filters categories by
  page labels), `draft` (one property per setting), `apply ()` and `discard ()`.
- **Pages:**
  - **User Interface:** theme, main window style, show welcome, double-click action, file-name
    matching, date and time formats with live example, "Restore all confirmation dialogs" (clears
    `suppressed-confirmations`).
  - **Built-In Text Editors:** tab width, word wrap, diff context lines, whitespace mode, max diff
    size.
  - **Commands:** pull strategy, auto-fetch minutes (0 = off), confirm destructive operations, log
    order, untracked files mode.
  - **Git Executable:** path (blank = `PATH`), detected version, "requires 2.38 or later" check,
    Browse….
  - **Git Config (global):** `user.name`, `user.email`, `init.defaultBranch`, `pull.rebase`,
    `core.autocrlf`, `http.proxy`. Each shows the file it lives in, from
    `config --global --show-origin`.
  - **Authentication:** saved credentials (host, user, "Remove"). `CredentialService` has
    `store`, `lookup` and `erase` but can't list yet, so it gets `list_saved ()`
    (`Secret.password_search` on its schema with `SearchFlags.ALL`). The page also shows the SSH
    agent status (`SSH_AUTH_SOCK` set and reachable).
  - **AI Integration:** a per-provider enable switch with detected version, binary path, default
    model, effort and sandbox, the worktree root, and a "What is sent" explanation.
  - **Privacy:** auto-fetch on or off, "Forget confirmed AI presets", and "Clear agent
    transcripts" (deletes the `events.jsonl` files after confirmation).
  - **Low-level Properties:** a read-only table of every GSettings key and value, with "Reset to
    default" per row.
- **Global git config writes** are collected in the draft and run as one global write job on OK,
  in order. A failure keeps the window open and names the key.
- `app.preferences` opens the window, or focuses it if it's already open.

### 5.10 Welcome wizard and Repository Settings (8.10)

- **Wizard step 1, Git:** detected path and version. Below 2.38 or missing: an error with
  "Choose…". Next is disabled until git works.
- **Wizard step 2:** unchanged.
- **Wizard step 3, Identity:** shown only when global `user.name` or `user.email` is empty. Name
  and email entries, the checkbox "Save to global git config (~/.gitconfig)" (unchecked by
  default), and "Skip". Finish with the box checked shows "Run git config --global user.name 'Ada'
  and user.email 'ada@example.com'?" and writes only on yes.
- **Credential Helper tab:** per-repository `credential.helper` choice: Inherit (unset), NoGit
  (the Stage 6 helper, written by the existing `CredentialService.configure_local_credential_helper`),
  Store disabled (empty value, which clears the helper list for this
  repository). It shows the effective helper chain from `config --show-origin --get-all
  credential.helper`.
- **Tag-Grouping tab:** enable, release pattern, milestone pattern, fallback group name, stored
  as `nogit.tagGroup.enabled`, `.release`, `.milestone` and `.fallback` in local config. The
  branches panel groups tags by these globs (`GLib.PatternSpec`), with a live preview count.
- **Git LFS tab:** read-only. It shows whether `git lfs` is available (`git lfs version`), the
  tracked patterns from `.gitattributes` (`filter=lfs`), and "Managing LFS arrives in a later
  release".

### 5.11 End-to-end, performance, baselines, docs, CI, manual checklist (8.11)

- **New suite `advanced_workflow`** (`tests/test_advanced_workflow.vala`): every workflow in exit
  criterion 1, with the Log and Standard windows open together, so session changes and reflog
  updates appear in both.
- **Perf:** the Investigate, agent-stream and reflog targets from exit criterion 5, run under
  `PerfMonitor`.
- **Privacy test:** with providers off, a `PATH` shim that records any call to `claude` or
  `codex` stays unused through the whole suite.
- **Baselines:** `investigate`, `agent_window`, `standard_agents`, `prefs_window` (each page),
  `welcome_wizard` steps 1 and 3, and `repo_settings` (new tabs). Demo data comes from
  `FakeAgentProvider` and fake worktrees.
- **Docs:** update `git-backend.md` Stage 8 and the README (agents, privacy, where data lives),
  then §8 here.

## 6. Risks

| Risk | Mitigation |
|---|---|
| Provider CLIs change their JSON output | Adapters map known events and keep unknown ones as raw rows (§2). The provider version is logged with each session. Fixtures recorded from real runs are re-recorded when the version changes. |
| An agent damages the user's main working tree | Every session runs in its own worktree on its own branch. Its working directory is the worktree. NoGit never runs provider sessions in the main working tree. Full access needs a separate confirmation each time. |
| Orphaned worktrees or branches after a crash | Session folders record everything needed. Startup recovery marks missing worktrees, and pruning is limited to NoGit's own worktree root after a dry run. |
| Investigate is slow on large histories | Pickaxe is capped and cancellable, and blame is shown first. Blobs are read through the cache. Perf test with a hard target. |
| Pickaxe finds too many unrelated commits for common lines | Only the most distinctive line is used. Lines shorter than 8 characters are ignored. The score filters out results under 30 %. |
| Global git config writes surprise the user | They are never written without showing the key and value, as part of OK or an explicit wizard confirmation. They run in order as one job; failures name the key. |
| Sending code to a provider without consent | Providers are off by default. A one-time confirmation shows the command and what's sent. The privacy test (5.11). |
| Codex adapter untested against the real CLI | Marked experimental; the manual checklist covers it once Codex is installed. Steer is labelled as a restart. |
| Large transcripts | `events.jsonl` is capped at 50 MiB. The UI keeps at most 5 000 rows per session and loads older ones on scroll-up from the file. |
| Agent commits trigger refresh storms in open windows | Worktree commits touch the shared refs. The watcher already debounces. Agent sessions add no extra refresh calls. |

## 7. Manual checklist (run once, record in §8)

1. **Claude Code:**
   - Turn it on in Preferences.
   - Start a session on this repository with "list the files you can see, then create HELLO.md
     and commit it".
   - Watch the tool uses and the bash group. Steer with "also add a line to it". Stop mid-turn,
     then Resume.
   - Merge back and delete the session.
   - Record the session's `events.jsonl` as the parser fixture.
2. **Codex** (when installed): the same as 1 with Workspace write. Note whether Steer-as-restart
   works with `exec resume`.
3. **Full-access sandbox:** confirm the extra confirmation appears every time it's chosen.
4. **Quit with a running session:** the prompt appears; Stop all stops the process, and after
   restart the session shows "Stopped (NoGit closed)" and resumes.
5. **Delete safety:** delete a session whose worktree has uncommitted changes and whose branch is
   unmerged. Confirm both are named, and "Delete Session, Keep Branch" keeps them.
6. **Investigate on a real repository:** pick a block in this project known to have moved
   between files, and check the top candidate and Go deeper.
7. **Recovery:** after `git reset --hard HEAD~3` in a terminal, the three commits appear under
   Recyclable Commits; "Restore as Branch…" brings them back.
8. **Preferences:** change the global `user.email` and check `git config --global --show-origin
   user.email` in a terminal. Cancel a second change and check nothing changed.
9. **Welcome wizard on a fresh profile** (`XDG_CONFIG_HOME` and `HOME` pointed at an empty
   folder): steps 1 to 3, with and without saving the identity.

## 8. Progress

| Step | Status | Notes |
|---|---|---|
| 8.1 Foundations | done | Core models (`WorktreeInfo`, `InvestigateHit`, `RecyclableTip`, `Agent*`), `Similarity`, 17 GSettings keys, `GitBackend`/`GitOperations` APIs, `WorktreeParser`, `LogParser`, `CliBackend`/`CliOperations`, `FakeGitBackend`, `AppServices.set_global_config` (`"__global__"`). |
| 8.2 Investigate service and view model | done | `InvestigateService` (cancellable blame, `log -L`, pickaxe `-S`, similarity scoring) + `InvestigateViewModel` (breadcrumbs, 5 perspectives, `<500 ms` 20k blame). |
| 8.3 Investigate window | done | `InvestigateView` + `ui/tool_investigate.ui` + `ToolActions` `"investigate"` (`<Control>i`) wired from `BlameView` & `ScopedLogView`. |
| 8.4 Reflog and recyclable commits | done | Arbitrary-ref reflog mode in `GraphPanelViewModel`, `ReflogListViewModel` (`recyclable_tips`, `<300 ms` on 5k entries), safe `AddBranchViewModel` "Restore as Branch…". |
| 8.5 Agent runtime | done | `AgentProcess` (`setpgid`, env scrub, >64 KiB parse, stderr ring, `SIGINT→SIGTERM→SIGKILL`), `ClaudeCodeProvider`, `CodexProvider` (experimental, fixture parsed), `FakeAgentProvider`, `tests/test_services_agents.vala`. |
| 8.6 Agent service | done | Worktree add/remove/prune, 50 MiB transcript persistence, crash recovery, strict off-by-default gating, dirty/unmerged delete guard, `stop_all_async`. |
| 8.7 Agent UI | done | `AgentWindowView`, Standard Agents mode (`AgentPaneBinder`), collapsing tool/Bash groups, Pango markdown subset, Compare/Merge Back/Rename/Delete, first-session & Full Access consents, quit confirmation, hidden Mic. |
| 8.8 Prompt presets | done | `PromptPresets` (200 KiB cap, binary filename-only), one-time consent, Commit Dialog **Generate…** (`CommitDialogViewModel`/`CommitDialogView`). |
| 8.9 Preferences | done | `PrefsViewModel`/`PrefsView`: draft buffer, 9 categories, search, Git + Agent binary probes, ordered global `git config` apply, keyring list + SSH status, Privacy + Low-level reset. |
| 8.10 Welcome wizard and Repository Settings | done | Welcome Wizard Steps 1 & 3 (git >= 2.38 check & opt-in confirmed global identity); `RepoSettingsView` Credential Helper, Tag-Grouping (`nogit.tagGroup.*` + `BranchesPanelViewModel`/`PanelRows`), read-only Git LFS. |
| 8.11 E2E, perf, baselines, docs, CI, manual checklist | done (CI/offline) | `tests/test_advanced_workflow.vala` (privacy PATH-shim, full E2E w/ Log + Standard open, perf targets green), updated & visually inspected baselines (`investigate`, `agent_window`, `standard_agents`, `prefs_window`), docs updated, `./ci.sh --headless` green. §7 real Claude/Codex manual checklist pending interactive user verification against external provider CLIs. |
