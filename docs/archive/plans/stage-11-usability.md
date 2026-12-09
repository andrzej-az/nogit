# Stage 11 — Usability: setup once, startup, switching repositories in place: implementation plan

**Date:** 2026-12-09
**Parent plan:** none. [git-backend.md](../../git-backend.md) ends at Stage 10. This stage comes
from using the 0.9.0 build day to day.

**Starts from:**

- Stage 10, committed as `6f5ebe0`.
- Stage 9, [Submodules](stage-9-submodules.md): implemented and reviewed ("ready to mark done"),
  but still uncommitted in the working tree.
- **Commit Stage 9 before step 11.1.** This stage edits several Stage 9 files:
  - `repositories_panel_vm.vala`, `panel_rows.vala`, `submodule_sync_banner_vm.vala`;
  - `navigator.vala`, `settings_service.vala`, the gschema, `prefs_*`, `po/`.

What already exists (checked in the code on 2026-12-09):

- **Startup** (`Application.activate`, `src/app/application.vala`):
  - a path on the command line opens in the `main-window-style` window;
  - `--screen` opens that screen;
  - otherwise `first-run-completed` picks the welcome wizard or repository selection.
- **The welcome wizard comes back.** `WelcomeWizardViewModel.finish ()` sets
  `first-run-completed`, the window style, the theme and the git path. Only three things call it:
  Next on step 2 (when no identity step is needed), Finish, and Skip. Closing the wizard (its
  close button, Escape, Alt+F4) never calls it: the app quits with `first-run-completed` still
  false, and the next start shows the wizard again.
  - **Evidence on the dev machine:** dconf `/dev/nogit/NoGit/` holds `investigate-ignore-ws=true`,
    so settings do persist. But `first-run-completed` is `false` and every other key is at its
    default, so no wizard run ever completed.
- **Settings silently fall back to memory.** `SettingsService` looks for the schema in
  `NOGIT_SCHEMA_DIR`, then in the default source (`GSETTINGS_SCHEMA_DIR`, `XDG_DATA_DIRS`). If it
  finds neither, it logs a `GLib.message` and keeps every setting in memory. That happens when:
  - `build/src/app/nogit` is started directly, without `./nogit`, which sets `GSETTINGS_SCHEMA_DIR`;
  - NoGit is installed under a prefix that isn't in `XDG_DATA_DIRS`.

  Then nothing is saved, the wizard included. Also, `shutdown ()` never calls
  `GLib.Settings.sync ()`.
- **Two dead settings:**
  - `show-welcome` is the Preferences check "Show welcome dialog when no repository is open".
    Startup never reads it.
  - `reopen-last-repositories` is never read anywhere outside `test_settings`.
- **Preferences** already edits the theme, the main window style, the git path and the global
  identity, so the wizard's choices can already be changed there. What's missing is a way to run
  the wizard again.
- **Select Repository** (`repo_selection_view.ui`, `RepoSelectionView`, `RepoSelectionViewModel`):
  - **Static mockup leftovers.** No code uses these; only `test_window_instantiation.vala:545-547`
    checks that the tab widgets exist.
    - the tab strip `repo_sel_tab_odyssey` / `repo_sel_tab_features` / `repo_sel_tab_add`;
    - the hint "Click a repository to open in Standard Window";
    - the footer "6 repositories · 3 favorites (*) · 3 groups" and "Ready".
  - **Live:** the group sidebar, the repository list, the search entry, Open / Clone / Init, the
    error banner, and Repository → Add Group….
  - **Menu items with no action, so always disabled:**
    - View → "Favorites Only" (`view.filter_favorites`) and "Group by Project" (`view.group_project`);
    - Help → "NoGit Manual" (`app.manual`);
    - Repository → "Open..." (`app.repo_open`).
  - `app.repo_open` is also the Repository → Open... item in all three main windows, and
    `ShortcutRegistry` assigns it Ctrl+O. **So no main window can get back to repository
    selection.**
  - Opening a repository builds its main window through `Navigator.open_repository_window`
    (which focuses an existing window for the same repository and screen), then closes the
    selection window.
- **Repositories panel** (Log and Working Tree windows; `RepositoriesPanelViewModel`,
  `PanelRows.bind_repositories`):
  - **Activating a row opens a new window:** `activate_row` → `open_requested` →
    `PanelRows.connect_open_repository` → a new window of the same kind. Activating the current
    row does nothing.
  - **Current row:** `sg-repo-current`, accent-coloured text only. The current row is also
    selected by default, and the accent text disappears on the accent selection colour. In the
    user's screenshot, "smartgit" (current and selected) looks like any selected row.
  - **Dirty rows** are bold (`sg-repo-dirty`, weight 700; Stage 9 decision).
- **Standard window** (the default style) has no Repositories panel. Its tab strip
  (`standard_repo_tab_odyssey` / `_features` / `_add`) is another static mockup that no code uses.
- **Window lifecycle** (`View`, `src/ui/views/view.vala`):
  - `View.load` builds the window from the `.ui` file and runs `configure ()`. `View.release`
    runs on close: `cleanup ()` (disposes the view models), action groups removed, auto-fetch
    `window_closed`, `context.release ()`.
  - `ViewContext.session` is construct-only. Each main view builds about 10 view models over it,
    and installs actions with the session captured (`BranchActions.install`,
    `RemoteActions.install`, …).
  - **Window-level attachments:**
    - `close_request` handlers: `DockWorkspace.connect_close_flush`, and the mode flush in
      `StandardWindowView`;
    - "win" actions (`DockWorkspace.register_panel_action`);
    - a `Gtk.ShortcutController` (`ShortcutRegistry.install_window_shortcuts`);
    - window data keys: `nogit-op-banner`, `nogit-cg-offer-banner`, and `OperationFeedback`.
  - Header bars hold only a title label that follows the window title (`View.follow_title`).
- **Sessions** (`SessionManager`): reference-counted. A session closes 5 s after its last release,
  which cancels in-flight refreshes. Tool windows get their own reference (`ViewContext.for_child`)
  and are not transient for the main window. `RepositoryOperations.busy` / `network_busy` say a
  write or network job is running.
- **Commit messages:**
  - Drafts are saved per `repo_key` (`commit-drafts`), debounced, and flushed by
    `CommitBoxViewModel.dispose_vm`.
  - Edits to an amend message are never saved.
- **Dock layouts** are one file per window type (`Docking.resolve_layout_path`), not per
  repository.
- **Submodule sync banner:** "Ignore" is kept in `SubmoduleSyncBannerViewModel` (`ignored_keys`,
  `ignored_uninit_paths`), so it's per window and lost when the view model goes away.
- **`Navigator.open_windows`** records `(canon_path, screen_id)` for each window. Focus-existing
  uses these records.

**Estimate:** 6.5–7 working days (steps 11.1–11.7).

## 1. Goal

- **Setup runs once.** The first-run wizard appears once. Finishing it, skipping it or closing it
  all count, and its choices are saved. Preferences can change every choice and can run the
  wizard again.
- **Startup goes straight to work.** The Select Repository window gets a "Show on startup"
  checkbox:
  - **Unchecked:** NoGit opens the last used repository directly. Select Repository appears only
    if that repository is unavailable (missing, moved, not a repository, unreadable), and then
    says why.
  - **Checked:** Select Repository always appears.
- **Select Repository is honest.** No fake tabs, no fake footer, and no dead menu items. From any
  main window, Repository → Open… (Ctrl+O) brings it back.
- **Switching repositories happens in the same window.** Choosing another repository from the
  Repositories panel, from Select Repository opened from a main window, or from the Standard
  window's new repository button turns the current window into that repository's window. It keeps
  the window's size, place, layout and mode. Ctrl+activate and "Open in New Window" keep the old
  behaviour.
- **The current repository is easy to see** in the Repositories panel, selected or not, and it
  can be told apart from "has uncommitted changes".

**Not in this stage:**

- Repository tabs (several repositories in one window, as in the old mockup strip).
- Restoring several windows at startup (what `reopen-last-repositories` hinted at). Only the last
  used repository opens.
- Per-repository dock layouts.
- Moving open tool windows to the new repository.
- `app.manual` (Help → NoGit Manual), still disabled in every window. That's a follow-up (§9).

**Exit criteria**

1. **Setup once.**
   - After the wizard is finished, skipped, or closed by its close button, the next start never
     shows it. A headless test covers each of these paths.
   - Starting `build/src/app/nogit` directly, without `./nogit`, finds the build-tree schema and
     keeps settings across runs.
   - When no schema is found at all, NoGit logs a warning and shows a notice in Select Repository.
     It never fails silently.
   - Preferences has "Run Setup Again…".
2. **Startup.**
   - With "Show on startup" checked, Select Repository always appears.
   - With it unchecked:
     - the last used repository opens in the `main-window-style` window, and no Select
       Repository window is ever mapped;
     - if that repository can't be opened, Select Repository appears with its error banner
       naming the repository and the reason;
     - an open that takes longer than 1 s shows Select Repository with "Opening smartgit…" and
       Cancel.
3. **Select Repository.**
   - No tab strip, no static footer text, no disabled View menu items.
   - The footer shows live counts and the "Show on startup" checkbox.
   - Repository → Open… and Ctrl+O work in all three main windows and in Select Repository.
4. **In-place switch, for every entry point** (Log and Working Tree Repositories panels, Select
   Repository opened from a main window, the Standard window's repository button):
   - the same `Gtk.Window` instance now shows the new repository: title, panels, banners, status
     bar;
   - `Application.get_windows ()` doesn't grow;
   - the old view and builder are finalized;
   - the old session is released (closed after the grace period unless another window or tool
     uses it);
   - 20 switches in a row leave the window's controllers, "win" actions and signal handlers at
     the same counts, with no GLib criticals.
5. **State rules.** Each row of §3 has a test: commit draft round trip, amend confirmation, busy
   job block, tool windows staying on the old repository, dock layout kept, Standard mode kept,
   sync-banner "Ignore" kept, bare-repository fallback and return, `Navigator` record updated.
6. **Old behaviour on demand.** Ctrl+Enter, Ctrl+double-click and "Open in New Window" in the
   panel, plus "Open in New Window" in Select Repository and the Standard repository button,
   open (or focus) a separate window as today.
7. **Current row.**
   - It is visibly distinct when selected and when not.
   - It can be told apart from a dirty row, and a current dirty row shows both.
   - It has an accessible description.
   - Its baselines are inspected.
8. **Fast.**
   - From the moment the new session is open to the first frame of the switched window: at most
     150 ms on the demo repository (a second window takes 85 ms today, Stage 10.4).
   - No main-loop stall over 50 ms during the switch.
   - A start that opens the last repository stays within Stage 10's first-window budget
     (≤ 450 ms plus the repository open).
9. **CI and manual.** `./ci.sh --headless --keep` and the desktop run are green, and the manual
   checklist (§7) is run once and recorded in §8.

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| **When setup counts as done** | Leaving the wizard by any route marks it done: Finish, Skip, Next with no identity step, or closing the window. Closing saves the style, theme and git path currently shown in the wizard (the defaults if untouched), then sets `first-run-completed`. It never writes the global git identity: that still needs Finish and its confirmation. A git check that fails on step 1 doesn't block it either. Select Repository's environment banner (Stage 10, R1/R2) already reports git problems, with "Open Preferences…". |
| **Running the wizard again** | Preferences → User Interface gets "Run Setup Again…". It opens the wizard in REVISIT mode: same steps, but finishing only closes the wizard, without opening Select Repository. Preferences keeps an isolated draft, so the button is disabled while that draft has unapplied changes (tooltip "Apply or cancel your changes first"). Clicking it closes Preferences, then opens the wizard. `first-run-completed` stays true throughout. |
| **Finding the schema** | Lookup order: (1) explicit directory, (2) `NOGIT_SCHEMA_DIR`, (3) the default source, (4) new `BuildConfig.SCHEMA_DIR` (`<prefix>/<datadir>/glib-2.0/schemas`, installed builds), (5) new `BuildConfig.BUILD_SCHEMA_DIR` (`<build>/data`), used only if that folder exists. (4) and (5) fix starting the binary directly and installs outside `XDG_DATA_DIRS`. |
| **The in-memory fallback** | `GLib.warning` instead of `message`. A new `SettingsService.fallback_reason` names the folders it tried. Select Repository shows an info banner while it is set: "Settings can't be saved: the GSettings schema dev.nogit.NoGit wasn't found. Start NoGit with ./nogit or install it." In fallback mode the wizard is still shown once per process, so a second activation of the same process doesn't show it again. |
| **Flushing on exit** | `Application.shutdown` calls `settings.sync ()`, a new wrapper for `GLib.Settings.sync ()`, after `services.shutdown ()` and before `base.shutdown ()`. |
| **Startup settings** | **New key:** `show-repo-selection-on-startup` (b, default `true`), so an upgraded install behaves as today until the user unchecks it. **Removed keys:** `show-welcome` and `reopen-last-repositories`. Both are unused; their dconf leftovers are ignored. The Preferences check "Show welcome dialog when no repository is open" becomes "Show repository selection on startup", bound to the new key. The Select Repository checkbox writes the key immediately. Preferences reads it when it opens and writes it on Apply, like its other fields. |
| **The startup decision** | A pure function in the view-model layer, `StartupPlan.decide (StartupInputs) → StartupDecision`. **Inputs:** explicit screen, command-line path, `first_run_completed`, `show_repo_selection_on_startup`, and the last used registry entry (or null). **Outcomes:** `SCREEN (id)`, `OPEN_PATH (path)`, `WIZARD`, `REPO_SELECTION`, `OPEN_LAST (path)`. `Application.activate` only carries out the decision. The `HANDLES_OPEN` rule from Stage 10.4 is unchanged: a second activation while windows exist presents the active one. |
| **The last used repository** | `RepositoryRegistry.last_used ()` returns the entry with the newest `last_opened` (`recent (1)`). `AppServices.open_repository` already calls `touch_opened` on every open, so an in-place switch makes the new repository the last used one. If it's a submodule, the submodule opens. |
| **Is it available?** | NoGit simply tries to open it, the same way as any other open. There is no separate pre-check, which could disagree with the real open. A stale registry `missing` flag doesn't stop the attempt. On failure, Select Repository opens and calls `open_failed (path, error)`, so the existing banner gives the reason and Initialize… / Choose Another. The registry entry is marked missing when the folder is gone. |
| **Slow opens** | NoGit attempts the open without showing a window. If it hasn't finished after 1 s, Select Repository is shown in an "Opening ‹name›…" state: a spinner in the list header, the target row highlighted, and a Cancel button that cancels the open. Success closes it; failure turns it into the error banner. |
| **Which window opens at startup** | `main-window-style`, with the existing bare-repository rule (Standard or Working Tree → Log). |
| **How a window switches** | **Re-host, not rebind.** The `Gtk.Window` stays. The old `View` is detached and a new `View` for the new session is loaded into the same window. **Why not rebind view models:** the session is construct-only on about 12 view models and about 10 action installers, so rebinding each one is a large, error-prone change. **Why not replace the window:** under Wayland a new window can't be put where the old one was, and replacing it flickers and changes the taskbar entry. **Re-hosting reuses the exact code a fresh window runs,** so it can't drift from it. |
| **What a re-host does** | **Detach:** flush pending dock-layout saves; `cleanup ()`; remove the window's NoGit attachments (`WindowAttachments`, below); auto-fetch `window_closed`; `context.release ()`. **Load into the window:** build the new builder; move the new root's child into the existing window; keep the existing header bar (GTK may ignore `set_titlebar` on a mapped window, and our header bars only show the window title, which the new view sets); destroy the temporary root; then the usual `configure ()`, accelerators and accessibility defaults. `connect_release` is wired once per window, guarded by a data flag. |
| **`WindowAttachments`** | A per-window record of everything a view attaches to the window itself: signal handler ids on the window, controllers, "win" action names, data keys. `clear ()` removes them all. Every helper that attaches to a window registers through it: `DockWorkspace` (close flush, panel actions), `StandardWindowView`'s mode flush, `ShortcutRegistry.install_window_shortcuts`, `OperationBanner` / `CommitGraphOfferBanner` data, `OperationFeedback`. An audit grep (§5.4) finds the rest. |
| **Which screen the window shows** | The window remembers the screen it was opened as (`nogit-preferred-screen`). Switching to a bare repository re-hosts as `log_window` (the existing rule). Switching back to a repository with a work tree re-hosts as the preferred screen again. |
| **Navigator bookkeeping** | `ScreenNavigator` gets `switch_repository (window, file, request)`. `Navigator` updates the window's `OpenWindowRecord.canon_path` and `screen_id`. Otherwise a later "open the old repository" would focus a window that now shows something else. |
| **Same window or a new one** | **Same window:** plain activation (double-click or Enter) in the Repositories panel; Open or double-click in Select Repository opened from a main window; a row of the Standard repository button. **New window:** Ctrl+Enter or Ctrl+double-click on a panel row; "Open in New Window" in the panel context menu, in Select Repository's row context menu, and as a per-row button in the Standard repository popover. A new window goes through `open_repository_window` as today, which focuses an existing window for the same repository and screen. **Already open elsewhere:** a plain switch still switches this window; two windows on one repository share the session. Submodule rows follow the same rules ("Open Submodule" / "Open Submodule in New Window"). |
| **Current row in the Repositories panel** | **Current row:** a 3 px accent bar at the start of the row (`box-shadow: inset 3px 0 @sg_accent_border`; `@sg_text_primary` when the row is selected, so it shows on the selection colour), plus font weight 800. The name uses the normal text colour; the accent text colour is dropped, since it vanished on the selected row. **Dirty rows:** keep Stage 9's weight 700, and gain a "●" dot after the name in `@sg_status_ahead` with the tooltip "Uncommitted changes". The dot is the cue that doesn't rely on weight. **Combinations:** a current dirty row has the bar, weight 800 and the dot; clean rows that aren't current stay at weight 400. **Accessibility:** a description assembled from the flags, such as "Current repository, uncommitted changes" or "Missing", is set with `Gtk.Accessible.update_property (DESCRIPTION)`. **Selection:** after a switch the selection moves to the new current row. |
| **Standard window** | The static tab strip is replaced by one repository button (`standard_repo_switcher_btn`, a `Gtk.MenuButton`). Its label is the current repository's name and branch. Its popover lists up to 10 recent repositories (`registry.recent`, excluding the current one), each with an "Open in New Window" icon button, plus "Open Repository…" (`app.repo_open`). Without it, users of the default window style could switch only through Ctrl+O. |
| **`app.repo_open` (Ctrl+O)** | **From a main window:** opens Select Repository, modal and transient for that window, with `origin_window` set. Choosing a repository switches the origin window, then closes the dialog. **From Select Repository, or with no window:** the folder chooser, the same as the Open Repository… button. |

## 3. What happens to the old repository's state on a switch

| State | Rule | How |
|---|---|---|
| **Write or network job running** on the old session (`operations.busy` / `network_busy`) | **Blocked.** A dialog says "‹repo› is still running ‹operation title›. Wait for it to finish, or open ‹target› in a new window." with the buttons "Open in New Window" and "Cancel". | `RepositorySwitchGuard`. The job's progress, result dialog (`OperationFeedback`) and credential prompts stay with this window. |
| **Read jobs** (refresh passes, summaries) | Cancelled when the session closes. If the user switches back within the 5 s grace period, the same session is reused and nothing reloads. | Existing `SessionManager` behaviour. |
| **Merge, rebase or cherry-pick in progress** | Nothing special. It's repository state on disk; the operation banner shows again when the repository is opened. | Existing `OperationBanner`. |
| **Commit message** (embedded commit box, Working Tree and Standard Local Files) | The draft is flushed and comes back when the repository is opened again in any window. | `CommitBoxViewModel.dispose_vm` (existing flush), plus a round-trip test. |
| **Amend mode with an edited message** | **Confirm first:** "Discard the edited amend message?" with "Discard and Switch" and "Cancel". Amend edits are never saved as drafts, today included. | `RepositorySwitchGuard` reads `CommitBoxViewModel.amend` together with a new `amend_message_dirty`. |
| **Modal dialogs** (Commit, Push, Pull, Merge, …) | **Can't coexist** with a switch: a modal dialog blocks input to its parent window. `switch_repository` also refuses while the window has a modal transient child, as a guard for future callers. | Check `Gtk.Window.list_toplevels ()` for a modal transient of this window. |
| **Tool windows** (Compare, Blame, Investigate, Index Editor, Scoped Log, Conflict Solver, Repository Settings, Stage) | **Stay open on the old repository.** They hold their own session reference and aren't transient for the main window. Unsaved Compare or Conflict Solver edits are unaffected. Their titles must name the repository: the step 11.5 audit adds "‹repo›" where it's missing. | Existing `ViewContext.for_child`. |
| **Agent sessions** (Standard → Agents mode) | Keep running: `AgentService` is app-wide. The Agents mode then shows the new repository's sessions. The quit guard ("Stop N running agent sessions?") is unchanged. | Existing. |
| **Dock layout** | **Kept.** Pending saves are flushed before detaching. The new view loads the same per-type layout file, so panel placement, sizes and visibility don't change. | `DockWorkspace.flush_save` during detach. |
| **Standard window mode** (History / Local Files / Agents) | Kept. | Carry-over (§5.5). |
| **Repositories panel** | The filter text is kept. Expansion state is already saved; the new current repository is expanded. | Carry-over. |
| **Window title** | Set by the new view (`RepositoryStatusViewModel.title_for`). The kept header bar follows it. | Existing. |
| **Submodule sync banner** | Built by the new view for the new session. **"Ignore" moves onto the session** (`RepositorySession.submodule_banner_ignores`). It then survives switching away and back while the session lives, and is shared by every window on that repository: two windows on one repository no longer disagree. | Moved out of `SubmoduleSyncBannerViewModel`. |
| **Graph position and selected commit** | **Not kept.** They belong to the old repository. Switching back shows HEAD, as a new window does. | — |
| **Keyboard focus** | After a switch started from the panel, focus goes to the new current row. Otherwise it goes to the window's default focus. | Carry-over. |
| **Auto-fetch** | `window_closed` for the old session and `window_opened` for the new one. | Existing calls in detach / load. |

## 4. Steps

| Step | Content | Done when | Estimate |
|---|---|---|---|
| 11.1 | **Setup once, settings that persist:** wizard dismissal, REVISIT mode, "Run Setup Again…", schema lookup (4)/(5), loud fallback and its notice, `sync ()` on shutdown, the settings key changes | exit criterion 1; unit, view-model and headless wizard tests | 1 d |
| 11.2 | **Startup:** `StartupPlan`, `last_used ()`, opening the last repository, the 1 s "Opening…" state with Cancel, failure into the banner, the "Show on startup" checkbox and its Preferences mirror | exit criterion 2 | 1 d |
| 11.3 | **Select Repository cleanup:** remove the tab strip and the dead View items, live footer and hint, wire `app.repo_open` / Ctrl+O everywhere, `origin_window` | exit criterion 3; widget specs and baseline updated | 0.5 d |
| 11.4 | **Re-hosting foundation:** `WindowAttachments` and the audit port, `View.detach` / `View.load_into`, `ScreenNavigator.switch_repository`, `Navigator` bookkeeping, preferred screen | 20-switch leak test green, with no behaviour change yet | 1.5 d |
| 11.5 | **Switch flow:** `RepositorySwitchGuard`, `RepositorySwitch.request`, carry-over, session-scoped sync-banner ignores, tool-window titles, perf phase | every row of §3 has a passing test; perf target | 1 d |
| 11.6 | **Entry points and visuals:** panel activation modes, Ctrl and context menu, current-row and dirty-dot treatment, accessibility description; Select Repository from a main window; the Standard repository button | exit criteria 4, 6, 7 | 1 d |
| 11.7 | **Integration, baselines, docs, manual checklist:** the `repository_switching` suite, baselines, `ShortcutsWindow` entry, POT, README, architecture and smoke-test docs | exit criteria 8, 9 | 0.75 d |

**Order:**

- 11.1, then 11.2: they share the settings change.
- 11.3 can go in parallel with 11.1 and 11.2, but its `origin_window` path needs 11.4's
  `switch_repository` before it can be finished.
- 11.4, then 11.5, then 11.6.
- 11.7 last.

## 5. Step details

### 5.1 Setup once, settings that persist (11.1)

- **`WelcomeWizardViewModel`** (`src/viewmodels/setup/welcome_wizard_vm.vala`):
  - `mode` (FIRST_RUN / REVISIT), a construct property.
  - `dismiss ()`: the same writes as `finish ()` except the identity. Idempotent.
  - `completed` (bool), set by `finish` and `dismiss`.
  - `finished` keeps its signature. The view decides what happens next from `mode`.
- **`WelcomeWizardView`** (`src/ui/views/setup/welcome_wizard_view.vala`):
  - A `close_request` handler calls `vm.dismiss ()` unless `vm.completed` is set. Register it
    through `WindowAttachments` once 11.4 lands; until then connect it statically, as the other
    handlers are.
  - `continue_to_repository_selection` runs only in FIRST_RUN. In REVISIT, `finished` just
    closes the window.
  - The screen needs a way to receive the mode: either `ViewContext.wizard_mode` or a second
    screen id `welcome_wizard_revisit` in `ScreenRegistry`. **Prefer the screen id:** no
    `ViewContext` growth, and the gallery and `--screen` can show it.
- **`SettingsService`** (`src/services/settings/settings_service.vala`):
  - Lookup order (4)/(5) from §2, through a testable `static string[] schema_search_dirs (string?
    explicit)`.
  - `fallback_reason` (string?).
  - `warning` instead of `message`.
  - `public void sync ()`.
  - Remove `show_welcome` and `reopen_last_repositories`; add `show_repo_selection_on_startup`
    and its binding.
- **`src/core/build_config.vala.in`, `src/core/meson.build`:**
  - `SCHEMA_DIR` = `prefix / datadir / 'glib-2.0' / 'schemas'`.
  - `BUILD_SCHEMA_DIR` = `meson.project_build_root () / 'data'`.
  - Release builds keep `BUILD_SCHEMA_DIR`, but it's only used when the folder exists. The
    `install_layout` test asserts that an installed binary finds `SCHEMA_DIR` first.
- **`data/dev.nogit.NoGit.gschema.xml`:** add `show-repo-selection-on-startup`; remove
  `show-welcome` and `reopen-last-repositories`.
- **`Application`** (`src/app/application.vala`):
  - `shutdown` calls `services.settings.sync ()`.
  - A new app action `app.setup` builds `welcome_wizard_revisit`, presented on its own.
- **Preferences** (`prefs_vm.vala`, `prefs_view.vala`, `ui/prefs_window.ui`):
  - `prefs_show_welcome_check` becomes `prefs_show_repo_selection_check`, "Show repository
    selection on startup".
  - New `prefs_run_setup_btn`, "Run Setup Again…": `sensitive` is bound to `!has_unapplied_changes`
    (add that property if the view model doesn't have it). Clicking it closes Preferences and
    activates `app.setup`.
  - Low-level table rows: drop `show-welcome`, add `show-repo-selection-on-startup`; update the
    reset switch.
- **The fallback notice in Select Repository:** a second `ErrorBannerBox` style, info rather than
  warning, shown while `services.settings.using_fallback`. It has "Copy Details", which copies
  `fallback_reason`, and Dismiss.
- **Tests:**
  - **`test_settings.vala`:**
    - `/settings/schema_search_dirs_order`;
    - `/settings/build_schema_dir_used_when_env_unset` (spawn-free: call
      `schema_search_dirs (null)` with `NOGIT_SCHEMA_DIR` and `GSETTINGS_SCHEMA_DIR` unset);
    - `/settings/show_repo_selection_default_and_roundtrip`;
    - `/settings/removed_keys_absent` (`SettingsSchema.has_key` is false for both);
    - `/settings/fallback_reason_set`.
    - Update the existing `reopen_last_repositories` / `show_welcome` assertions (lines 30, 60,
      88, 108, 122).
  - **`test_viewmodels.vala`:**
    - `/viewmodels/welcome_wizard/dismiss_persists_and_completes` (style and theme saved,
      identity not written, `first_run_completed` true);
    - `/viewmodels/welcome_wizard/dismiss_after_finish_is_noop`;
    - `/viewmodels/prefs/run_setup_disabled_with_unapplied_changes`;
    - `/viewmodels/prefs/show_repo_selection_apply`.
  - **`test_window_instantiation.vala`:**
    - `startup/wizard_close_button_completes`: build the wizard, pick Log, `close ()`. The setting
      is saved, and a second `Application.activate` path (exercised through `StartupPlan` + build)
      lands on `repo_selection_view`.
    - `startup/wizard_revisit_does_not_open_selection`.
    - Widget specs for the new Preferences ids.

### 5.2 Startup (11.2)

- **New `src/viewmodels/setup/startup_plan.vala`:** `StartupInputs`, `StartupDecision` (kind +
  path) and `StartupPlan.decide`. No I/O.
- **`RepositoryRegistry.last_used ()`** (`src/services/registry/repository_registry.vala`).
- **`Application.activate`:**
  - Build the inputs, then switch on the decision.
  - **`OPEN_LAST`:** `open_last_repository.begin (path, timing)`:
    - `hold ()`;
    - start `Navigator.open_repository_window` with a `Cancellable`;
    - start a 1 s timer that builds Select Repository and calls
      `view_model.begin_opening (path, cancellable)`.
  - **On success:** cancel the timer, close the selection window if it was shown, present the main
    window.
  - **On failure:** show the selection window (building it if needed) and call
    `open_failed (path, error)`. Reuse `show_open_failure`; it already finds or builds the window.
  - **On Cancel:** the open's `IOError.CANCELLED` is swallowed and the selection window stays as
    it is.
  - The `StartupProfiler` timing follows whichever window is presented first.
- **`RepoSelectionViewModel`:**
  - `show_on_startup` (bound bidirectionally to the settings key);
  - `opening_path` (string?), plus `begin_opening`, `end_opening` and a `cancel_opening` command;
  - `footer_text` and `open_hint` (11.3).
- **`repo_selection_view.ui`** footer:
  - `repo_sel_show_on_startup_check` "Show on startup", right-aligned in the status bar;
  - `repo_sel_opening_box` (spinner + label + `repo_sel_cancel_opening_btn`) in the list header,
    hidden by default.
- **Tests:**
  - `test_viewmodels.vala`:
    - `/viewmodels/startup_plan/table`: about 10 rows covering each input combination, including
      an explicit screen and a CLI path winning over everything, and `first_run_completed=false`
      winning over "show on startup";
    - `/viewmodels/repo_selection/show_on_startup_writes_setting`;
    - `/viewmodels/repo_selection/opening_state_and_cancel`.
  - `test_registry.vala`: `/registry/last_used_newest_and_empty`.
  - New suite `test_repository_switching.vala` (11.7 registers it, but these cases land here):
    - `startup/skip_selection_opens_last`: demo services, registry with `/demo/features-odyssey`
      most recent, `show=false`, run the activate path. The only window is
      `main-window-style`'s, for that repository, and no `repo_selection_view` was ever built
      (navigator build counter).
    - `startup/last_missing_shows_selection_with_banner`: a real temp repository, deleted after
      registration. Select Repository appears, the error banner is visible and names the path,
      and the registry entry is `missing`.
    - `startup/slow_open_shows_opening_state`: a `FakeGitBackend` open delay (add
      `FakeGitBackend.open_delay_ms` if there is none) of 2 s. After 1 s the selection window
      shows `repo_sel_opening_box`. Cancel → the box is hidden, no main window, the selection
      window is still open.
    - `startup/show_on_startup_checked_always_shows_selection`.

### 5.3 Select Repository cleanup (11.3)

- **`ui/repo_selection_view.ui`:**
  - Delete the `sg-repo-tabs` box and its three toggle buttons.
  - Delete the "Favorites Only" and "Group by Project" menu items. Favourites already have their
    own group in the sidebar.
  - Hint label gets id `repo_sel_open_hint_label`.
  - Footer count label gets id `repo_sel_footer_counts_label`; delete "Ready".
  - The sample rows inside the `.ui` file are replaced at runtime by `bind_model`, so leave them.
- **`RepoSelectionViewModel`:**
  - **`footer_text`** uses ngettext pieces: "%u repositories", "%u favourites", "%u groups",
    joined with " · ". It's recomputed when the registry changes.
  - **`open_hint`**:
    - "Double-click to open in the ‹Standard / Log / Working Tree› window", from
      `main_window_style`;
    - when opened from a main window: "Double-click to open in this window · Ctrl+double-click
      for a new window".
- **`RepoSelectionView`:**
  - `origin_window` (a `WeakWindowRef`, set by `app.repo_open`). In `connect_open_requested`,
    when `origin_window` is set and alive, call `RepositorySwitch.request (origin, path,
    SAME_WINDOW)` (11.5), then close self. Otherwise behave as today.
  - The row context menu gets "Open in New Window".
  - Ctrl+activate on a row also opens a new window: modifier tracking as in §5.6.
- **`Application`:** add `app.repo_open`.
  - If the active window's view is a main window (Standard, Log or Working Tree): build
    `repo_selection_view`, set `origin_window`, make it modal and transient for that window, and
    present it. If one is already open for that origin, present that one instead.
  - If the active window is Select Repository, or there's no window: run its folder chooser
    (expose `RepoSelectionView.prompt_open_folder` as public static, or call it through the
    view).
- **Tests:**
  - `test_window_instantiation.vala`:
    - remove the `repo_sel_tab_*` specs (545–547);
    - add `repo_sel_show_on_startup_check`, `repo_sel_footer_counts_label` and
      `repo_sel_open_hint_label`;
    - assert there's no `sg-repo-tabs` descendant, the footer text matches the demo registry,
      and the View menu has no items without actions. Walk the menu model and check every
      `action` attribute resolves on the window.
  - `test_repository_switching.vala`: `repo_open/ctrl_o_in_each_main_window` (the action is
    enabled; activating it gives a modal Select Repository transient for the window).
  - Baseline: `repo_selection_view.png` re-recorded and inspected.

### 5.4 Re-hosting foundation (11.4)

- **New `src/ui/views/window_attachments.vala`:**
  - `WindowAttachments.of (Gtk.Window)` is stored as window data, created on first use.
  - Methods: `connect_handler (GLib.Object, ulong)`, `add_controller (Gtk.EventController)`,
    `add_win_action (string)`, `set_data_key (string)`, `clear ()`.
  - Read-only counters for tests: `handler_count`, `controller_count`, `action_count`.
- **Port to `WindowAttachments`:**
  - `DockWorkspace.connect_close_flush` and `register_panel_action` (`src/ui/docking.vala`);
  - the `close_request` mode flush in `StandardWindowView` (`standard_window_view.vala:520`);
  - `ShortcutRegistry.install_window_shortcuts` (`shortcut_registry.vala:326`);
  - `OperationBanner` and `CommitGraphOfferBanner` window data (`operation_banner.vala:423, 496`);
  - `OperationFeedback.attach` / `detach_from`;
  - the wizard's new close handler.
- **Audit**, recording the result in §8:

  ```bash
  grep -rnE 'window\.(close_request|notify|add_controller|add_action|set_data|insert_action_group)|win\.(close_request|add_controller|add_action|set_data)' src/ui
  ```

  Every hit in code reachable from a main view's `configure ()` is either ported or listed as
  safe with the reason (for example, it is on a widget inside the content, which is replaced
  anyway).
- **`View`** (`src/ui/views/view.vala`):
  - Split `release (w)` into `detach (w)` (everything except `w.set_data (WINDOW_KEY, null)`
    ordering) plus the final unset. **Detach order:**
    1. flush the dock saves of `workspace` / `mode_workspaces`;
    2. `cleanup ()`;
    3. `OperationFeedback.detach_from`;
    4. `WindowAttachments.of (w).clear ()`;
    5. remove the "dialog", "repo" and "view" groups;
    6. auto-fetch `window_closed`;
    7. `context.release ()`.
  - **`load_into (Gtk.Window existing, string screen_id, ScreenSpec spec)`:**
    1. load the builder and its temporary root;
    2. `existing.set_child (null)`, then move the temporary root's child into `existing`;
    3. destroy the temporary root, together with its header bar;
    4. `existing.set_data (WINDOW_KEY, this)`;
    5. insert the action groups;
    6. `configure ()`;
    7. auto-fetch `window_opened`;
    8. menu accelerators, window shortcuts (registered through `WindowAttachments`), accessibility
       defaults.
  - **`follow_title`** runs only on the first load. On a re-host, set the title once and the
    existing binding carries it.
  - **`connect_release`** is guarded by a `nogit-release-wired` data flag.
  - **Carry-over virtuals:** `protected virtual RehostCarryOver? capture_carry_over ()` and
    `protected virtual void apply_carry_over (RehostCarryOver)`. `RehostCarryOver` is a small
    object: `mode_page`, `repos_filter`, `focus_current_repo_row`.
- **`ScreenNavigator`:** add `async void switch_repository (Gtk.Window window, GLib.File
  repository, SwitchRequest request) throws GLib.Error`. `SwitchRequest` carries `focus_panel_row`
  and is reserved for later fields.
- **`Navigator`** (`src/app/navigator.vala`), `switch_repository`:
  1. The view for `window` must be a main screen; otherwise throw `INVALID_ARGUMENT`.
  2. If the canonical target path is the current repository's, return.
  3. Refuse if the window has a modal transient child.
  4. `session = yield svc.open_repository (file)`. On error, throw: the window is untouched.
  5. Choose the effective screen: the preferred screen, or `log_window` for a bare repository.
  6. Capture the carry-over.
  7. `View.detach (window)`.
  8. `ScreenRegistry.create_view (screen)`; set its `navigator` and its context
     (`ViewContext (svc, session, demo_mode, true)`); `load_into (window, …)`.
     - **If this throws:** release the new context, and rebuild the old screen for the old
       repository. The old session's reference is gone, so re-acquire it through
       `open_repository`, which reuses the session within the grace period. Then rethrow. This
       is the only failure path after the detach; it gets a test with a scripted builder failure.
  9. `apply_carry_over`.
  10. Update the `OpenWindowRecord`.
  11. Profiler phase `rehost`.
- **Preferred screen:** set in `open_repository_window` / `build` on the first load as
  `nogit-preferred-screen` window data.
- **Tests** (`test_repository_switching.vala`, `test_main_windows_docking.vala`):
  - `rehost/log_window_same_instance`;
  - `rehost/old_view_and_builder_finalized` (weak refs are null after a drain);
  - `rehost/session_refcount_released` (the old session's refs drop by one; with
    `release_grace_ms = 0` the session is `closed`);
  - `rehost/attachments_stable_over_20_switches` (counters equal after switches 1 and 20; run
    with `G_DEBUG=fatal-criticals`);
  - `rehost/navigator_record_updated` (`open_repository_window (old repo, log)` builds a new
    window; for the new repository it returns this window);
  - `rehost/bare_falls_back_and_returns`;
  - `rehost/load_failure_restores_old` (a test hook that makes `configure` throw once);
  - `docking/rehost_keeps_layout` (hide a panel and change a ratio, switch, then compare
    `DockLayoutState` before and after; the layout file is written exactly once, by the flush).

### 5.5 Switch flow (11.5)

- **New `src/viewmodels/main/repository_switch_guard.vala`:**
  - `RepositorySwitchGuard.check (RepositorySession current, CommitBoxViewModel? box) →
    SwitchVerdict`.
  - `SwitchVerdict.kind`: OK / CONFIRM / BLOCKED, plus `title`, `message` and `operation_title`.
  - Reads `operations.busy`, `network_busy`, the current job title, and `box.amend &&
    box.amend_message_dirty`.
  - Add `amend_message_dirty` to `CommitBoxViewModel`: the text differs from the HEAD message
    it was prefilled with.
- **New `src/ui/factories/repository_switch.vala`:**
  - `RepositorySwitch.request (Gtk.Window win, string path, OpenMode mode, bool from_panel =
    false)` is the single entry point for the panel, Select Repository and the Standard button.
  - **NEW_WINDOW:** `nav.open_repository_window (…)` and `present ()`, as today.
  - **SAME_WINDOW:** run the guard.
    - BLOCKED → `Confirm.choose` with "Open in New Window" / "Cancel".
    - CONFIRM → `Confirm.ask`.
    - OK → `yield nav.switch_repository`.
  - **Errors:** `ErrorPresenter.describe (err, ErrorContext.REPO_OPEN)`, shown through the
    window's `OperationFeedback.show_custom_error`. The panel's `refresh_summaries ()` then marks
    a missing row.
- **Session-scoped sync-banner ignores:**
  - `RepositorySession.submodule_banner_ignores`: a small object holding both sets.
  - `SubmoduleSyncBannerViewModel` reads and writes it instead of its private fields. The
    cleanup of stale uninitialised paths moves with it.
- **Carry-over:**
  - `StandardWindowView`: the visible `main_mode_stack` page.
  - `LogWindowView` / `WorkingTreeView`: the `*_repos_filter` text, and
    `focus_current_repo_row` when `from_panel` is set.
- **Tool-window titles:** check every tool screen's title for the repository name (Compare,
  Blame, Investigate, Index Editor, Scoped Log, Conflict Solver, Repository Settings, Stage).
  Add " — ‹repo›" where it's missing; Repository Settings and Stage already have it.
- **Tests** (`test_repository_switching.vala`, `test_viewmodels.vala`):
  - `/viewmodels/switch_guard/{idle_ok,busy_blocked,network_blocked,amend_dirty_confirm,amend_clean_ok}`;
  - `/viewmodels/sync_banner/ignore_survives_vm_rebuild`;
  - `switch/working_tree_draft_roundtrip` (type a message, switch, switch back: the text is
    restored);
  - `switch/amend_dirty_confirm_cancel_keeps_repo` (`Confirm` test hook answers Cancel: same
    repository, text intact);
  - `switch/busy_operation_blocks_offers_new_window` (scripted long fake push; the hook picks
    "Open in New Window": 2 windows, the original still on the old repository);
  - `switch/tool_window_stays_on_old_repo` (open Blame, switch: Blame is open, its context
    session is the old session, its title names the old repository; closing it closes the old
    session after the grace period);
  - `switch/standard_mode_preserved`;
  - `switch/filter_text_preserved`;
  - `switch/missing_target_leaves_window` (activate a row whose folder was deleted: same
    repository, error shown, row `missing` after the refresh);
  - `switch/perf` (`PerfMonitor`: `rehost` phase ≤ 150 ms, max stall ≤ 50 ms on the demo
    repository; same headless tolerance as Stage 10's window tests).

### 5.6 Entry points and visuals (11.6)

- **`RepositoriesPanelViewModel`:**
  - **Activation:**
    - `enum OpenMode { SAME_WINDOW, NEW_WINDOW }` (in viewmodels; reused by the UI);
    - `activate_row (RepoTreeRow? row, OpenMode mode = SAME_WINDOW)`;
    - the signals `switch_requested (string path)` and `open_in_new_window_requested (string
      path)` replace `open_requested`.
    - The current row with SAME_WINDOW is still a no-op. Missing or uninitialised rows stay
      no-ops.
  - **`RepoTreeRow.accessible_description`:** computed from `is_current`, `bold`, `missing`,
    `uninitialised` and `out_of_sync`. Example strings: "Current repository", "Uncommitted
    changes", "Missing", "Not initialised", "Submodules out of date"; joined with ", ".
- **`PanelRows`** (`src/ui/factories/panel_rows.vala`):
  - **`connect_open_repository`** routes `switch_requested` to `RepositorySwitch.request (…,
    SAME_WINDOW, true)` and `open_in_new_window_requested` to NEW_WINDOW.
  - **Ctrl detection:** `Gtk.ListView::activate` carries no modifiers. Add a capture-phase
    `GestureClick` and an `EventControllerKey` on the list that record whether Ctrl was held for
    the event that triggered activation. The activate handler reads and clears that flag, and
    picks NEW_WINDOW when Ctrl was held.
  - **Context menu:**
    - repository rows: "Open" (SAME) and "Open in New Window" (accel hint Ctrl+Enter), both hidden
      on the current row;
    - submodule rows: "Open Submodule" and "Open Submodule in New Window";
    - new action `repopanel.open_row_new_window`.
  - **`update_visuals`:**
    - `sg-repo-current-row` on the row box when `is_current`;
    - `sg-repo-current` on the name;
    - a new `dirty_dot` label ("●", `sg-repo-dirty-dot`, tooltip "Uncommitted changes"), visible
      when `bold`;
    - `Gtk.Accessible.update_property (DESCRIPTION, row.accessible_description)` on the row
      widget.
- **`styles/nogit-dark.css`:**

  ```css
  .sg-repo-current { font-weight: 800; }            /* was: color: @sg_accent_border */
  .sg-repo-current-row { box-shadow: inset 3px 0 @sg_accent_border; }
  row:selected .sg-repo-current-row { box-shadow: inset 3px 0 @sg_text_primary; }
  .sg-repo-dirty-dot { color: @sg_status_ahead; font-size: 0.8em; }
  ```

  `.sg-repo-dirty` stays at weight 700. When both classes apply, 800 wins: `.sg-repo-current`
  comes later in the file, at the same specificity. Remove `.sg-repo-tabs` and `.sg-repo-tab`
  once nothing uses them (after the Standard change below).
- **Standard window:**
  - **`ui/main_standard_window.ui`:** replace `standard_repo_tabs` (its three children included)
    with `standard_repo_switcher_btn`, a `GtkMenuButton` with a label child
    `standard_repo_switcher_label`.
  - **New `src/viewmodels/main/repository_switcher_vm.vala`:**
    - `RepositorySwitcherViewModel (AppServices, RepositorySession)`;
    - `label`: "‹name› · ‹branch›" (updated on HEAD changes);
    - `recent` (a `ListStore` of `RecentRepoItem { name, path, missing }`, rebuilt on registry
      changes, excluding the current repository).
  - **`StandardWindowView`:** build the popover (a list of rows: name, muted path, and a trailing
    "Open in New Window" icon button with a tooltip and accessible label; then a separator and
    "Open Repository…" → `app.repo_open`). A row click → `RepositorySwitch.request (SAME)`; the
    icon → NEW_WINDOW. Missing rows are shown greyed with "(missing)" and aren't activatable.
- **Tests:**
  - `test_viewmodels.vala`: update `/viewmodels/repositories_panel/*` (lines 144 and 231–237)
    to the new signals; add `activate_modes`, `accessible_description_combinations` and
    `/viewmodels/repository_switcher/recent_excludes_current_and_tracks_head`.
  - `test_repository_switching.vala`:
    - `switch/panel_activate_same_window` (Log and Working Tree);
    - `switch/panel_ctrl_enter_new_window` (synthesise Ctrl+Return through the key controller
      path: 2 windows);
    - `switch/panel_menu_open_in_new_window`;
    - `switch/selection_follows_current`;
    - `switch/repo_selection_from_main_window_switches_origin`;
    - `switch/standard_switcher_same_and_new_window`.
  - `test_accessibility.vala`: `repos_panel/current_and_dirty_descriptions`, and the dirty dot
    has a tooltip.
  - `test_window_instantiation.vala`: Standard widget specs; `standard_repo_tab_*` absent.

### 5.7 Integration, baselines, docs, manual checklist (11.7)

- **`tests/meson.build`:** register `repository_switching` (suite `integration`, timeout 180, the
  same env as `window_instantiation`: `GSETTINGS_BACKEND=memory`, the schema dir, and
  `NOGIT_LAYOUT_DIR` pointing at a temp dir).
- **Baselines** (`tests/baseline/`, re-recorded and inspected):
  - `repo_selection_view.png`;
  - `prefs_window.png` (new check, Run Setup Again…);
  - `welcome_wizard.png` (unchanged unless the REVISIT title differs);
  - `log_window.png` and `working_tree_window.png` (the Repositories panel with a current row,
    and a dirty row thanks to a demo fixture tweak);
  - `standard_history.png`, `standard_local_files.png` and `standard_agents.png` (repository
    button instead of the tab strip);
  - new `repos_panel_current_dirty.png`: the panel alone, with current+selected, current+dirty
    and dirty rows. Add it to `test_visual_baseline.vala`.
- **`ShortcutRegistry`:** add an entry for Ctrl+Return "Open in New Window" in the repositories
  panel scope, so `ShortcutsWindow` lists it and the conflict check covers it.
- **i18n:** new strings in `po/nogit.pot` (regenerate; the `pot_currency` test); add the new
  files to `po/POTFILES.in`.
- **Docs:**
  - `README.md`: first-run, Show on startup, switching in place, Ctrl+Enter, Ctrl+O.
  - `docs/architecture.md`: the re-host lifecycle, `WindowAttachments`, and the rule that
    window-level attachments must register with it.
  - `docs/smoke-test.md`: the §7 steps.
  - §8 here.
- **Layering test:** `RepositorySwitch` (ui) reaches the app layer only through `ScreenNavigator`;
  `StartupPlan` and the guard live in viewmodels. `test_layering` stays green.

## 6. Risks

| Risk | Mitigation |
|---|---|
| A view attaches something to the window that re-hosting doesn't remove: handlers fire for a dead view, or actions point at the old session | `WindowAttachments`, the §5.4 audit grep recorded in §8, the 20-switch counter test under `fatal-criticals`, and the "old view finalized" weak-ref test. New window-level hooks must go through `WindowAttachments` (documented in `architecture.md`). |
| GTK ignores or mangles `set_titlebar` on a mapped window | Re-hosting never swaps the header bar. Header bars only show the window title. |
| Re-host fails halfway, leaving an empty window | The new session is opened before anything is torn down. A load failure rebuilds the old screen from the still-cached session (grace period), with a test. |
| A switch drops work in progress | The guard blocks while write or network jobs run, and asks first about an edited amend message. Drafts flush on dispose. Tool windows with unsaved edits are separate windows that keep their session. |
| Startup opens a repository on a slow or hung mount | The 1 s "Opening…" state with Cancel; the open's cancellable reaches the backend. |
| Users relied on the panel opening new windows | Ctrl+Enter, Ctrl+double-click and "Open in New Window" everywhere; the README and `ShortcutsWindow` say so. |
| Weight 800 vs 700 is hard to tell apart on some fonts | Weight isn't the only cue: the accent bar marks the current row, the dot marks dirty rows, and the accessible description states both. |
| Removing GSettings keys breaks an older NoGit sharing the same dconf | Older builds keep their own compiled schema and read their defaults. Leftover dconf values are harmless. No migration is needed: both keys were never read. |
| The build-tree schema directory gets baked into release binaries | It's used only if the folder exists, after the installed directory; `install_layout` asserts the order. |

## 7. Manual checklist (run once, record in §8)

1. With a fresh dconf path (`dconf reset -f /dev/nogit/`), start `./nogit` and close the wizard
   with the window's close button. Start again: Select Repository appears, not the wizard.
2. Start `build/src/app/nogit` directly, with no environment variables. Change the theme, quit
   and start again: the theme is kept and no fallback notice appears.
3. Uncheck "Show on startup", open `smartgit`, quit, and start: the `smartgit` main window
   appears with no Select Repository flash. Rename the folder and start: Select Repository
   appears, with the banner naming the old path.
4. In the Log window, activate `optima-poultry` in the Repositories panel: the same window
   switches, its title and panels change, and the current row has the bar and weight. Ctrl+Enter
   on `optima-platform-github` opens a second window.
5. Start a push in one repository and try to switch: the block dialog appears, and "Open in New
   Window" works.
6. Type a commit message in Working Tree, switch away and back: the message is there.
7. Open Blame on a file, then switch: Blame stays open on the original repository.
8. In the Standard window, use the repository button to switch: the mode (Local Files) and the
   layout are kept. Ctrl+O opens Select Repository over the window, and choosing a repository
   switches it.
9. Run Preferences → Run Setup Again…, pick another window style, finish: Select Repository does
   not open, and the next repository open uses the new style.
10. On Wayland (GNOME) and on X11: switching doesn't move or resize the window, or change its
    stacking.

## 8. Progress

| Step | Status | Notes |
|---|---|---|
| 11.1 Setup once, settings that persist | Done, except the notice | Done: dismiss on close (`WelcomeWizardViewModel.dismiss`), tested headless (`wizard_close_button_completes`, plus the revisit screen), `welcome_wizard_revisit` + `app.setup` + Preferences "Run Setup Again…", schema lookup incl. build tree (only when no env dir is set), `fallback_reason`, `GLib.message` on fallback, `sync ()` on shutdown, `show-repo-selection-on-startup` (old keys removed). Not done: the fallback notice in Select Repository, moved to the recovery step in §9 (built-in schema). Run Setup Again does not close Preferences first and checks for unapplied changes on click, not with a disabled button. |
| 11.2 Startup | Done | `StartupPlan.decide` (table test); `Application.open_last_repository`; start-up decisions tested through the real `Application.activate` (`startup_decisions`: wizard, selection with show-on-startup, last repository opened directly); "Show on startup" checkbox; the "Opening <name>…" state after 1 s with spinner and Cancel (`selection_opening_hint_and_tool_titles` covers the window part). Not done: a headless test for the missing last repository. The demo backend opens any path, so that case is in the smoke test (§27) and needs the real git backend. |
| 11.3 Select Repository cleanup | Done | Tabs, View submenu with dead items and "Ready" removed; live footer counts; `app.repo_open` (Ctrl+O). From a main window Select Repository switches that window (11.6). Row menu "Open" / "Open in New Window" (`ContextMenu.attach_to_listbox`); Ctrl+double-click or Ctrl+Return opens a new window; the hint line is dynamic ("Double-click to open in this window · Ctrl+double-click for a new window", or the window style name). `NoGit Manual` item still disabled (§9). |
| 11.4 Re-hosting foundation | Done | `WindowAttachments` (`src/ui/views/window_attachments.vala`) with handler, controller, action and data tracking; `View.detach` (release now delegates to it) and `View.load_into`; `ScreenNavigator.switch_repository` in `Navigator` (opens the new session first, rolls back to the old repository on load failure, refuses while a modal child is open, preferred screen kept in `nogit-preferred-screen`). Audit (`grep` of `window.close_request`, `notify`, `add_controller`, `add_action`, `set_data`, `insert_action_group` in `src/ui` and `src/app`): ported dock close flush and dock panel/reset actions (`docking.vala`), Standard mode flush (`standard_window_view.vala`), shortcut controller (`shortcut_registry.vala`), operation banner data (`operation_banner.vala`), repositories panel focus refresh (`panel_rows.vala`), wizard dismiss. Not ported, because they are dialogs or not reachable from a main view: `confirm.vala`, `editor_helpers.vala` `bind_dirty_close` (tool windows), `operation_feedback` (already cleared by `detach_from`), dialog views, `context_menu.vala`, `agent_pane_binder.vala`, `commit_dialog_view.vala`. Tests: `tests/test_repository_switching.vala` (suite `repository_switching`): same window and new repository, same-repository no-op, refused with a modal dialog, 20 switches with unchanged attachment counts and the first old view finalized; passes with `G_DEBUG=fatal-criticals`. Not done yet: the dock layout and carry-over checks of §5.4, and the rollback test with a scripted load failure. |
| 11.5 Switch flow | Partly done | Done: `RepositorySwitchGuard` (pure, `src/viewmodels/main/repository_switch_guard.vala`, table test), `RepositorySwitch.request` (`src/ui/factories/repository_switch.vala`, the single entry point: blocked → "Open in New Window" / Cancel; amend edits → confirm; errors shown), `CommitBoxViewModel.amend_message_dirty` (measured against the HEAD prefill), `View.has_unsaved_edits` (Working Tree), session-scoped sync-banner ignores (`RepositorySession.banner_ignores`), carry-over of the Standard mode page and the Log / Working Tree repository filter. Tests: `entry_point_carry_over_and_amend_guard`, `entry_point_new_window`, switch guard table. Tool-window titles now name the tool, file and repository ("Compare — propulsion.html — features-odyssey"), set in `Navigator.build` (scoped log keeps its own title). Not done: an integration test with a real running job (the guard is covered by the unit table); a test that two windows on one repository share the banner ignores. |
| 11.6 Entry points and visuals | Partly done | Done: `RepoOpenMode` and the `switch_requested` / `open_in_new_window_requested` signals replace `open_requested` in the panel view model; `RepoTreeRow.accessible_description`; panel activation through `RepositorySwitch.request` (Ctrl+click, Ctrl+Return via capture-phase gesture and key controller, "Open in New Window" and "Open Submodule in New Window" in the context menu); current row = accent bar and weight 800, dirty rows get a "●" dot and the description; `.sg-repo-*` CSS; Select Repository opened from a main window switches that window (the selection window is transient, not modal, because a modal child blocks the switch); Standard window repository button (`RepositorySwitcherViewModel`, `RepoSwitcher` popover with recent repositories, "Open in New Window" icon, "Open Repository…"); the Standard tab strip is gone. Tests: `test_viewmodels` (open modes, descriptions, switcher recent list and labels), `test_repository_switching` (`panel_and_switcher`, `select_repository_switches_origin`); the three Standard baselines re-recorded after inspection. Not done: Select Repository row context menu "Open in New Window" and its Ctrl+double-click (§5.3 of the plan); the `repos_panel_current_dirty.png` baseline (the current-row styling is not visible in the existing Log or Working Tree baselines, so it is not checked by a screenshot); the Select Repository origin switch is not covered by a test with a real Ctrl+click. |
| 11.7 Integration, baselines, docs, manual checklist | Done | `repository_switching` suite: 12 cases (switching, same-repository no-op, modal refusal, 20 switches with no residue, carry-over and amend guard, new window, panel and switcher, origin switch, selection opening/hint/tool titles, wizard close, start-up decisions). Baselines re-recorded after inspection: `log_window`, `working_tree_window`, `compare_editor`, `index_editor`, `blame_window`, `investigate`, `repo_selection_view`, the three Standard screens, `prefs_window`. The separate `repos_panel_current_dirty.png` was not added: the Log and Working Tree baselines show the panel. Ctrl+Return is listed in the shortcuts window (scope `repo_panel`, not installed as a window shortcut). Layering, i18n and pot checks pass. Docs: README (setup and switching), `architecture.md` (re-hosting and `WindowAttachments`), `smoke-test.md` steps 26–31. `./ci.sh --headless --keep`: passed, 74/74 suites and 5/5 packaging checks. Added later: rollback after a scripted load failure (`Navigator.test_fail_next_load`), dock layout kept across a switch, commit draft round trip, a running job blocking a switch (fake `stash_push` delay), banner ignores shared per session, and a loose timing check (under 2 s, not the 150 ms target, which needs release hardware). Still not done: the missing-last-repository start-up case (needs the real git backend; smoke test §27). |

## 9. Follow-ups (not in this stage)

- `app.manual` (Help → NoGit Manual) has no action in any window: wire it to the docs or remove
  it.
- Repository tabs (several repositories per window). The re-host machinery from 11.4 is the
  building block.
- Restoring every open window at startup, not just the last repository.
- **Settings schema built in, and a startup recovery step.** Today, if the GSettings schema
  `dev.nogit.NoGit` isn't found, every setting lives in memory and is lost on quit (see
  §5.1 and the fallback notice). Planned:
  - Ship the compiled schema inside the binary (a GResource), and at startup extract it to the
    user data directory and load it from there, so `./nogit`, a direct run and an installed
    build all find it.
  - A recovery step on startup: if extraction or loading fails, show a notice in Select
    Repository that names the cause and the fix, and offer to retry. Settings stay in memory
    only in that case, and the notice says so.
  - A headless test that starts with an empty schema path and checks that the built-in schema
    is used.
