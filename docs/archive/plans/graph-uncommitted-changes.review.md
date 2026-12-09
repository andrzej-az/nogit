# Review — Graph uncommitted changes

Reviewed on 2026-12-07 against [graph-uncommitted-changes.md](graph-uncommitted-changes.md):

- Task 0 is committed on its own (`edfd8a6 Fix hunk-shortcut shadowing in StandardWindowView`).
- Tasks 1–4 are **uncommitted**: 20 files, +1091 / −117, on top of `edfd8a6`.

**Suite:** clean scratch build (`CC=gcc`), **61/61 pass**. The plan's Task 4 still expects
"Ok: 59"; that number dates from before Stage 6.

**Verdict:**
- The feature works end to end:
  - the node, the red lane to HEAD, live counts, filter and scope;
  - Details and Files in working-tree mode, live diffs, tool targets, the context menu;
  - `repo.commit` shared across windows, and commit counts that exclude the row.
- Tests exist at the view-model, renderer and window levels.
- **Two bugs**, both confirmed with probe tests in a scratch copy:
  - the selected commit jumps one row when the tree turns clean or dirty (1);
  - in the Scoped Log, the row breaks the graph layout whenever HEAD didn't touch the path (2).
    That's the usual situation when someone opens a Scoped Log on a file they're editing.

---

## Re-check of the fixes (2026-12-07, afternoon)

I re-ran both probes against the fixed tree, rebuilt from scratch and ran the suite: **61/61 pass**.

| # | Status | Notes |
|---|---|---|
| 1 | ✅ | `on_status_changed` captures the selection before `recompute_status_counts ()` and reloads through `reload_internal (false)`. The probe now gets 'Commit 3' → 'Commit 3' both ways, and the regression test in `test_graph_working_tree_node` covers it. |
| 2 | ✅ | Scoped graphs resolve the placeholder's parent in `run_log` before streaming: `log -1 HEAD -- <scope>`, honouring `follow`. A hidden current branch, or no scoped commit, gives a tip with no edge. `wt_offset ()` and `is_working_tree_at ()` stay 0 / false until the placeholder is actually in `graph_rows`, so the brief pending phase is consistent. The renderer's red span ends at `working_tree_target_row ()`. The probe now shows lane 0 and `max_lanes == 1`; tests cover the scoped and hidden-branch cases. |
| 3 | ✅ | `untracked` stays special; everything else uses `state_key_of (change.kind)`. Tested for staged modified / added / removed / renamed. |
| 4 | ✅ | The mid-load case now uses `FakeGitBackend.set_delay ("log", 120)` and asserts `loading` both before and after the status refresh. |
| 5 | ✅ | A comment explains the pre-allocation guard. |
| 6 | open (doc only) | `graph-uncommitted-changes.md` is unchanged: it still says "Ok: 59" and has the old line references. That only matters if the plan is reused; marking it done would be enough. |

---

## Should fix

### 1. The selected commit jumps one row on a clean ↔ dirty transition

`GraphPanelViewModel.on_status_changed` calls `recompute_status_counts ()` first, which flips
`has_working_tree_row`. Only then does it read `selected_commit`, to remember it for the reload.
`reload ()` reads it again the same way. At that moment the rows haven't been rebuilt, but
`commit_at ()` already applies the new `wt_offset ()`, so it returns the neighbouring commit:

- **clean → dirty**: row `n` resolves to `all_commits[n - 1]`, the commit above.
- **dirty → clean**: row `n` resolves to `all_commits[n]`, the commit below.

Probe (`build_linear`, select row 2 = "Commit 3", then dirty, then clean again):

```
PROBE1 clean->dirty: wanted 'Commit 3', got 'Commit 4'
PROBE1 dirty->clean: wanted 'Commit 3', got 'Commit 2'
```

It goes unnoticed in the tests because they all keep HEAD selected. With HEAD at row 0 and the
tree turning dirty, `commit_at (0)` is the working-tree row, which returns null and falls back to
`head_row ()`. That happens to be the right answer.

**Fix:** in `on_status_changed`, capture `selected_is_working_tree` and `selected_commit` (its
OID) **before** `recompute_status_counts ()`. Pass them into the reload, or set
`keep_selected_is_wt` / `keep_selected_oid` and skip the re-capture in `reload ()` for that call.
`reload ()` captures correctly when it's called for other reasons (refs, HEAD, filter), because the
offset hasn't changed then.

**Test:** the probe above: select a non-HEAD commit, make the tree dirty, then clean, and assert the
same OID stays selected both times. Also do it with the working-tree row selected → dirty → clean,
which should land on HEAD (already covered).

### 2. Scoped Log: when HEAD isn't in the scoped history, every commit moves to lane 1

The placeholder's parent is always `session.head.oid`. A scoped log runs
`git log --parents -- <path>`, which lists only commits that touched the path. When HEAD's own
commit didn't touch it, HEAD never arrives in the stream. `GraphLayout` then keeps lane 0 reserved
for HEAD all the way down: an empty lane line through every row, every real commit shifted one lane
to the right, and `head_row () == -1`, so the red span isn't drawn either.

Probe (`build_linear`, a newer HEAD commit touching another file, `file.txt` dirty, scoped to
`file.txt`):

```
PROBE2 head_row=-1, lane of first commit=1, max lanes=2, rows=6
```

The current tests miss it because, in both scoped tests (`test_services_integration` on `f.txt`,
`test_viewmodels` on `sub`), HEAD's commit touches the path.

The same happens in the normal log when the current branch is hidden through `hidden_branches`,
since `build_revisions` then doesn't walk it.

**Fix:** give the placeholder as parent the newest commit that will actually appear:

- **Scoped**: resolve it before prepending, with `git rev-list -1 HEAD -- <scope>`, which is cheap,
  in the `reload ()` path. Resolve it again when HEAD changes; that already triggers a reload.
  There's a subtlety with `--follow`, which can't be combined with `rev-list` on a path the same
  way. When `follow` is on, using no parent is acceptable.
- **Current branch hidden**: no parent.
- With no parent, the node draws as a tip with no edge, which is better than a dangling lane.

**Test:** the probe: a scoped graph where HEAD didn't touch the path. Assert
`graph_at (1).lane == 0`, `max_lanes == 1` for a linear history, and that the red edge reaches the
newest scoped commit.

---

## Smaller findings

3. **The icon for staged rows is always "added".**
   - `FileRow.state_key` maps `WorkingFileRow.state_text`, and every staged row's text is
     "Staged", so a staged deletion or modification gets the "added" icon. The plan specified this
     mapping.
   - `FileRow.change.kind` is already correct (`change_kind_for (wr.status)`).
   - Fix: return `"untracked"` for untracked rows and `state_key_of (change.kind)` otherwise.
     Renamed then also gets its own `"renamed"` key; `Widgets` already draws it like removed.
4. **The mid-load test doesn't prove a load was running.**
   - In the "transition while a reload is actively running" case in `test_graph_working_tree_node`,
     `graph.reload ()` is followed by a `TestAsync.run` that spins the main loop until the status
     refresh ends. On a five-commit repository, the load usually finishes first.
   - Assert `graph.loading` right after `reload ()`, and keep the load running. One way is the
     Stage 5 perf fixture; another is a `FakeGitBackend` whose `log` waits on a gate.
5. **An unrelated change in `GraphCanvas`.**
   - The new `if (page <= Renderers.GRAPH_ROW_HEIGHT) return;` in the scroll-to-row code isn't in
     the plan, and has no comment or test.
   - It looks like a guard against scrolling before the viewport is allocated. Add a one-line
     comment saying so, or split it into its own commit like Task 0.
6. **The plan is stale in a few places.**
   - It expects "Ok: 59"; it's 61 now.
   - The line references in the File Map and Tasks have shifted since Stage 6. This only matters
     if the plan is reused.
   - The "superpowers:" sub-skill note at the top refers to skills this project doesn't have.

---

## What I checked and found fine

- **Row indexing:**
  - `wt_offset ()`, `model_index ()`, `row_of_oid ()` and `commit_at ()` are consistent for
    filtered and unfiltered rows.
  - `pills_at`, `is_recyclable_at`, and the reset and revert subject look-ups handle the null
    commit.
- **Placeholder timing:** it's added to a fresh `GraphLayout` before `run_log` starts and never
  after commits are streamed. `reload ()` now also cancels a pending `schedule_reload`.
- **Live counts:** a count change emits `rows_changed` without a relayout. `working_tree_changed`
  refreshes Details and Files only while the row is selected and no inspect override is active.
- **Filter:** the row always stays at the top. The status bar shows "N of M commits shown" from
  commits only.
- **Files:** selection is kept by `row_key` (`S:` / `U:`) across live updates. A new `FileRow` per
  rebuild re-fires `selected`, so the diff stays live.
- **Tool targets:** Log and Standard resolve `FileTarget.from_working_row`, and the Scoped Log's
  Blame opens on the working file.
- **Shared `repo.commit`:** it lives in `HistoryActions` with `bind_not_busy`, and is gone from
  `WorkingTreeView`. The window test checks it's enabled in the Log window and opens the dialog.
- **Rendering:** the hollow red node and the red lane from row 0 to `head_row ()` are pixel-tested
  across a newer branch commit. The baselines for `log_window`, `standard_history` and
  `scoped_git_log` are updated.
- **Window tests:** context menu contents, revert disabled, `view.stage_hunk` on a working-tree
  file in the Log, Commit from the graph clearing the row and landing on the new HEAD, and the
  finalisation trackers.
