# Graph Uncommitted Changes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show a live `Working Tree/Index (N changed)` node at the top of the commit graph whenever the repository has uncommitted changes, and display the corresponding uncommitted files, live working/index diffs, and contextual actions when that node is selected.

**Architecture:** Prepend a single synthetic working-tree placeholder entry (with an all-zero sentinel OID matching the repository's object format — 40 hex digits for SHA-1, 64 for SHA-256 — and `parents = [HEAD]`) into `GraphPanelViewModel`'s `GraphLayout` pipeline whenever uncommitted changes exist (`status.entries` non-empty, respecting `scope_path` when scoped). Render that row in `Renderers.draw_graph_rows` as a hollow red node connected cleanly to `HEAD` (even across newer branch tips or detached/unborn HEAD), route clicks/menus in `GraphCanvas`, and switch `CommitPanels` / `CommitDetailsViewModel` / `FilesPanelViewModel` / `ChangesPanelViewModel` / `ToolActions` to live `WorkingFileRow` mode while selected.

**Tech Stack:** Vala 0.56, GLib/GObject/Gio, GTK 4, Cairo, Pango, Gee-0.8, Meson/Ninja (`CC=/usr/bin/gcc`, `-Dfatal_vala_warnings=true`).

## Global Constraints

- **Layer separation (`tests/test_layering.vala`)**: `src/core/`, `src/git/`, `src/services/`, and `src/viewmodels/` MUST NOT depend on `gtk4` / `NoGit.UI`. All graph state and status projection live in `GraphPanelViewModel`, `CommitDetailsViewModel`, and `FilesPanelViewModel`; all Cairo/GTK wiring lives in `src/ui/`.
- **Fatal warnings & CI**: Build and test under `fatal_vala_warnings=true` and `G_DEBUG=fatal-warnings`; no unused variables or reference cycles (closures on widgets/VMs hold `WeakObjectRef` / `WeakWindowRef`).
- **Performance (< 50 ms main-loop stall)**: Recomputing status counts must be O(1) for label updates while dirty state persists (`8 changed -> 9 changed` does not re-run `GraphLayout`). A clean <-> dirty transition triggers the existing `reload ()` (cancel the running load, reset `GraphLayout`, re-stream with the placeholder prepended or omitted). Do **not** relayout on a worker thread: `run_log` streams batches into `layout.add (batch)` on the main loop, and a second thread laying out `all_commits` at the same time would race with it. Reloads are already chunked and cancellable, and clean <-> dirty transitions are rare (they don't happen on every keystroke-level status change).
- **Working Tree / Index selection**: Selecting row 0 when uncommitted changes exist shows live unstaged (`Index vs. Working Tree`) and staged (`HEAD vs. Index`) files in `Files` and live diffs in `Changes`, while keeping `GraphPanelViewModel.selected_commit == null` so commit-only operations (revert, branch/tag at commit, reset) cannot target a non-existent commit OID.

---

## File Map

| File | Responsibility |
|---|---|
| [src/viewmodels/panels/graph_panel_vm.vala](../../src/viewmodels/panels/graph_panel_vm.vala) | Track live uncommitted counts from `session.status`, inject/remove synthetic working-tree node in `GraphLayout`, keep `commit_count` separate from `row_count`, preserve working-tree selection across refreshes, support text filtering |
| [src/viewmodels/panels/commit_details_vm.vala](../../src/viewmodels/panels/commit_details_vm.vala) | Add `is_working_tree` state and `show_working_tree (StatusSnapshot?, HeadInfo?)` header summary |
| [src/viewmodels/panels/files_panel_vm.vala](../../src/viewmodels/panels/files_panel_vm.vala) | Allow `FileRow` to wrap a `WorkingFileRow` and add `show_working_status (StatusSnapshot?, string? scope_path)` preserving selection across status refreshes |
| [src/ui/renderers.vala](../../src/ui/renderers.vala) | Render `Working Tree/Index` row with hollow red ring node (`status_conflict` / `#d94a38`) and bold subject without ref pills, author badge, or timestamp |
| [src/ui/widgets/graph_canvas.vala](../../src/ui/widgets/graph_canvas.vala) | Handle right-click context menu on the Working Tree row (`Commit…`, `Save Stash…`, `Open Working Tree Window`) |
| [src/ui/factories/commit_panels.vala](../../src/ui/factories/commit_panels.vala) | Forward Working Tree graph selection + live `session.status_changed` to `CommitDetailsViewModel`, `FilesPanelViewModel`, and `ChangesPanelViewModel.show_working_file` |
| [src/ui/widgets/diff_panes.vala](../../src/ui/widgets/diff_panes.vala) | Task 0 (existing bug, separate commit): `register_view_actions` parameter so `StandardWindowView` Local Files hunk shortcuts are not shadowed by History |
| [src/ui/factories/history_actions.vala](../../src/ui/factories/history_actions.vala) | Install `repo.commit` (opens `commit_dialog`) for every window, so the working-tree row's "Commit…" works in Log / Standard / Scoped Log |
| [src/ui/views/main/working_tree_view.vala](../../src/ui/views/main/working_tree_view.vala) | Drop its own `repo.commit` install (now shared), or keep the `lookup_action` guard |
| [tests/meson.build](../../tests/meson.build) | Add `support/test_async.vala`, `support/watch_helpers.vala`, `support/repo_builder.vala` to the `viewmodels` test binary |
| [src/ui/views/main/log_window_view.vala](../../src/ui/views/main/log_window_view.vala) | Display `commit_count` in status bar, resolve `FileTarget.from_working_row` in `install_tools` |
| [src/ui/views/main/standard_window_view.vala](../../src/ui/views/main/standard_window_view.vala) | Resolve `FileTarget.from_working_row` in `install_tools`, preserve `view.*` hunk actions in Local Files mode |
| [src/ui/views/tools/scoped_log_view.vala](../../src/ui/views/tools/scoped_log_view.vala) | Handle `selected_is_working_tree` in Blame button (pass `null` OID instead of crashing or assuming commit) |
| [tests/test_viewmodels.vala](../../tests/test_viewmodels.vala) | Unit & fake-backend tests for `GraphPanelViewModel` working-tree node, relayout, filter, `CommitDetailsViewModel`, and `FilesPanelViewModel` |
| [tests/test_window_instantiation.vala](../../tests/test_window_instantiation.vala) | Log & Standard History window tests for clicking Working Tree row, context menu, diffs, and updating commit/row count assertions |
| [tests/test_local_workflow.vala](../../tests/test_local_workflow.vala) | Update dirty-repo `graph_vm.commit_at` checks to `head_row ()` and verify live Working Tree node creation/removal in Log window across stage/commit/stash |
| [tests/baseline/](../../tests/baseline/) | Inspect and refresh `log_window.png`, `standard_history.png`, and `scoped_git_log.png` after visual review |

---

### Task 0: Fix the existing hunk-shortcut shadowing in the Standard window (separate commit)

This bug exists **today**, independent of this feature. Fix and commit it first, with its own test,
so the feature diff doesn't carry it.

**Bug:** `DiffPanes.add_hunk_action` registers `view.stage_hunk` / `view.unstage_hunk` /
`view.revert_hunk` only for the first changes panel attached in a window
([src/ui/widgets/diff_panes.vala:221-226](../../src/ui/widgets/diff_panes.vala#L221-L226)).
`StandardWindowView` attaches the History panel first (`bind_history`, line 233) and the Local
Files panel second (line 298). So in Local Files mode, the menu items and keyboard shortcuts for
hunk staging drive the History panel's view model. The `>>` / `<<` / `×` buttons work because they
are wired to their own panel; only the `view.*` actions are affected.

**Files:**
- Modify: [src/ui/widgets/diff_panes.vala](../../src/ui/widgets/diff_panes.vala) — add `bool register_view_actions = true` to `DiffPanes.attach`; skip the three `add_hunk_action` calls when it is false.
- Modify: [src/ui/views/main/standard_window_view.vala](../../src/ui/views/main/standard_window_view.vala) — pass `false` from `bind_history`, so `bind_local_files` owns the window's `view.*` hunk actions.
- Test: [tests/test_window_instantiation.vala](../../tests/test_window_instantiation.vala)

- [ ] **Step 1: Write the failing test** — Standard window on a repository with an unstaged hunk, Local Files mode, select the file; `view.stage_hunk` is enabled, and activating it stages the hunk (`git diff --cached` shows it).
- [ ] **Step 2: Run it and see it fail** (the action is bound to History's view model, so it is disabled).
- [ ] **Step 3: Implement the parameter and pass `false` from `bind_history`.**
- [ ] **Step 4: Run `nogit:window_instantiation`; commit as a bug fix.**

In the Log window there is only one changes panel, so it keeps the default (`true`). Task 3 relies
on that, because it lets `view.stage_hunk` work on a working-tree file inspected in the Log.

---

### Task 1: Add Working Tree Row State & Layout Routing to `GraphPanelViewModel`

**Files:**
- Modify: [src/viewmodels/panels/graph_panel_vm.vala](../../src/viewmodels/panels/graph_panel_vm.vala)
- Modify: [tests/meson.build](../../tests/meson.build) (support files for the `viewmodels` test binary, Step 1)
- Test: [tests/test_viewmodels.vala](../../tests/test_viewmodels.vala)

**Design & Exact Interfaces:**

1. Define sentinel & properties on `GraphPanelViewModel`. The sentinel is all zeros, with the
   length taken from `session.info.object_format` (`"sha256"` → 64 digits, otherwise 40), so it
   has the same shape as every real OID in the repository. Compute it once in `construct`:
   ```vala
   public string working_tree_oid_hex { get; private set; }   // "000…0", 40 or 64 digits

   // in construct:
   working_tree_oid_hex = string.nfill (session.info.object_format == "sha256" ? 64 : 40, '0');

   public bool has_working_tree_row { get; private set; default = false; }
   public bool selected_is_working_tree { get; private set; default = false; }
   public uint working_tree_changed_count { get; private set; default = 0; }
   public uint working_tree_unstaged_count { get; private set; default = 0; }
   public uint working_tree_staged_count { get; private set; default = 0; }
   public string working_tree_label { get; private set; default = ""; }
   ```
2. Separate commit array vs graph-row indexing cleanly:
   - Keep `all_commits` storing only real `Commit` objects (`commit_count = all_commits.size`).
   - Add helper `private int wt_offset () { return has_working_tree_row ? 1 : 0; }`.
   - `graph_rows` holds `GraphRow` for row `0` (`working_tree_oid_hex`) when `has_working_tree_row == true`, followed by `GraphRow`s for `all_commits[0..]`.
   - Update `row_of_oid (string hex)`: looks up `all_commits` index `idx`, translates to `(filtered != null) ? filtered.index_of (idx + wt_offset ()) : idx + wt_offset ()`.
   - Update index helpers:
     - `public bool is_working_tree_at (int row)`: checks `has_working_tree_row && model_index (row) == 0`.
     - `public Commit? commit_at (int row)`: returns `null` when `is_working_tree_at (row)`, otherwise `all_commits.get (model_index (row) - wt_offset ())`.
     - `public GraphRow graph_at (int row)`: returns `graph_rows.get (model_index (row))`.
     - `public void pills_at (int row, out string[] labels, out string[] kinds)`: sets empty arrays `{}` when `is_working_tree_at (row)`.
     - `public bool is_recyclable_at (int row)`: returns `false` when `is_working_tree_at (row)`.
   - `update_selection_flags ()`: sets `selected_is_working_tree = (selected_index >= 0 && selected_index < row_count && is_working_tree_at (selected_index))`, `has_selection = (cm != null || selected_is_working_tree)`, `can_revert_selection = (cm != null && cm.parents.size <= 1)`.
3. Placeholder `Commit` builder for `GraphLayout`. The constructor is
   `Commit (Oid oid, Gee.List<Oid?> parents, Signature author, Signature committer, string subject)`
   — five arguments, nullable parent element type ([src/core/models/commit.vala:37](../../src/core/models/commit.vala#L37)):
   ```vala
   private Commit build_working_tree_placeholder () {
       var parents = new Gee.ArrayList<Oid?> ();
       if (session.head != null && session.head.oid != null && !session.head.unborn) {
           parents.add (session.head.oid);
       }
       var sig = new Signature ("Working Tree", "", new GLib.DateTime.now_utc ());
       return new Commit (Oid (working_tree_oid_hex), parents, sig, sig, working_tree_label);
   }
   ```
   - Feed `[build_working_tree_placeholder ()]` into `layout.add (...)` in `reload ()` BEFORE `run_log.begin ()` whenever `has_working_tree_row == true`, so every streamed commit batch inherits lane 0 reserved for `HEAD` (fixing any newer branch above `HEAD`, detached HEAD, or unborn dirty repo automatically).
4. Live `on_status_changed ()` handling:
   - Add signal `public signal void working_tree_changed ();` emitted whenever `on_status_changed ()` updates working-tree state.
   - Recompute `changed`, `unstaged`, `staged` from `session.status` (skipping `FileStatus.IGNORED`). When `scope_path != null`, an entry counts if `scope_path` is the file itself **or a directory containing it**: `matches_scope (p) = p == scope_path || p.has_prefix (scope_path.has_suffix ("/") ? scope_path : scope_path + "/")`, checked for both `e.path` and `e.orig_path`. Scoped logs open on files today, but `scope_path` is passed to `git log -- <path>` and may be a directory; exact matching would hide the row there.
   - Case A (`was_dirty == now_dirty`): update counts + `working_tree_label = "Working Tree/Index (%u changed)".printf (changed)` and emit `rows_changed ()` in **O(1)** without touching `GraphLayout`. The row's filter visibility doesn't depend on the label (see item 5), so no re-filtering is needed.
   - Case B (`was_dirty != now_dirty`): remember the selection (`keep_selected_is_wt`, `keep_selected_oid`), then call `reload ()`. `reload ()` already cancels any running load and resets `GraphLayout`; it now prepends `build_working_tree_placeholder ()` with `layout.add` before `run_log.begin ()` when `has_working_tree_row`. When the load finishes, `restore_selection ()` re-applies the selection:
     - Keep the working-tree row selected if the user had it selected and it still exists; if it vanished because everything was committed/discarded, land on `head_row ()`.
     - If the user had a commit selected, select that commit again by OID (the row index shifts by ±1).
   - If a clean <-> dirty transition happens **while** a load is running, call `reload ()` again; it cancels the running load and starts over with the right placeholder. Never call `layout.add` for the placeholder after commits have been streamed into the current layout.
   - When opening or resetting (`restore_selection ()`): prefer `keep_selected_is_wt` (if true and still `has_working_tree_row`), else `keep_selected_oid`, else `head_row ()`, else `0` (so default initial selection stays on `HEAD`, while uncommitted node sits directly above it and remains selectable/sticky across refreshes).
5. Text filter: while a filter is active, the working-tree row **always stays visible at the top** (model index 0 is always kept in `filtered`), whatever the filter text. It isn't a commit, so matching its label against a commit search would make it flicker in and out as the count changes. `apply_filter ()` starts `filtered` with `0` when `has_working_tree_row`, then appends matching commit rows as today (offset by `wt_offset ()`). The status bar's "N of M commits shown" counts commits only (Task 2, item 4).

- [ ] **Step 1: Write failing VM tests in `tests/test_viewmodels.vala`**

First give the `viewmodels` test binary the support files this test uses. Today it is built from
`test_viewmodels.vala` alone ([tests/meson.build:190](../../tests/meson.build#L190)), so
`RepoBuilder`, `TestAsync` and `WatchHelpers` don't exist there:

```meson
t_viewmodels = executable(
  'test-viewmodels',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'test_viewmodels.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
```

Check that none of the three files clashes with a helper already defined in `test_viewmodels.vala`
(for example a local `pump_until`). If one does, rename or drop the local copy.

`build_linear ()` commits only `file.txt` (five times), so the test dirties `file.txt`, and the
second dirty file is untracked:

```vala
private static void test_graph_working_tree_node () {
    var rb = new RepoBuilder ();
    string repo = rb.build_linear ();
    rb.git (repo, { "checkout", "-b", "other" });
    rb.commit_file (repo, "other.txt", "x\n", "Newer on other branch");
    rb.git (repo, { "checkout", "main" });

    var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
    var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
    RepositorySession? session = null;
    TestAsync.run ((done) => {
        services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
            try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
        });
    });
    assert (WatchHelpers.wait_until (() => session.refs != null && session.status != null, 3000));

    var graph = new GraphPanelViewModel (session, settings);
    pump_until (() => !graph.loading && graph.row_count > 0);
    // Clean initially: no Working Tree row, HEAD selected.
    assert (!graph.has_working_tree_row);
    int clean_commits = graph.commit_count;
    assert (graph.row_count == clean_commits);
    assert (graph.selected_index == graph.head_row ());

    // Make dirty: Working Tree/Index appears at row 0 connected down to HEAD, even below newer branch commit.
    rb.write_text (repo, "file.txt", "dirty edit\n");
    TestAsync.run ((done) => {
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
    });
    pump_until (() => graph.has_working_tree_row);
    assert (graph.row_count == clean_commits + 1);
    assert (graph.commit_count == clean_commits);
    assert (graph.is_working_tree_at (0));
    assert (graph.working_tree_changed_count == 1);
    assert ("Working Tree/Index (1 changed)" == graph.working_tree_label);
    // HEAD selection shifted by +1 cleanly, and GraphLayout kept a continuous edge from lane 0 to HEAD.
    assert (graph.selected_index == graph.head_row ());
    assert (graph.graph_at (0).edges.size == 1);

    // Selecting row 0 leaves selected_commit null and disables revert.
    graph.selected_index = 0;
    assert (graph.selected_is_working_tree);
    assert (graph.selected_commit == null);
    assert (graph.has_selection);
    assert (!graph.can_revert_selection);

    // Adding a second dirty file keeps row 0 selected and updates count without full reload.
    rb.write_text (repo, "untr.txt", "new\n");
    TestAsync.run ((done) => {
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
    });
    assert (graph.selected_index == 0);
    assert (graph.working_tree_changed_count == 2);

    // Clean again removes row 0 and returns selection to HEAD.
    rb.git (repo, { "checkout", "--", "file.txt" });
    GLib.FileUtils.unlink (GLib.Path.build_filename (repo, "untr.txt"));
    TestAsync.run ((done) => {
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
    });
    pump_until (() => !graph.has_working_tree_row);
    assert (graph.row_count == clean_commits);
    assert (graph.selected_index == graph.head_row ());

    graph.dispose_vm ();
    services.shutdown ();
    rb.cleanup ();
}
```

- [ ] **Step 2: Run test to verify compilation/assertion failure before implementation**

Run: `ninja -C build-ci && G_DEBUG=fatal-warnings meson test -C build-ci nogit:viewmodels --print-errorlogs`
Expected: FAIL (missing `has_working_tree_row`, `is_working_tree_at`, etc.).

- [ ] **Step 3: Implement `GraphPanelViewModel` working-tree node & layout updates**

Implement the properties, `on_status_changed ()`, `recompute_status_counts ()`, the placeholder prepend in `reload ()`, `wt_offset ()`, `commit_at ()` / `graph_at ()` / `pills_at ()` / `is_recyclable_at ()` / `restore_selection ()` / `apply_filter ()` in [src/viewmodels/panels/graph_panel_vm.vala](../../src/viewmodels/panels/graph_panel_vm.vala). Add test cases for: a filter that matches no commit (the working-tree row still shows), a dirty → clean transition during a running load (no stale placeholder row), and a scoped graph on a directory containing the changed file.

- [ ] **Step 4: Run `nogit:viewmodels` and `nogit:layering` to verify**

Run: `ninja -C build-ci && G_DEBUG=fatal-warnings meson test -C build-ci nogit:viewmodels nogit:layering --print-errorlogs`
Expected: PASS.

---

### Task 2: Render `Working Tree/Index` Node and Context Menu in `Renderers` & `GraphCanvas`

**Files:**
- Modify: [src/ui/renderers.vala](../../src/ui/renderers.vala) (`draw_graph_rows`, around lines 739–841, plus new helper `draw_working_tree_node`)
- Modify: [src/ui/widgets/graph_canvas.vala](../../src/ui/widgets/graph_canvas.vala) (`populate_menu_for_row`, lines 191–245)
- Modify: [src/ui/views/main/log_window_view.vala](../../src/ui/views/main/log_window_view.vala) (`update_commit_count`, lines 120–128)
- Modify: [src/ui/factories/history_actions.vala](../../src/ui/factories/history_actions.vala) and [src/ui/views/main/working_tree_view.vala](../../src/ui/views/main/working_tree_view.vala) (shared `repo.commit`, item 2)

**Design & Exact Code Changes:**

1. In `Renderers.draw_graph_rows` ([src/ui/renderers.vala](../../src/ui/renderers.vala)):
   - Add helper:
     ```vala
     private static void draw_working_tree_node (
         Cairo.Context cr,
         double cx,
         double cy,
         string bg_hex
     ) {
         double radius = 4.4;
         set_color (cr, bg_hex);
         cr.arc (cx, cy, radius + 1.4, 0.0, 2.0 * Math.PI);
         cr.fill ();

         set_color (cr, pal ("status_conflict", "#d94a38"));
         cr.set_line_width (1.8);
         cr.arc (cx, cy, radius, 0.0, 2.0 * Math.PI);
         cr.stroke ();
     }
     ```
   - Edge colour (decided): the edge from the working-tree node down to `HEAD` is drawn in **`pal ("status_conflict", "#d94a38")` along its whole length**, the same red as the node's ring. `GraphLayout` assigns lane colours by index, so colouring only the row-0 segment would leave a red stub followed by a differently coloured lane. Implementation:
     - Mark the placeholder's edges: `GraphLayout` keeps the edge's lane colour index as usual. `GraphPanelViewModel` records the lane the placeholder started in (`working_tree_lane`, read from `graph_at (0)` after the placeholder is added) and the HEAD row (`head_row ()`).
     - In the edge pass (`show_lanes`), for rows `0 .. head_row ()`, draw edges in `working_tree_lane` (`FROM_NODE` on row 0, `PASS_THROUGH` in between, `INTO_NODE` on the HEAD row) with the `status_conflict` colour instead of `GRAPH_LANE_COLORS[e.color]`. All other edges are unchanged.
     - Test in `nogit:renderers`: with a newer branch commit between the working-tree row and HEAD, the pixels along `working_tree_lane` on rows 0 to HEAD are the `status_conflict` colour.
   - In the node pass:
     ```vala
     if (vm.is_working_tree_at (i)) {
         draw_working_tree_node (cr, cx, cy, row_bg_color (i == vm.selected_index, i));
     } else {
         draw_commit_node (cr, cx, cy, color, i == head_row, g.is_merge,
                           row_bg_color (i == vm.selected_index, i), vm.is_recyclable_at (i));
     }
     ```
   - In the text/metadata pass (`if (width >= 140)`):
     ```vala
     if (vm.is_working_tree_at (i)) {
         string[] no_labels = {};
         string[] no_kinds = {};
         draw_row_pills_and_subject (
             cr, graph_col_w + 6.0, cy, w - 12.0,
             no_labels, no_kinds,
             vm.working_tree_label,
             true,
             i == vm.selected_index,
             false
         );
     } else {
         var c = vm.commit_at (i);
         if (c != null) {
             // existing commit metadata + pills + subject drawing
         }
     }
     ```
2. Make `repo.commit` available in every window that has a graph. Today it is installed only by
   `WorkingTreeView` ([src/ui/views/main/working_tree_view.vala:219-229](../../src/ui/views/main/working_tree_view.vala#L219-L229)),
   where it opens `commit_dialog`. In the Log, Standard and Scoped Log windows it doesn't exist, so
   a "Commit…" menu item there would always show greyed out.
   - Move that block into `HistoryActions.install` ([src/ui/factories/history_actions.vala](../../src/ui/factories/history_actions.vala)),
     which all four windows already call: `repo.commit` opens `commit_dialog` with
     `View.open_from (w, "commit_dialog", true)`, bound with `ActionState.bind_not_busy` like the other
     write actions.
   - Remove it from `WorkingTreeView` (or keep its `lookup_action ("commit") == null` guard, so
     whichever runs first installs it once).
   - Test: `repo.commit` exists and is enabled in the Log window, and activating it opens `commit_dialog`.
3. In `GraphCanvas.populate_menu_for_row` ([src/ui/widgets/graph_canvas.vala](../../src/ui/widgets/graph_canvas.vala)):
   - Before `var cm = v.selected_commit;`:
     ```vala
     if (v.is_working_tree_at (row_idx)) {
         var sec1 = new GLib.Menu ();
         sec1.append_item (new GLib.MenuItem ("Commit…", "repo.commit"));
         sec1.append_item (new GLib.MenuItem ("Save Stash…", "repo.save_stash"));
         var sec2 = new GLib.Menu ();
         sec2.append_item (new GLib.MenuItem ("Working Tree Window", "app.open_wt"));
         m.append_section (null, sec1);
         m.append_section (null, sec2);
         return true;
     }
     ```
4. In `LogWindowView.update_commit_count` ([src/ui/views/main/log_window_view.vala:120-128](../../src/ui/views/main/log_window_view.vala#L120-L128)):
   - Show `graph.commit_count` (real commits) rather than `graph.row_count` in `"N commits shown"` (when `filter_active`, keep `"%d of %d commits shown"`), so having an uncommitted row does not inflate the commit count by 1.

- [ ] **Step 1: Write test for `GraphCanvas.populate_menu_for_row` on Working Tree row vs commit row**
  In [tests/test_window_instantiation.vala](../../tests/test_window_instantiation.vala), verify right-clicking row 0 on a dirty repo populates `"Commit…"` (`repo.commit`) and `"Save Stash…"` (`repo.save_stash`) without `"Check Out…"` or `"Reset Current Branch Here"`, and that `repo.commit` is **enabled** in the Log window (item 2) so the menu item is not greyed out.
- [ ] **Step 2: Run test to verify failure**
- [ ] **Step 3: Implement `Renderers`, the shared `repo.commit` action in `HistoryActions`, `GraphCanvas`, and `LogWindowView.update_commit_count` updates**
- [ ] **Step 4: Run `nogit:renderers`, `nogit:log_docking`, and the new test to verify pass**

Run: `ninja -C build-ci && G_DEBUG=fatal-warnings meson test -C build-ci nogit:renderers nogit:log_docking --print-errorlogs`
Expected: PASS.

---

### Task 3: Wire Working Tree Inspection into `CommitDetailsViewModel`, `FilesPanelViewModel`, `CommitPanels`, & Tool Windows

**Files:**
- Modify: [src/viewmodels/panels/commit_details_vm.vala](../../src/viewmodels/panels/commit_details_vm.vala)
- Modify: [src/viewmodels/panels/files_panel_vm.vala](../../src/viewmodels/panels/files_panel_vm.vala)
- Modify: [src/ui/factories/commit_panels.vala](../../src/ui/factories/commit_panels.vala)
- Modify: [src/ui/widgets/diff_panes.vala](../../src/ui/widgets/diff_panes.vala)
- Modify: [src/ui/views/main/log_window_view.vala](../../src/ui/views/main/log_window_view.vala)
- Modify: [src/ui/views/main/standard_window_view.vala](../../src/ui/views/main/standard_window_view.vala)
- Modify: [src/ui/views/tools/scoped_log_view.vala](../../src/ui/views/tools/scoped_log_view.vala)
- Test: [tests/test_viewmodels.vala](../../tests/test_viewmodels.vala), [tests/test_window_instantiation.vala](../../tests/test_window_instantiation.vala)

**Design & Exact Code Changes:**

1. **`CommitDetailsViewModel`** ([src/viewmodels/panels/commit_details_vm.vala](../../src/viewmodels/panels/commit_details_vm.vala)):
   - Add `public bool is_working_tree { get; private set; default = false; }`.
   - Update `clear ()` and `fill_header ()` to set `is_working_tree = false`.
   - Add:
     ```vala
     public void show_working_tree (StatusSnapshot? status, HeadInfo? head) {
         if (delay_source != 0) {
             GLib.Source.remove (delay_source);
             delay_source = 0;
         }
         if (load_cancel != null) {
             load_cancel.cancel ();
         }
         pending = null;
         details = null;
         has_commit = false;
         is_working_tree = true;
         short_id = "WT";
         initials = "WT";
         author = "";
         date_text = "";
         parents_text = (head != null && head.branch != null)
             ? "on branch " + head.branch
             : ((head != null && head.oid != null && !head.unborn) ? "on " + head.oid.short_hex () : "unborn HEAD");
         uint unstaged_n = 0;
         uint staged_n = 0;
         uint changed_n = 0;
         if (status != null) {
             foreach (var e in status.entries) {
                 if (e.worktree_status == FileStatus.IGNORED) {
                     continue;
                 }
                 bool u = e.unstaged || e.conflict != ConflictKind.NONE;
                 bool s = e.staged && e.conflict == ConflictKind.NONE;
                 if (u) unstaged_n++;
                 if (s) staged_n++;
                 if (u || s) changed_n++;
             }
         }
         subject = "Working Tree / Index";
         message = "%u changed (%u unstaged, %u staged)".printf (changed_n, unstaged_n, staged_n);
         header_changed ();
     }
     ```
2. **`FilesPanelViewModel` & `FileRow`** ([src/viewmodels/panels/files_panel_vm.vala](../../src/viewmodels/panels/files_panel_vm.vala)):
   - Add optional working-tree backing on `FileRow`:
     ```vala
     public WorkingFileRow? working_row { get; construct; default = null; }
     public string row_key { owned get { return working_row != null ? working_row.row_key : path; } }
     ```
   - Update `FileRow.state_text`: when `working_row != null`, return `working_row.state_text` (`"Modified"`, `"Untracked"`, `"Staged"`, `"Deleted"`, `"Renamed"`, `"Conflict"`).
   - Update `FileRow.state_key`: when `working_row != null`, map `working_row.state_text` (`"staged"` / `"added"` -> `"added"`, `"untracked"` -> `"untracked"`, `"deleted"` / `"renamed"` -> `"removed"`, `"conflict"` -> `"conflict"`, else `"modified"`).
   - Add `private Gee.List<WorkingFileRow> working_rows = new Gee.ArrayList<WorkingFileRow> ();` and `public bool is_working_tree { get; private set; default = false; }`.
   - In `show_changes (Oid? commit, Gee.List<FileChange>? list)`: set `is_working_tree = false; working_rows.clear ();`.
   - Add `public void show_working_status (StatusSnapshot? status, string? scope_path = null)`:
     - Sets `commit_oid = null; is_working_tree = true; changes.clear (); working_rows.clear ();`
     - Iterates `status.entries`: skips `IGNORED`, skips paths not matching `scope_path` when set, appends `new WorkingFileRow (e, true)` when `e.staged && e.conflict == ConflictKind.NONE` and `new WorkingFileRow (e, false)` when `e.unstaged || e.conflict != ConflictKind.NONE`.
     - Sets `total_count = working_rows.size` and calls `rebuild ()`.
   - In `rebuild ()`:
     - When `is_working_tree`, iterates `working_rows`, filters by `needle`, synthesizes a `FileChange (wr.path, wr.old_path, change_kind_for (wr.status), 0, 0)` (note `ChangeKind`), constructs `new FileRow.for_working (ch, wr)`, and preserves selection by `row_key` (`"S:" + path` / `"U:" + path`) so live updates preserve the exact staged/unstaged selection!
3. **`CommitPanels.bind`** ([src/ui/factories/commit_panels.vala](../../src/ui/factories/commit_panels.vala)):
   - Use `graph.session` cleanly (`var s_ref = new WeakObjectRef (graph.session);`).
   - On `graph.notify["selected-index"]`:
     - If `g.selected_is_working_tree`: call `d.show_working_tree (s.status, s.head)` and `f.show_working_status (s.status, g.scope_path)` immediately!
     - Else: call `d.show_commit (g.selected_commit)` (and `details.notify["details"]` updates `f.show_changes (...)` as before).
   - Subscribe to `graph.working_tree_changed` (so lifecycle stays tied to `graph` rather than keeping an extra handler on `session`): when `g.selected_is_working_tree` is true, refresh `d.show_working_tree (s.status, s.head)` and `f.show_working_status (s.status, g.scope_path)` live!
   - On `files.notify["selected"]`:
     ```vala
     if (f.selected != null && f.selected.working_row != null) {
         c.show_working_file (f.selected.working_row);
     } else {
         c.show_file (f.commit_oid, f.selected);
     }
     ```
   - In `render_header`:
     ```vala
     if (d.is_working_tree) {
         Widgets.populate_commit_header_values (box, "WT", d.subject, d.parents_text, "", d.message);
         return;
     }
     ```
   - In `first_selection_immediate`: return early if `d.has_commit || d.is_working_tree`, and fire for `(g.selected_commit != null || g.selected_is_working_tree)`.
4. **Tool windows & Standard window `view.*` hunk actions**:
   - In `LogWindowView.install_tools` ([src/ui/views/main/log_window_view.vala:137-146](../../src/ui/views/main/log_window_view.vala#L137-L146)) and `StandardWindowView.install_tools` ([src/ui/views/main/standard_window_view.vala:109-127](../../src/ui/views/main/standard_window_view.vala#L109-L127)):
     - When `f.selected.working_row != null`, return `new FileTarget.from_working_row (f.selected.working_row)`.
   - In `ScopedLogView` ([src/ui/views/tools/scoped_log_view.vala:109-115](../../src/ui/views/tools/scoped_log_view.vala#L109-L115)):
     - When `g.selected_commit == null` (i.e. `g.selected_is_working_tree`), `at` stays `null`, opening Blame cleanly on the working file.
   - `view.*` hunk actions: covered by **Task 0** (done first). In `LogWindowView`, `bind_commit_panels` keeps the default `register_view_actions = true`, so `view.stage_hunk` / `view.unstage_hunk` / `view.revert_hunk` work when a working-tree file is inspected in the Log. In the Standard window's History mode, the `>>` / `<<` / `×` buttons work on the working-tree file directly; the `view.*` shortcuts stay with Local Files.

- [ ] **Step 1: Write failing VM tests for `CommitDetailsViewModel.show_working_tree` and `FilesPanelViewModel.show_working_status`** in `tests/test_viewmodels.vala`
- [ ] **Step 2: Implement `CommitDetailsViewModel`, `FilesPanelViewModel`, `CommitPanels`, `DiffPanes`, `LogWindowView`, `StandardWindowView`, and `ScopedLogView` changes**
- [ ] **Step 3: Run `nogit:viewmodels` cleanly**

Run: `ninja -C build-ci && G_DEBUG=fatal-warnings meson test -C build-ci nogit:viewmodels --print-errorlogs`
Expected: PASS.

---

### Task 4: Existing Test Compatibility, Window Integration Tests, and Visual Baselines

**Files:**
- Modify: [tests/test_viewmodels.vala](../../tests/test_viewmodels.vala)
- Modify: [tests/test_window_instantiation.vala](../../tests/test_window_instantiation.vala)
- Modify: [tests/test_local_workflow.vala](../../tests/test_local_workflow.vala)
- Update (if visually verified): [tests/baseline/log_window.png](../../tests/baseline/log_window.png), [tests/baseline/standard_history.png](../../tests/baseline/standard_history.png), [tests/baseline/scoped_git_log.png](../../tests/baseline/scoped_git_log.png)

**Exact Checks & Updates:**

1. Audit & adjust existing test expectations where dirty repositories previously had `row_count == commit_count` or `commit_at (0)` instead of `commit_at (head_row ())`:
   - [tests/test_window_instantiation.vala:1749](../../tests/test_window_instantiation.vala#L1749): `log_status_right_label` now equals `"features-odyssey · %d commits shown".printf (log_view.graph_vm.commit_count)` (`SampleRepository` `features-odyssey` is dirty, so `row_count == commit_count + 1`).
   - [tests/test_local_workflow.vala:262-263](../../tests/test_local_workflow.vala#L262-L263): after partial commit (while `line-23-b` remains unstaged!), `log_view.graph_vm.has_working_tree_row == true`, `log_view.graph_vm.commit_count == 3`, `log_view.graph_vm.row_count == 4`, and `log_view.graph_vm.commit_at (log_view.graph_vm.head_row ()).subject == "Workflow partial commit"`. Same after Amend (`line 305`) until Step 7 (`save_stash`), where the repo becomes clean (`!log_view.graph_vm.has_working_tree_row && log_view.graph_vm.row_count == 3`) and Step 9 (`pop_stash_index`) restores `log_view.graph_vm.has_working_tree_row`!
   - Also check `tests/test_local_workflow.vala:598` (`commit 6000`): all 6000 files were committed and working tree is clean, so `has_working_tree_row == false` and `commit_at (0)` remains exact.
2. Add comprehensive window integration test `test_graph_uncommitted_changes_step` in [tests/test_window_instantiation.vala](../../tests/test_window_instantiation.vala):
   - Open `log_window` on a real repo with 1 modified file, 1 staged file, and 1 untracked file.
   - Verify `graph_vm.has_working_tree_row`, `graph_vm.working_tree_label == "Working Tree/Index (3 changed)"`, `graph_vm.head_row () == 1`.
   - Click row `0` (`graph_vm.selected_index = 0`): verify `details_vm.is_working_tree`, `files_vm.total_count >= 3`, `changes_vm.source == Source.WORKING`, and diff title shows `"Index vs. Working Tree"` or `"HEAD vs. Index"`.
   - Test `GraphCanvas.populate_menu_for_row (graph_vm, menu, 0)` returns `"Commit…"` / `"Save Stash…"` / `"Working Tree Window"`, and verify `repo.revert` is disabled while row 0 is selected.
   - Test staging/committing via `repo.commit` / `CommitDialogView`: verify row 0 updates its count live while partially staged and disappears smoothly once clean, leaving selection on the new `HEAD` commit (`commit_at (0)`).
   - Verify `WeakWindowTracker` clean finalization (zero reference leaks from `CommitPanels` status listener or `WorkingFileRow` targets).
3. Update & visually inspect PNG baselines:
   - Run `ninja -C build-ci` and `meson test -C build-ci nogit:visual_baseline --print-errorlogs`.
   - Inspect diff images in `build-ci/tests/visual-out/` for `log_window`, `standard_history`, and `scoped_git_log`; confirm the hollow red ring node + bold `"Working Tree/Index (N changed)"` label renders crisply without clipping or pill overlap.
   - Run `meson compile -C build-ci update-baseline` and re-inspect updated baseline PNGs.

- [ ] **Step 1: Add the integration test & update dirty-repo assertions in `tests/test_local_workflow.vala` and `tests/test_window_instantiation.vala`**
- [ ] **Step 2: Run unit, integration, and visual suites**
- [ ] **Step 3: Inspect & refresh affected visual baselines (`update-baseline`)**
- [ ] **Step 4: Run both full CI scripts cleanly**

Run: `./ci.sh --keep && ./ci.sh --headless --keep`
Expected: `Ok: 59, Fail: 0`, `nogit --list OK`, `==> CI passed` in both desktop and headless Weston runs.
