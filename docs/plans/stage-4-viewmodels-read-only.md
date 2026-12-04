# Stage 4 — ViewModels + read-only screens: implementation plan

**Date:** 2026-12-03
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 4
**Starts from:** Stage 3 (services: sessions, watcher, jobs, registry, settings, cache; 54 green tests).
**Estimate:** 7–9 working days (steps 4.1–4.10).
**Status:** ✅ done 2026-12-04 (all steps; see the progress table and the result in git-backend.md).

## 1. Goal

NoGit shows **real repositories**: start-up flow, repository list, Log, Working Tree and Standard
windows, and the read side of the tool windows, all driven by view models over `AppServices`.
No write operations yet (Stage 5).

**Exit criteria**
1. `nogit` (no arguments) runs the start-up flow; `nogit /path/to/repo` opens that repository.
2. Opening this project and a large repository (GTK or Linux clone): history, branches, commit
   details, file diffs, blame and working-tree status are correct and update live (Stage 3 watcher).
3. No main-loop stall > 50 ms while scrolling the graph or switching commits
   (`NOGIT_DEBUG=perf` stall detector), first graph rows visible < 500 ms on the large repository.
4. Every screen still renders under `--render-all` / tests without a real repository, through
   the same view models over `FakeGitBackend` (demo mode). Visual baselines are refreshed screen by
   screen after inspecting the diff images.
5. View models have headless tests (no GTK) over `FakeGitBackend`; `test_window_instantiation`
   keeps passing (widget IDs stay; widget types change only where a list becomes a `Gtk.ListView`
   / `Gtk.ColumnView`, with the test updated in the same step).
6. `./ci.sh` green desktop and headless.

## Progress

| Step | Status |
|---|---|
| 4.1 Foundations | ✅ 2026-12-04 — `ViewContext` on every view (services + optional session, child windows retain the session), `Navigator.services` / demo services (`app/demo_services.vala`: FakeGitBackend, memory settings, in-memory registry seeded from the sample repositories), `Navigator.open_repository`, `RepositoryViewModel`, `Format`, `PerfMonitor` (`NOGIT_DEBUG=perf`), `RepositoryEntry.favorite`, `RepositoryRegistry.in_memory`, `SessionManager.retain` |
| 4.2 Start-up flow | ✅ 2026-12-04 — `nogit [PATH]`; welcome wizard on first run, else repository selection; settings `first-run-completed`, `main-window-style`; `WelcomeWizardViewModel`, `RepoSelectionViewModel` (groups + counts, favourites, filter, lazy summaries, open / add existing); views bound; FakeGitBackend answers per sample repository; renderer drains pending work before showing a window (lazy rows are laid out in the first frame); `repo_selection_view` baseline refreshed (disabled Clone/Init, live summaries) |
| 4.3 Log window side panels | ✅ 2026-12-04 — `RepositoriesPanelViewModel` (this repository with its live branch first, then other known repositories; activating one opens it in a new window of the same kind), `BranchesPanelViewModel` (local branches with the checked-out one first, "+3-1" / "= origin" / "gone", graph-visibility check boxes kept across refreshes; remote branches, tags, stashes for later windows), shared `ui/factories/panel_rows.vala`; repository screens built without a session get a shared demo session (`Navigator.demo_session_sync`); Log window side panels bound; the "~" mapping and "Recyclable Commits (2)" sample rows are gone (reflog view: Stage 8); `log_window` baseline refreshed |
| 4.4 Graph | ✅ 2026-12-04 — `GraphPanelViewModel` streams `git log` through `GraphLayout` into plain arrays (no object per row), ref pills ("origin = ▶ branch", remote, tag, other refs), text filter (subject / author / id), hidden branches from the branches panel leave the walk, reload on refs / HEAD keeps the selection; Log window canvas virtualised (`ui/widgets/graph_canvas.vala`: own scrollbar, wheel, click, keyboard; `Renderers.draw_graph_rows` paints visible rows from per-row edges); `Docking.detach_widget` handles `Gtk.Viewport`; demo dates use the sample reference clock and English month names (screenshots stable across days, locales, time zones). **Decision change:** a virtualised `Gtk.DrawingArea` instead of a `Gtk.ColumnView` — keeps the mockup's look and widget IDs, and the measured cost is tiny. **Measured on a generated 100 000-commit repository:** first rows 330 ms, full history 1.16 s, longest main-loop stall 9 ms, painting one screen 1.4 ms, filter 28 ms. `log_window` baseline refreshed |
| 4.5 Commit, files, changes | ✅ 2026-12-04 — `CommitDetailsViewModel` (header, full message, parents / "root commit"; loads through the cached backend, debounced 60 ms for keyboard scrolling, immediate for a window's first selection), `FilesPanelViewModel` (changed files with state, name filter, selection kept across filtering), `ChangesPanelViewModel` (whole-file diff aligned side by side, removed + added runs paired as modified, change blocks, unified text, previous / next change, ignore whitespace stored in settings); `ui/widgets/diff_panes.vala` (both panes share one scroll position, ribbons placed from the panes' real line positions, unified mode hides the right pane); Log window flow graph → details → files → diff; review comments show "No review comments" (needs a hosting integration). Merge commits diff against the first parent, root commits show every file added (real-git test). **Deferred:** syntax highlighting with GtkSourceView (the panes keep the mockup's text views and diff colouring; revisit with the blame / compare editors in 4.8). `log_window` baseline refreshed |
| 4.6 Working Tree window | ✅ 2026-12-04 — `WorkingTreeViewModel` (unstaged / staged lists from `session.status`, name filter, one selection across both lists kept across refreshes, counts → status bar "N changed files"); `ChangesPanelViewModel.show_working_file` (unstaged: index vs. working tree, staged: HEAD vs. index, untracked / conflicted: whole working file); `JournalPanelViewModel` (outgoing, incoming and shared commits against the upstream, "+N ahead · M incoming" / "up to date" / "no upstream"; journal canvas drawn from its rows); ref pills shared with the graph (`RefPills`); branches panel with collapsed "origin (N)" / "Tags (N)" rows; repositories panel without branch names. Fake backend: `git log` revisions (`A..B`, `^A`), the sample repository's incoming commit, ahead / behind counted from the sample graph (now `+5-1`: the docs/thermal-readiness merge brings two commits). Live test: edits and staging done in a terminal update the lists and diff through the watcher. **Deferred:** the directory-tree vs. flat toggle (lists are flat) and ignored-file counts ("N hidden") move to Stage 5 with the files toolbar actions. `working_tree_window` and `log_window` baselines refreshed |
| 4.7 Standard window | ✅ 2026-12-04 — `StandardWindowViewModel` (header branch pill and `+5-1`, Push badge, "Commit to:" branch, status bar "repo · HEAD id · N ahead, M behind"; mode titles use the repository name). **History:** My History branches, All Branches + Tags with commit ids, stashes, HEAD reflog (`ReflogListViewModel`), the virtualised graph with filter, commit header, changed files ("N files") and diff with `+3 ~3` stats (`ChangesPanelViewModel.stats_text`). **Local Files:** directories with changes (root shows everything, a directory shows its files and below: `WorkingTreeViewModel.directory`), unstaged / staged lists and counts, recent commits from the journal, working-file diff; Local Files badge = changed files. **Agents:** still sample sessions (agent integration is not part of the git backend). Shared UI factories extracted: `CommitPanels` (Log + History), `StatusLists` (Working Tree + Local Files), `JournalCanvas` (now holds its canvas weakly). The header pill no longer says "origin = " (that means "in sync" in the graph pills). Fake reflog messages are git-style ("commit: …"). **Deferred:** repository tabs and the graph scope dropdown stay as in the mockup (neither is scheduled in the roadmap yet: tabs need a decision on one window per repository vs. tabs, scope needs graph options). `standard_history`, `standard_local_files`, `standard_agents` baselines refreshed |
| 4.8 Tool windows (read side) | ✅ 2026-12-04 — Tool windows open for the selected file: `FileTarget` (path + commit, or the working tree) travels in `ViewContext.target`; `repo.blame`, `repo.compare`, `repo.index_editor`, `repo.scoped_log` are registered in the Log, Working Tree and Standard windows (`ToolActions`; Standard picks the file of the visible mode) and the Blame / Index Editor toolbar buttons use them; demo tool windows open the sample's `propulsion.html`. **Compare** (`CompareViewModel`, `ChangesPanelViewModel.show_target`): commit file vs. its first parent, or working tree vs. HEAD; overview stripes from change blocks (`DiffPanes.attach_overview`). **Index Editor** (`IndexEditorViewModel`): HEAD | Index | Working Tree aligned on the index lines (`merge` of the HEAD→index and index→working tree diffs), staged / unstaged ribbons and counts; edit and hunk buttons disabled until Stage 5. **Blame** (`BlameViewModel`): per-line commit, author, date, status (M = not committed); highlight by age or author; previous / next change; Blame Parent; line history by following each commit's "previous" revision at the same line (an approximation where a commit moved lines). **Scoped log**: `GraphPanelViewModel` with `scope_path` and `follow`; the CLI adds `--parents` to path-limited logs so parents are rewritten and the graph connects (the fake does the same); the commit header takes the real parents from the loaded commit; the scoped file stays selected (`FilesPanelViewModel.preferred_path`). Shared: `DiffAlign` (row alignment), fake read_blob / diff consistent per side for the sample file. **Deferred again: syntax highlighting.** Putting a `GtkSource.Buffer` with a language into the existing `Gtk.TextView`s made GTK warn "snapshot GtkScrolledWindow without a current allocation" in the Log window (fatal in the tests), even with highlighting forced synchronous; it needs real `GtkSourceView` widgets in the .ui files (cross-cutting decision below), planned for 4.10 or Stage 9. Also still sample / disabled: Conflict Solver and Investigate (Stages 7–8), Blame "Changes Since" and "View Commit", editing in Compare / Index Editor. `compare_editor`, `index_editor`, `blame_window`, `scoped_git_log` baselines refreshed |
| 4.9 Titles, status bars, performance | ✅ 2026-12-04 — `RepositoryStatusViewModel` (repository name, window titles "repo - NoGit (Log)", activity line "Ready" / "Refreshing…" / "Merge in progress" / "Refresh failed: …", head and upstream summary; `StandardWindowViewModel` extends it). Log status bar: activity, "N files" of the selected commit, "repo · N commits shown" ("N of M" while filtered); Working Tree: title and activity; Standard: "Ready · History mode" follows activity and mode, initial title set. **Performance pass** (generated repositories: 100 000 commits + 3021 branches, 20 000 files with 6000 changed, a 20 000-line file with 300 commits; numbers from a harness timing git + view model + GTK): graph first rows 384 ms, all 100 000 rows 1.3 s, longest stall 11 ms; switching commits (details + files + diff) avg 33 ms, worst 37 ms, stall 15 ms; scoped log of a 1000-commit file 1.0 s, stall 14 ms; compare of the 20 000-line file 48 ms. **Fixed:** status lists cut at 500 rows per list (`WorkingTreeViewModel.MAX_LIST_ROWS`, "N files not listed (use the filter)") and no rebuild when a refresh changes nothing (binding 6000 rows took 285 ms and every refresh stalled 296 ms; now 37 ms and 46 ms); branch lists not rebuilt when refs did not change (refresh stall 10 ms); Blame info list is a virtualised `Gtk.ListView` (20 000 ListBox rows took ~1 s) with compact row CSS, code tinting in idle chunks (re-tint stall 10 ms). **Measured, left for Stage 9** (recorded there): opening Blame on the 20 000-line file still stalls ~200 ms (~70–90 ms of it is any tool window's first frame; the rest not pinned down — `perf` is not permitted on this machine); a main window's first frames take 110–140 ms and the first window of the process ~750 ms; ~3000 local branches add ~400 ms to opening a window (branch lists are ListBoxes). Browsing stays within the 50 ms criterion. `blame_window` baseline refreshed (list rows) |
| 4.10 Baselines, docs | ✅ 2026-12-04 — All 24 screens compared with their baselines pixel by pixel; the 18 unchanged are identical, the 6 changed (Log and Standard status bars, window titles of Working Tree and Standard, `+5-1` on repository selection) inspected and refreshed. Header bars now follow the window title (`View.follow_title`; views that own their title set `owns_title`, screens on sample data keep the .ui text). README (status, suites, layers, `NOGIT_DEBUG=perf`) and git-backend.md (Stage 4 result, Stage 9 performance notes) updated; `./ci.sh` green desktop and headless |

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| How views get data | `Navigator` owns a `ViewContext` source: `services` (the app's `AppServices`) and, for repository screens, a `RepositorySession`. A view receives `context` before `configure ()` and creates its view model from it. |
| No application (tests, `--render-all`, gallery started without app) | `Navigator` creates **demo services** lazily: `AppServices` over `FakeGitBackend`, memory settings, a temporary registry seeded from `SampleRepository`, watcher disabled. Repository screens get a demo session that is loaded synchronously (nested main loop until the first refresh completes, < 50 ms with the fake backend). The real app passes its own services; `--demo` uses the same demo services in a real window. |
| Opening repository windows in the app | `Navigator.open_repository (screen_id, File path)` (async): `services.open_repository` → session → build view with that session; the window releases its session reference on close. |
| Presentation | Formatting lives in `viewmodels/format.vala` (no GTK): relative dates ("Today 14:22", "Yesterday", "3d ago"), initials, ahead/behind text, status letter/state names used by `Widgets`. Row view models (`CommitRow`, `RefRow`, `FileRow`, `RepoRow`) hold display-ready strings. |
| Lists | Small lists keep `Gtk.ListBox` with `bind_model`. Large or unbounded lists (graph, file lists of big commits, status of big trees) move to `Gtk.ListView` / `Gtk.ColumnView` with factories in `ui/factories/`. |
| Graph | `GraphPanelViewModel` streams `backend.log` into parallel arrays (commits + `GraphRow`s from `GraphLayout`); a virtualised canvas paints the visible rows (see 4.4 in Progress). |
| Text panes | Diff and blame panes become `GtkSourceView 5` (`gtksourceview_dep` is already checked at configure time) with language detection; ribbons/overview renderers are fed from hunk geometry. **Status (4.8):** ribbons and overview stripes are fed from change blocks; highlighting is not done yet — a `GtkSource.Buffer` inside the plain `Gtk.TextView`s breaks GTK's layout in the Log window, so the panes must become real `GtkSourceView` widgets first. |
| Closures | Same rule as Stage 1: views wire in static methods; view models connect method handlers to sessions and disconnect in `dispose_vm ()`. |
| Errors | View models expose `error_message`; views show it in the window's status label (banner widgets come with Stage 5). `session.refresh_failed` / `broken` are surfaced the same way. |
| Performance | `NOGIT_DEBUG=perf` enables a stall detector (16 ms timer, logs gaps > 50 ms with the last view-model action). |

## 3. Steps

| Step | Work | Done when | Est. |
|---|---|---|---|
| 4.1 | **Foundations**: `ViewContext`, `Navigator` services + demo services + demo session, `View.context`, `RepositoryViewModel` base (session signal plumbing), `Format` helpers + tests, perf stall detector, `RepositoryEntry.favorite` | builds; all existing tests and visual suite unchanged | 0.5 d |
| 4.2 | **Start-up flow**: CLI positional repository path; settings `first-run-completed`, `main-window-style`; `WelcomeWizardViewModel` (style + theme, finish → repo selection); `RepoSelectionViewModel` (groups with counts, favourites, filter, repository rows with lazily loaded branch / ahead-behind / change summary, open selected, add existing via folder dialog; clone/init insensitive until Stages 6/5); view bindings; VM tests | start-up flow works in the app; demo renders the selection screen from the seeded registry; baseline for these two screens refreshed | 1 d |
| 4.3 | **Log window, side panels**: `RepositoriesPanelViewModel` (open sessions + recent), `BranchesPanelViewModel` (local / remote / tags / stashes from `session.refs`, HEAD marker, ahead/behind) | Log window side panels show the real repository and update on branch changes | 0.75 d |
| 4.4 | **Graph**: `GraphPanelViewModel`, `CommitRow`, `GraphCell`, `Gtk.ColumnView` in the Log window (graph, subject + ref pills, author, date); filters (branch, text) | 100k-commit repository scrolls without stalls; first rows < 500 ms | 1.5 d |
| 4.5 | **Commit, files, changes**: `CommitDetailsViewModel`, `FilesPanelViewModel`, `ChangesPanelViewModel` (side-by-side / unified, ignore whitespace from settings, prev/next change), GtkSourceView panes, ribbons from hunks | selecting a commit shows details, files and diffs; merge and root commits correct | 1.25 d |
| 4.6 | **Working Tree window**: `WorkingTreeViewModel` (unstaged / staged lists from `session.status`, directory tree vs flat, counts, file diff vs index / HEAD), journal panel | live status updates; counts in status bar | 1 d |
| 4.7 | **Standard window**: `StandardWindowViewModel` with History (journal + branches + all refs), Local Files (status + diff), Agents (sample sessions, read-only) | three modes on real data | 1 d |
| 4.8 | **Tool windows (read side)**: Compare (two blobs), Blame (`BlameViewModel`: blame + line history + highlight by age / author), Scoped log (`--follow`), Index Editor (read-only three panes). Conflict Solver and Investigate keep sample data until Stages 7–8 | each opens from the Log / Working Tree window menus for the selected file | 1 d |
| 4.9 | **Titles, status bars, live badges; performance pass** on the large repository; `NOGIT_DEBUG=perf` clean | exit criteria 2–3 | 0.5 d |
| 4.10 | Visual baselines (per screen, inspected), README, git-backend.md result; `./ci.sh` desktop + headless | exit criteria 4–6 | 0.25 d |

## 4. Step 4.1 details

```vala
namespace NoGit.UI {
    public class ViewContext : GLib.Object {
        public AppServices services { get; construct; }
        public RepositorySession? session { get; construct; }   // repository screens
        public bool demo { get; construct; }
    }
    // View: `public ViewContext? context`, set by the navigator before configure ().
}
namespace NoGit.App {
    // Navigator: `services` (set by Application.startup), `demo_services ()` lazily,
    // `demo_session_sync ()`, `open_repository (screen_id, File, app) async`.
}
namespace NoGit.ViewModels {
    public abstract class RepositoryViewModel : ViewModel {
        public RepositorySession session { get; construct; }
        protected virtual void on_head_changed () {}   // + refs, status, state, stashes, config
        // connects method handlers in construct, disconnects in dispose_vm ()
    }
    public class Format { relative_date (DateTime, DateTime now); initials (string name);
                          ahead_behind (int, int); file_state (FileStatus) ... }
}
```

Demo services: `FakeGitBackend` + `SettingsService` (memory backend) + registry in a temporary
directory seeded with the six sample repositories (names, groups, favourites, paths) so the
repository selection screen keeps its look.

## 5. Step 4.2 details

- CLI: `nogit [PATH]` — a positional argument opens that repository in the main window chosen by
  `main-window-style`; errors (not a repository) print a message and exit with status 2.
- No arguments: first run (`first-run-completed` false) → Welcome wizard; otherwise →
  repository selection. (`reopen-last-repositories` is honoured in 4.9 once window state exists.)
- `WelcomeWizardViewModel`: `style` (STANDARD / LOG / WORKING_TREE, bound to the three card toggle
  buttons), `theme`; `finish` stores both and `first-run-completed = true`; the view then opens
  repository selection.
- `RepoSelectionViewModel`:
  - `groups`: "All Repositories", "Favorites", then registry groups, each with a count;
  - `repositories`: filtered `ListModel` of `RepoRow` (selected group + search text);
  - `RepoRow`: name, path, group name, favourite, and a summary loaded lazily (branch, ahead /
    behind, "clean" / "N changes" / "missing") through `backend.head` + `backend.status`, at most
    four in flight;
  - commands: `open` (selected row → `open_requested (path)`), `add_existing (path)`,
    `toggle_favorite`, `remove`; clone and init are disabled with a tooltip until Stages 6 / 5.
- View: `repo_selection_groups_list` and `repo_selection_list` bound with `bind_model`;
  `repo_selection_search` → filter; double-click / Open button → open; "Open…" uses
  `Gtk.FileDialog.select_folder`.
- Tests: `test_viewmodels` gains welcome-wizard and repository-selection cases over demo services
  (filtering, group counts, summaries, favourites persisted, open request).

## 6. Risks

| Topic | Mitigation |
|---|---|
| Visual baseline churn | Refresh per screen in the step that changes it, after looking at the diff images; never blanket-refresh. |
| Demo session needing a nested main loop | Only in the no-application path; documented; the fake backend completes in a few idle iterations. |
| `ListBox` → `ColumnView` changes break widget-type tests | Change test expectations in the same step, with a short note per change. |
| Large repositories | Streaming log, virtualised lists, perf detector; measured on a real large clone in 4.4 and 4.9. |
