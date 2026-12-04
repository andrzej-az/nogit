# Stage 4 — ViewModels + read-only screens: implementation plan

**Date:** 2026-12-03
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 4
**Starts from:** Stage 3 (services: sessions, watcher, jobs, registry, settings, cache; 54 green tests).
**Estimate:** 7–9 working days (steps 4.1–4.10).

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
| 4.5–4.10 | pending |

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| How views get data | `Navigator` owns a `ViewContext` source: `services` (the app's `AppServices`) and, for repository screens, a `RepositorySession`. A view receives `context` before `configure ()` and creates its view model from it. |
| No application (tests, `--render-all`, gallery started without app) | `Navigator` creates **demo services** lazily: `AppServices` over `FakeGitBackend`, memory settings, a temporary registry seeded from `SampleRepository`, watcher disabled. Repository screens get a demo session that is loaded synchronously (nested main loop until the first refresh completes, < 50 ms with the fake backend). The real app passes its own services; `--demo` uses the same demo services in a real window. |
| Opening repository windows in the app | `Navigator.open_repository (screen_id, File path)` (async): `services.open_repository` → session → build view with that session; the window releases its session reference on close. |
| Presentation | Formatting lives in `viewmodels/format.vala` (no GTK): relative dates ("Today 14:22", "Yesterday", "3d ago"), initials, ahead/behind text, status letter/state names used by `Widgets`. Row view models (`CommitRow`, `RefRow`, `FileRow`, `RepoRow`) hold display-ready strings. |
| Lists | Small lists keep `Gtk.ListBox` with `bind_model`. Large or unbounded lists (graph, file lists of big commits, status of big trees) move to `Gtk.ListView` / `Gtk.ColumnView` with factories in `ui/factories/`. |
| Graph | `GraphPanelViewModel` streams `backend.log` into parallel arrays (commits + `GraphRow`s from `GraphLayout`); a virtualised canvas paints the visible rows (see 4.4 in Progress). |
| Text panes | Diff and blame panes become `GtkSourceView 5` (`gtksourceview_dep` is already checked at configure time) with language detection; ribbons/overview renderers are fed from hunk geometry. |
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
