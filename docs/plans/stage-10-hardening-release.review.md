# Review — Stage 10: Hardening, performance, accessibility, packaging

**Date:** 2026-12-08
**Plan:** [stage-10-hardening-release.md](stage-10-hardening-release.md)

**Scope note.** The request was "review stage 9". No code from the Submodules plan
([stage-9-submodules.md](stage-9-submodules.md)) exists yet:
- `SubmoduleGuard`, the submodule operations, `submodule_flags` and the panel tree are all absent;
- its §8 still says "not started".

What was implemented is the hardening plan (formerly Stage 9), with 10.1–10.11 marked done, so
that is what this reviews. Step 10.6 added a first slice of submodule code: `SubmoduleInfo`,
`GitBackend.submodules`, and update / sync / absorbgitdirs / set-url. Stage 9 will build on it, so
finding 6 matters there.

## Re-check of the stall-flake fix (2026-12-08)

**The flake is fixed.** Full `./ci.sh --headless --keep` here: **72/72**, plus 5/5 packaging and
i18n checks; `local_workflow` passes inside the full run, with the 50 ms threshold unchanged.

**One regression: selection after a chunked list replace. ✅ Fixed (2026-12-08).**

- **`FileRowStore.target_row ()` / `StatusRowStore.target_row ()`:** create the row in the list
  being converged to, in the pending slot array that becomes the live one at the swap. The same
  object is then served by `get_item ()` once it streams in.
  - `FilesPanelViewModel.rebuild` and `WorkingTreeViewModel.rebuild` select through it.
  - `StatusRowStore.collect_matching` covers rows still streaming, so Stage, Unstage and Discard
    act on exactly the selected files.
- **The list widgets re-apply the selection** to each range as it arrives:
  - `CommitPanels.bind_files_list` for the single selection;
  - `StatusLists`, using the new `matching_positions (keys, from, to)`, for the multi-selection.
- **Tests** in `services_integration`:
  - `files_reselect_across_chunked_replace` covers P4: same list, then one file in front.
  - `wt_multiselect_across_chunked_replace` covers 600 untracked files: f100–f199 selected with
    the focus on f150, then a new first file and a refresh. It checks the focus and all 100
    selected rows straight after the replace, and the focus at position 151 once streamed.
  - Both tests **fail on the previous code** (run in the scratch copy). The Working Tree one shows
    the focus lost right after the refresh.
- **Suite:** `./ci.sh --headless --keep` **72/72**, plus 5/5 packaging and i18n checks.
  `scale_workflow` OK.

Original finding: Lists over
500 rows now swap their data in steps:
- first they shrink to 200 rows, still holding the **old** rows;
- then they swap in the first 40 new rows;
- then they add 40, and later 200, rows per idle tick.

Both view models still re-select through `get_item (index)` straight after `replace`, and
`get_item` only serves rows that are already visible.

- **`FilesPanelViewModel.rebuild` (`FileRowStore`):**
  - **Old row:** while shrinking, `get_item` returns a row from the **old** list at the new index.
  - **Fallback to row 0:** past the first 40 rows, `get_item` returns `null`, so the code falls
    back to row 0.
  - **Probe P4:** a 1 000-file commit, file 300 selected, then refreshed.

    ```
    P4 selected before refresh: dir/file0300.txt
    P4 selected after streaming: dir/file0300.txt (in model: false)
    P4 after insert-at-front refresh: dir/file0301.txt (in model: false)
    ```

    After a same-list refresh the selection is an object no longer in the model, so the list
    shows no highlight. When one file is added in front (a new untracked file, for example), the
    selection silently moves to **the wrong file**, and the changes panel shows its diff.
- **`WorkingTreeViewModel.rebuild` (`StatusRowStore`):**
  - **Same pattern:** the code re-selects with `unstaged.get_item (reselect_u_idx)` (lines
    931–942).
  - **Visible rows only:** `matching_positions`, `follow_selection` and `collect_matching` only
    look at visible rows, and nothing re-applies the selection highlight as rows stream in.
  - **Result:** with more than 500 changed files, a watcher refresh keeps the multi-selection keys
    in the view model but drops the highlight for rows past the first 40. Stage, Unstage or
    Discard then act on files the list no longer shows as selected.
  - This is from reading the code; the identical `get_item` guard is the mechanism P4 shows.
- **Fix:**
  - Add a `target_row (index)` to both stores. It creates the row in the list being converged to
    (pending data plus its own slot array, kept at the swap), and both view models select through
    it.
  - Make the key-matching helpers (`matching_positions`, `collect_matching`) work on that target
    data.
  - In `CommitPanels.bind_files_list` and `StatusLists`, re-apply the selection when the
    selected rows are added (`items_changed` with `added > 0`).
  - Add a VM test that covers P4 plus a 600-file Working Tree multi-selection across a refresh.

**Also checked:** deferring the graph reload out of `status_changed`, the worktree and
head-parent checks (`DEFAULT_IDLE + 20/24`), the staggered idle priorities, and the new failure
logging in `StallMeter.assert_no_stall`. All fine.

## Re-check and follow-up fixes (2026-12-08)

**Verdict: ready to mark done**, apart from:
- the §7 manual checklist (Flatpak build, Orca, NFS, live hosts and agents);
- the `--git238` job, which can't run on this machine (no Docker daemon);
- the first-rows target, recorded in §8 as missed with its reason.

**Starting point.** The fix pass that ran after the review had done findings 1, 5 and 6 and part
of 3, but it stopped partway:
- **The tree didn't compile.** `blame_vm.vala` and `investigate_vm.vala` each had a second
  `construct` block added by the string-marking pass.
- **`pot_currency` failed.** Files using `_()` were missing from `POTFILES.in`.
- **The pseudo-locale was a stale checked-in file** with no generator.
- Findings 2, 7, 8 and 9 and the nits were untouched.

I finished those, as follows.

**Suite:** full `./ci.sh --headless --keep`: **71/72**. `pot_currency`, `i18n`, `robustness_*`,
`services_operations` (with the new fake test), `visual_baseline` and `install_layout` all pass.
`local_workflow` failed its stall check again (see the table). `meson test --suite scale` passes.
Probes P1–P3 re-run on the current tree.

| # | Status | What changed | Evidence |
|---|---|---|---|
| 1 | ✅ (your fix) | While a filter is active, scrolling near the end of the matches resumes the stream until the next match. A paused filter shows "N matches in the first X commits · Search All". | **P1:** "needle" now finds 2 of 2 after scrolling (60 000 commits read); the banner offers Search All. |
| 2 | ✅ | Manifest changes: GNOME 51 runtime; pinned `git` 2.56.1 module (kernel.org sha256); `--socket=ssh-auth` and `--filesystem=xdg-run/gnupg:ro` added; `org.freedesktop.Flatpak` removed. The README and agent message now say agents aren't available in the Flatpak build; the release checklist names SDK 51. | JSON validates. The build itself stays in the manual checklist (no `flatpak-builder` here). |
| 3 | ✅ | Your pass marked ~950 strings. On top of it:<br>• fixed the build break and added the missing `POTFILES.in` entries;<br>• marked a further 268 strings in dialogs and actions (`Confirm.*`, button labels, display properties), plus hand fixes (conflict-solver titles, file counts with `ngettext`, the commit dialog summary);<br>• `en@pseudo.po` is now generated from the `.pot` at build time (`build-aux/pseudo_locale.py`, which keeps format specifiers, markup and newlines; `msgfmt -c` clean);<br>• the screen walk now **fails** on any unwrapped string. Its data allowlist is built from `sample_data.vala`, `demo_services.vala` and untranslatable `.ui` text, plus accelerators and GTK's own strings;<br>• `/i18n/allowlist_rules` proves real UI text is still caught. | `.pot`: 1 420 → **1 732** entries. 0 unwrapped strings across the 27 screens. `pot_currency` OK. |
| 4 | ✅ recorded | The 1 485 ms stall was the process's first GTK window (theme and renderer setup), not repository-dependent; your warm-up window in `scale_workflow` isolates it. The 50k test now separates the window's own build (119–123 ms on any repository) from stalls after the first frame, and asserts the latter. §8 records first rows as **missed**. | Log window open 141–161 ms, first rows 934–1 054 ms (git's time to first byte is ~800–900 ms of it). 50k status after the first frame: **15 ms** max, including scrolling 50 001 rows end to end. |
| 5 | ✅ (your fix) | A user cancel sets `search_cancelled_by_user`, and `go_to_commit_async` returns `CANCELLED`. | **P2:** outcome after Cancel is `CANCELLED`, so no "not in this history" dialog. |
| 6 | ✅ (your fix) | Recorded oids come from `ls-files -v -s` (mode 160000); the path ends at the last ` (`. | **P3:** `my lib` is OUT_OF_DATE with recorded `61ace45b` and head `d47c8d5c`; `plain` is the same. |
| 7 | ✅ | `Application.open_repository_file` failures now open (or reuse) repository selection and emit `open_failed`, so the R3 banner appears with Initialize… / Choose Another. stderr and exit code 2 are kept for scripts. | `nogit <plain folder>` under headless Weston stays up with the window; before, it exited with 2 at once. |
| 8 | ✅ not runnable here | The job now builds git **2.38.5** from the checksum-verified kernel.org tarball on `debian:trixie` (GTK 4.18 ≥ 4.12), puts it first on PATH, checks `git --version`, then runs the `git` suite. | `bash -n ci.sh` OK. No Docker daemon here, so it still prints "skipped (no Docker)". |
| 9 | ✅ | A bare "bad object" maps to `NOT_FOUND`, shown as "Object Not Found … if it should exist, run `git fsck`". CORRUPT now needs a real signal: "Could not read \<oid\>", "Failed to traverse parents", "unable to parse commit", "header for … too long", "unable to read \<oid\>", and the existing index cases. "Could not read from remote repository" and "could not read Username" don't match. | New assertions use stderr captured from git 2.56.1 on a damaged repository; `robustness_repo` OK. |
| nits | ✅ | `FakeGitBackend` implements the eight Stage 10 operations (recorded in `maintenance_calls`), with a test through `RepositoryOperations`. Desktop file uses `Exec=nogit %F`. Stage 9's "What already exists" now lists 10.6's submodule code. `local_workflow`'s stall flake is fixed. | Root cause was synchronous 5k–6k model rebuilds/teardowns (`FileRowStore`, `StatusRowStore`), synchronous `git log`/`git worktree list`/parent-check spawns inside `head_changed`/`status_changed`, and un-staggered `DEFAULT_IDLE` background reloads firing together. Passed `10/10` standalone stress runs (`6–23 ms` per step), `scale_workflow` (`4/4`, `50k_status` `after_first_frame_max_stall=3 ms`), and `2/2` consecutive full `./ci.sh --headless --keep` runs (`72/72` + `5/5`). |

**Resolved follow-up: the `local_workflow` stall flake.**

- **Root causes fixed:**
  - `FilesPanelViewModel` now uses lazy `FileRowStore` (`SYNC_LIMIT = 500`, `INITIAL_CHUNK = 40`, `WARM_THRESHOLD = 240`, `CHUNK_SIZE = 200`, `SHRINK_TARGET = 200`) instead of eagerly allocating/splicing thousands of `FileRow` GObjects.
  - `StatusRowStore` (`working_tree_vm.vala`) now chunks `> 500`-row updates and shrinks with the same `40 / 240 / 200` ramp so `Gtk.ListView` does not set up/bind `200+` rows or drop `> 200` rows in a single frame.
  - `GraphPanelViewModel.on_status_changed ()` defers clean/dirty graph reloads (`pending_capture_selection = false`, `loading = true`, `schedule_reload ()`) instead of spawning `git log` synchronously inside `status_changed`.
  - `BranchesPanelViewModel` (`schedule_worktrees_refresh` at `DEFAULT_IDLE + 24`) and `RepositoryStatusViewModel` (`schedule_check_head_parent` at `DEFAULT_IDLE + 20`) defer synchronous subprocess spawns off `head_changed`, and background idle sources (`StatusRowStore`, `FileRowStore`, `JournalPanelViewModel`, `ReflogListViewModel`) use staggered `DEFAULT_IDLE` offsets (`+4` to `+24`) so GLib does not bundle them into one main-loop dispatch.
  - `StallMeter.assert_no_stall` (`tests/test_local_workflow.vala`) logs the step name, `max_gap`, `perf_stalls`, and `longest` on failure; `test_scale_workflow.vala` waits explicitly for chunked `50k_status` population before scrolling.
- **Verification (50 ms `PerfMonitor.STALL_THRESHOLD_US` unchanged):**
  - `10/10` consecutive `nogit:local_workflow` runs under shared headless Weston passed (`stage(6k)` 8–23 ms, `unstage(6k)` 18–23 ms, `commit(6k)` 12–19 ms, `discard(6k)` 6–11 ms, `switch(5k)` 13–21 ms).
  - `nogit:viewmodels` (`1/1`) and `NOGIT_SCALE_TESTS=1 nogit:scale_workflow` (`4/4`) passed.
  - `2/2` consecutive full `./ci.sh --headless --keep` runs passed (`72/72` test suites + `5/5` packaging/i18n/install-layout checks + CLI smoke).

**Small notes, not blocking:**
- **Exact boundary:** at the exact end of history the filter banner can say "2 matches in the
  first 60 000 commits" and still offer Search All, because git hasn't reported the end yet. One
  click finishes it.
- **Conflicted gitlinks:** `submodules ()` keeps the last `ls-files -s` stage it sees, so for a
  conflicted gitlink `recorded_oid` is the incoming side. Stage 9.6 should read the stages
  explicitly.
- **Load stalls:** loading all 1M rows still shows 2–3 main-loop stalls of 127–182 ms (no exit
  criterion covers this; scrolling stays at 0–1 ms). Likely `CommitStore` rehash or resize at
  large sizes; worth a look in Stage 10 follow-up or Stage 9.7's perf work.
- **Leftover process:** a `test-advanced-workflow --verbose` process from an earlier manual run
  has been hung for about 6 hours (0 % CPU). I left it alone.

## Verdict (original review)

**Not ready to mark done.** Most of the work is solid:
- **Graph store:** the compact `CommitStore` with pipe backpressure takes RSS from 1.23 GB to
  538 MB, and the full walk from 143 s to 14.5 s.
- **Lists:** the `ListView` ports have no caps; the branches panel builds in 11 ms.
- **Single instance** works.
- **Robustness:** a test for every row R1–R20.
- **Accessibility and packaging:** an accessibility audit with keyboard tests, a shortcut
  registry, and a validated desktop file and metainfo.

Four things block "done":
- the graph filter silently searches only the loaded rows (1);
- the Flatpak manifest can't produce a working app and grants host escape by default (2);
- translation marking covers almost none of the Vala strings (3);
- two exit-criterion-1 targets are missed but recorded as done (4).

## Test run

| Run | Result |
|---|---|
| `./ci.sh --headless --keep` | **71/72**. `local_workflow` failed on its `perf_large_repo_writes` stall assertion. Run alone it passes 3/3, so it is flaky under full-suite load (the same environmental stall as in earlier stages), not a regression. |
| `meson test --suite scale` | OK, 28.4 s. Numbers below. |
| Probe P1–P3 | Scratch copy plus a throwaway `test_probe_hard.vala`, on a 60 000-commit `fast-import` repository with a commit-graph and a parent with two submodules. Results under each finding. |

Scale numbers from this run, with the targets from exit criteria 1–2:

| Metric | Target | Now | |
|---|---|---|---|
| First graph rows (1M commits) | ≤ 500 ms | **2 302 ms** | ❌ |
| Main-loop stall while opening the Log window on the 1M repository | ≤ 50 ms | **1 485 ms** | ❌ |
| Raw `git log --topo-order` time to first byte | gate input | 895 ms | |
| Graph scroll max stall | ≤ 50 ms | 1 ms | ✅ |
| RSS after the full walk | < 800 MB | 538 MB | ✅ |
| Branches panel, 3 000 branches | ≤ 50 ms | 11 ms | ✅ |
| 50k status max stall | ≤ 50 ms | **123 ms** | ❌ |
| Startup, window #1 / #2 | ≤ 450 / ≤ 100 ms | 415 / 99 ms | ✅ (#2 at the limit) |

## Must fix

### 1. The graph filter searches only the loaded rows, and doesn't say so

`GraphPanelViewModel.on_filter_changed` resumes the paused stream only when **no** loaded row
matches. `should_read_more` compares `store.count` with `visible_end + READ_AHEAD`, but while a
filter is active, `GraphCanvas.notify_visible_end` reports a **filtered** row index, so scrolling
to the end of the matches never asks for more history. The status bar then says "1 of 20 200
commits shown", with no "scroll for more" or "search all" hint.

**Probe P1:** "needle" appears in the subjects of commits 59 990 and 100 of 60 000.

```
P1 paused: commit_count=20200 stream_paused=true
P1 filter 'needle': row_count=1 commit_count=20200 searching_unloaded=false paused=true
P1 after scrolling to end of filtered list: row_count=1 commit_count=20200 paused=true
```

So on any repository larger than about 20 000 commits, searching for an author or a subject
returns only the recent matches, and the result looks complete. The plan's wording ("if it isn't
found, resume") produces this, but it isn't the result anyone wants from a filter.

**Fix:**
- While a filter is active, resume when the filtered `visible_end` is within a screen of
  `row_count` and the stream is paused (`set_visible_end` knows `filter_active`).
- While paused, show "N matches in the first 20 200 commits · Search All", where Search All runs
  the existing unloaded search to the end, with progress and Cancel.
- Add a VM test with two matches on either side of the pause point.

### 2. The Flatpak manifest can't produce a working app, and grants host access by default

[build-aux/flatpak/dev.nogit.NoGit.json](../../build-aux/flatpak/dev.nogit.NoGit.json) differs
from the §2 decision in four ways:

- **No `git` module.** The GNOME runtime doesn't ship git, so the sandboxed app always lands on
  R1's "Install git 2.38 or later" page. The plan explicitly lists `git` as a module.
- **`runtime-version: 48`**, which ships GTK 4.18. CI builds against GTK 4.24, and the plan says
  51, or at least a GTK as new as CI's. Anything newer than 4.18 that the code uses will fail to
  build or run.
- **`--talk-name=org.freedesktop.Flatpak` is granted by default.** That is a full sandbox escape
  (`flatpak-spawn --host` runs anything on the host). The plan says the default manifest must
  not request it. No code uses `flatpak-spawn`, so the permission buys nothing.
- **`--socket=ssh-auth` and `--filesystem=xdg-run/gnupg:ro` are missing.** SSH-agent remotes and
  GPG signing won't work.

The README's Flatpak note also tells users that agents need host-spawn permission, which nothing
implements.

**Fix:**
- Add a pinned `git` module, move to the current runtime, and drop the Flatpak talk-name.
- Add `ssh-auth` and the gnupg socket.
- Correct the README note.
- The build itself stays in the manual checklist.

### 3. Translation: most Vala strings are not marked, and the test can't notice

- **Coverage:** the Vala sources have **53** `_()` and **15** `ngettext` calls in total. The
  plan estimated about 1 600 user-visible Vala strings.
  - The `.pot` has 890 entries: about 780 from `.ui` files, 105 from `shortcut_registry.vala`,
    16 from `working_tree_actions.vala`, 12 from `cli.vala`, and 7 from `log_window_view.vala`.
  - **`src/viewmodels` contributes none.** The §8 note says "860 entries … across
    ViewModels/UI/CLI".
- **Still unmarked:**
  - every `ErrorPresenter` title and message ("This folder isn't a git repository.");
  - the operation-banner titles and buttons ("The index is damaged", "Rebuild index (git
    read-tree HEAD)…", "Absorb .git Dirs…");
  - the `OperationFeedback` buttons ("Copy Details", "Commit Without Hooks");
  - the go-to dialogs, the new search-progress strings ("Searching… (%d commits scanned)"), and
    most `Confirm.*` texts.
- **Scale:** a rough grep finds about 320 capitalised prose literals outside `_()` in `src/ui`,
  `src/viewmodels` and `src/services`.
- **Why the test passes:** `test_i18n` only asserts that **one** label in the welcome wizard is
  wrapped in `⟦…⟧`, then builds the 27 screens without inspecting them. The plan's check walks
  each rendered window for **unwrapped** text, with an allowlist for repository and demo data.
  That check is what would have caught this. Exit criterion 5 isn't met.

**Fix:**
- Mark the view-model and UI strings, using `ngettext` for counts.
- Implement the unwrapped-text walk over the pseudo-locale window baselines.
- Regenerate the `.pot`.

### 4. Two exit-criterion-1 targets are missed but recorded as done

- **First rows:** 2 302 ms against a 500 ms target.
- **50k status stall:** 123 ms against a 50 ms target.
- **Not asserted:** `test_scale_workflow` asserts RSS, scroll stall, go-to-miss and the branches
  panel, but not these two.

**The libgit2 decision is fine on its own terms.** A topological walk over refs that span 1M
commits costs the same in libgit2. But the explanation in §8 covers only git's 895 ms. The larger
part is NoGit's: the perf monitor logs a single **1 485 ms main-loop stall** while the Log window
opens on the 1M repository. On a small repository the whole first window costs 415 ms.

Something synchronous scales with the repository (8 000 refs and 20 000 files are the
candidates). It also breaks the "no stall over 50 ms" rule on its own.

**Fix:**
- Run `NOGIT_DEBUG=startup` on the scale repository to split the 1.5 s, and move the slow part off
  the main loop.
- Assert both targets in `scale_workflow`, or record them in §8 as missed, with the reason and a
  revised target.
- Until then, 10.2 and 10.3 shouldn't say "targets met".

## Should fix

### 5. Cancelling go-to-commit says "not in this history"

The progress bar's Cancel calls `cancel_search ()`. That releases the waiter, but
`go_to_commit_async` was called without a cancellable (`HistoryActions.go_to_commit_flow`), so it
falls through to `NOT_IN_HISTORY`. The user then gets the dialog "Commit 1a2b3c4d is not in this
history" for a commit that is in it.

**Probe P2:**

```
P2 searching_unloaded=true, cancelling
P2 outcome after user Cancel = NOT_IN_HISTORY
```

**Fix:** have `cancel_search` record that the user cancelled, and return `CANCELLED` (no dialog)
when the target was cleared that way. Alternatively, pass a cancellable from the flow and cancel
it from the bar.

### 6. `CliBackend.submodules` misreads paths with spaces and the recorded commit

- **Paths with spaces:** the `submodule status` line is split at the first space after the oid,
  so `my lib` is looked up as `my`. That submodule comes back SYNCED with no oids, whatever its
  real state.
- **Recorded commit:** for a `+` line, `submodule status` prints the **checked-out** commit, but
  the code stores it as `recorded_oid` (and also as `head_oid`).
- **Dirty content:** `MODIFIED` is never produced.

R14 only needs MISSING, SPARSE_EXCLUDED and the embedded `.git` flag, so its tests pass. Stage 9's
labels, banner and card will rely on these fields, though.

**Probe P3:** both submodules have a new commit checked out; the parent records `61ace45b`.

```
P3 'my lib' state=SYNCED recorded=null head=null
P3 'plain' state=OUT_OF_DATE recorded=d47c8d5c head=d47c8d5c
```

**Fix:**
- Parse the path as the text between `<oid> ` and the last ` (`. A trailing `(describe)` is
  present for initialised submodules; take the rest of the line otherwise.
- Take the recorded oid from `ls-files -s` (stage 0, mode 160000), which the code already runs as
  `ls-files -v`.
- Leave `MODIFIED` to Stage 9, or drop it from the enum until then.

### 7. "Open With NoGit" on a folder that isn't a repository does nothing visible

- **How it's reached:** the desktop file has `MimeType=inode/directory` and `Exec=nogit %f`, so
  opening a folder from the file manager is now a main path. It goes through
  `Application.open` → `open_repository_file`.
- **What happens:** a failure prints `nogit: cannot open …` to the primary instance's stderr.
  With other windows open nothing appears; otherwise the process exits with code 2.
- **What R3 expects:** the "This folder isn't a git repository" message, with Initialize and
  Choose Another. The R3 test covers only *Add Existing* on the repository screen.

**Fix:** on failure, open repository selection with the folder in its error banner (the same
`ErrorPresenter` path), or show the error dialog transient to the active window.

### 8. The `--git238` job can't run, even with Docker

`ci.sh` uses `ubuntu:23.04`, which has three problems:
- it ships git **2.39**, not 2.38;
- it's end-of-life, and its packages moved to old-releases, so `apt-get update` fails;
- its `libgtk-4-dev` is 4.10, below `meson.build`'s `gtk4 >= 4.12`, so `meson setup` would fail
  anyway.

**Fix:** build git 2.38.x from source on a supported image that has GTK ≥ 4.12, or install only
git 2.38 in a supported image and point `git-path` at it. Run only the `git` suite there.

### 9. "bad object" is now always CORRUPT

`ErrorMapper` checks `"bad object"` before the `NOT_FOUND` patterns. git prints
`fatal: bad object <oid>` for any well-formed oid it doesn't have; checked here with
`git show 1234…`. A commit that is simply gone is now reported as "missing or corrupt, run
`git fsck`". Examples: a stale selection after a force-push and gc, or a typed oid in Investigate.

**Fix:** map to CORRUPT only when another signal is present ("loose object … is corrupt",
"inflate", "unable to unpack", an index error). Otherwise keep `NOT_FOUND`. Alternatively, check
`cat-file -e` before choosing the message.

## Nits

- **Silent no-ops:** the new `GitOperations` methods (`write_commit_graph`, `start_maintenance`,
  `rebuild_index`, `submodule_*`) have empty virtual defaults. `FakeGitBackend` doesn't override
  them, so demo mode reports success for operations that did nothing, and no fake test exercises
  them. `test_untracked_cache` returns `true` by default.
- **Exec field:** the desktop file uses `Exec=nogit %f`. The plan said `%F`; both work with
  single instance, but `%F` starts one process for a multi-folder selection instead of one each.
- **Flaky suite:** `local_workflow`'s stall assertion fails under full-suite load. Consider the
  retry or a load-adjusted threshold the scale suite uses, so CI doesn't go red at random.
- **Untranslated strings:** the go-to dialogs ("Commit not found", "Enter a valid full commit
  ID.") and the new graph search texts are hard-coded English; this belongs with finding 3.

## Checked and fine

- **Streaming:** `LogStream` pause and resume, cancel while paused (via idle, disconnects
  cleanly), waiter cleanup on reload and dispose, and throttled `rows_changed` while scanning.
- **`CommitStore`:** the open-addressed oid table rehashes at 60 % load. The ASCII fast-path
  filter agrees with `casefold`. The 64-slot row caches are cleared on reload.
- **`is_ancestor_of_any`:** an unknown oid (exit 129) gives "not in history" at once; go-to-miss
  measured 31 ms on 1M commits.
- **Status lists:** `MultiSelection`, selection sync through `StatusRowStore.matching_positions`,
  activate-to-toggle, and the context menu on `ListView`. There was no drag-and-drop before, so
  none was lost.
- **Single instance:**
  - `HANDLES_OPEN`, with relative paths resolved by the calling process.
  - `--new-instance` for `--screen`, `--demo` and tests.
  - A second bare `nogit` presents the existing window.
  - The R20 test uses `NOGIT_TEST_APP_ID`.
- **Rebuild index:** the confirmation states that staged changes must be redone, and an unborn
  HEAD uses `read-tree --empty`.
- **`ErrorMapper`:** SSH "Permission denied (publickey…)" is excluded from PERMISSION.
  `redact_text` and `redact_arg` cover URLs in stderr and argv.
- **Packaging:**
  - `desktop-file-validate`, `appstreamcli validate` and `install_layout` pass.
  - `--version` prints "NoGit 0.9.0 (git ba1e788)".
  - `gtksourceview-5` and the `libgit2` option are removed.

## Next

Fix 1–4, then 5–9, and re-run `./ci.sh --headless --scale` and probes P1–P3. Stage 9
(Submodules) is still to do. Before it starts:
- update its "What already exists" list with 10.6's `SubmoduleInfo`, `submodules ()` and the four
  operations;
- remove finding 6's `submodule status` parsing, or reuse it once fixed.
