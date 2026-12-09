# Stage 11.8 — Switch the window type in place

Status: **implemented** (uncommitted). Builds on the re-hosting work of Stage 11.4–11.5. CI: 72/72 suites, 5/5 packaging.

## 0. Deviations made during implementation

- **New Window shortcut is `Ctrl+Alt+N`,** not `Ctrl+Shift+N`: that is already Clone Repository.
- **Entering Standard from another type** picks the Standard screen that matches the page you left (Local Files → `standard_local_files`), so the title and the page agree. Menu requests for `standard_history` return to the page left, as the plan's carry-over rule says.
- **No rehost helper extracted.** `switch_screen` is synchronous (the session is already open), with its own rollback. `switch_repository` is unchanged.
- **Rollback takes a second session reference** before the old view releases its one, so the session cannot close during a failed load.
- **Not done:** the bare-action re-sync after a repository switch (an open review item) is still open.


## 1. Goal

Choosing another main window type (Standard, Log, Working Tree) from a main window changes
**that window** to the new type. No second window opens. Same repository, same window
position, size and taskbar entry.

Today the Window menu items (`app.open_standard`, `app.open_log`, `app.open_wt`) go through
`Application.open_or_focus_screen`. That method focuses any window that already shows the type,
**whatever its repository**, and otherwise opens a new window with `View.open_from`.

## 2. What exists already

- `View.detach` / `View.load_into` re-host a window. Menubars and toolbars sit in the window
  content, not in the header bar (the header bar only carries the title), so the three main
  `.ui` files can be swapped into one window.
- `Navigator.switch_repository` already re-hosts as a **different** type when the target is a
  bare repository (Standard or Working Tree → Log). That path is tested.
- Dock layouts are per type and are flushed on detach, so each type keeps its own layout.
- Every Window menu already lists only the **other** two types. The menu structure can stay.
- The bare-repository rule disables `open_standard` / `open_wt`. It stays as it is.

## 3. Decisions

| Topic | Decision |
|---|---|
| **Which actions switch in place** | `app.open_standard`, `app.open_log`, `app.open_wt` when the active window is a main window with a session. This covers the Window menus of all three main windows and the Working Tree toolbar "Log ▾ → Open Log Window". |
| **Started from a non-main window** (Preferences, a tool window, the start window) | Unchanged in spirit, with one fix: focus a main window of that type **for the same repository**, else open a new one. The current "any window with that screen id" match ignores the repository; it goes. |
| **Getting two main windows side by side** | New item **Window → New Window** (`app.new_window`, Ctrl+Shift+N). It opens a second main window of the current type on the current repository. Then switch its type as usual. This replaces the old side effect of the Window menu. |
| **Session** | Kept. The new view takes its own reference (`sessions.retain`) **before** the old view is detached and releases its reference. So the session never drops to zero: nothing reloads and no refresh pass is cancelled. |
| **Commit message draft** | Kept. Both Working Tree and Standard Local Files flush and read the per-session draft. A round-trip test covers WT → Standard → WT. |
| **Edited amend message** | Ask first, using the same `RepositorySwitchGuard` CONFIRM verdict ("Discard and Switch" / "Cancel"). |
| **Running write or network job** | **Blocked**, with the same guard and wording, minus "Open in New Window". The job's progress and result dialog are attached to the window's `OperationFeedback`, which detach removes. Carrying it across is possible later (§7). Implementation checks whether background auto-fetch sets `network_busy`. If it does, auto-fetch is exempt (cancel or ignore it) so that it never blocks a type switch. |
| **Modal dialog open on the window** | Refused, as in `switch_repository`. In practice the menu can't be reached then. |
| **Standard mode page** (History / Local Files / Agents) | When the window leaves Standard, it remembers the page (`nogit-standard-page` on the window). Coming back to Standard restores it. On a window's first visit to Standard, the page is History (`standard_history`). |
| **Repositories panel filter** | Carried between Log and Working Tree (both have the panel), using the existing `carried_repos_filter` / `restore_repos_filter`. Standard has no panel: going through Standard keeps the text on the window and restores it later. |
| **Graph selection, file selection, scroll** | Not kept. Each type shows its default, as a new window does. |
| **Preferred screen** | `nogit-preferred-screen` is set to the new type. A later repository switch in this window keeps the type the user picked, and the bare-repository fallback still applies. |
| **Navigator bookkeeping** | The window's `OpenWindowRecord.screen_id` is updated, so "open repo X as Log" focuses the right window. |
| **Startup default** (`main-window-style`) | Not changed by a switch. Preferences and the wizard own it. See open question Q1. |
| **Tool windows opened from the old view** | Stay open. They hold their own session reference and aren't transient for the main window (same as a repository switch). |
| **Focus** | Goes to the new view's default focus widget. |

## 4. Design

### 4.1 One re-host helper in `Navigator`

Today `switch_repository` and `restore_screen` both do: build a context, create the view,
`detach`, `load_into`, roll back on failure, and apply the carry-over. Extract this into one
private helper:

```vala
private void rehost (Gtk.Window window, string target_screen, ViewContext context,
                     Carry carry, string? rollback_screen, ViewContext? rollback_context)
        throws GLib.Error
```

`Carry` holds the mode page and the repositories filter. `switch_repository` keeps its async
open and its generation check, then calls `rehost`.

### 4.2 New `ScreenNavigator.switch_screen (window, screen_id)`

This is synchronous because the session is already open.

1. Validate the request:
   - The window shows a main screen with a session, and the target is a main screen.
   - The target is not Standard or Working Tree on a bare repository.
   - No modal transient child is open on the window.
   - If the target is the type already shown, do nothing. For Standard, a target of
     `standard_*` while Standard is shown only changes the mode page.
2. Bump `nogit-switch-generation`, so that a repository switch still opening on this window is
   superseded. Its existing `View.for_window (window) != old_view` check already catches this;
   the bump makes it explicit.
3. Work out the carry-over: remember the Standard page and the filter on the window, then pick
   the target page.
4. Build the new context: `new ViewContext (svc, session, demo, svc.sessions.retain (session))`.
5. `rehost (...)`. If it fails, rebuild the old screen with a second retained context. The
   session is still alive, so no async open is needed.
6. Update `nogit-preferred-screen` and the `OpenWindowRecord`.

### 4.3 New `RepositorySwitch.request_screen (window, screen_id)`

Lives in `ui/factories/repository_switch.vala` (or a sibling `window_type_switch.vala`).

1. Run `RepositorySwitchGuard`, with a new `for_type_switch` flag that drops the "Open in New
   Window" choice and words the message for a type change.
2. BLOCKED → inform. CONFIRM → ask. Then `nav.switch_screen`, and on error show
   `Confirm.inform`.

### 4.4 `Application`

- `open_or_focus_screen (sid)` for a main `sid`: if the active window is a main window with a
  session, call `RepositorySwitch.request_screen.begin (active, sid)` and return. Otherwise, use
  the same-repository focus rule from §3, then open.
- New `new_window` action: `Navigator.open_repository_window (current type, current repo)`,
  forced to open a new window (today `open_repository_window` focuses an existing one for the
  same repository and screen, so it needs a `force_new` flag).
- `sync_bare_window_actions` already runs on focus. Also call it after a switch, because the
  window keeps its focus and a type switch doesn't change bareness, but a repository switch in
  the same window does. This also closes the open review item "bare app actions not
  re-evaluated".

### 4.5 Menus (`ui/main_*.ui`)

- Window menu labels made consistent in all three windows: "Standard Window", "Log Window",
  "Working Tree Window" (Standard currently says "Open Log Window" / "Open Working Tree Window").
  The word "Open" suggested a new window, which is no longer what happens.
- Add a section with "New Window" (`app.new_window`) to each Window menu.
- Working Tree toolbar "Log ▾": "Open Log Window" becomes "Switch to Log". Scoped File Log stays.
- Working Tree "Query → Log..." points at `app.log_window`, an action that doesn't exist (a
  dead item). Point it at `app.open_log`, or remove it, since the Window menu has it.
- `ShortcutRegistry`: an entry for Ctrl+Shift+N, plus the `ShortcutsWindow` text.

## 5. Tests (`tests/test_repository_switching.vala`, new cases)

| Case | Asserts |
|---|---|
| `type_switch_same_window` | Log → WT → Standard → Log through `app.open_*`. Window count is unchanged, the same `Gtk.Window` instance, `screen_id` follows, and the title names the repository. |
| `type_switch_keeps_session` | The session's ref count never reaches 0 during the switch, and no reload happens (fake backend call counter unchanged for `open`). |
| `type_switch_old_view_finalized` | A weak ref on the old view is cleared; 20 switches leave no extra handlers or controllers (reuse the 11.4 counter helper). |
| `type_switch_standard_page_round_trip` | Standard (Local Files) → Log → Standard shows Local Files. |
| `type_switch_filter_round_trip` | Log filter "core" → WT shows "core"; Log → Standard → Log keeps it. |
| `type_switch_draft_round_trip` | A WT commit message, then Standard Local Files shows it, then back. |
| `type_switch_amend_confirm` | An edited amend message asks first; Cancel keeps WT, Discard switches. |
| `type_switch_blocked_by_job` | A delayed fake push blocks it; the window keeps its type. |
| `type_switch_rollback` | `test_fail_next_load` restores the old type in the same window, with the session alive. |
| `type_switch_then_repo_switch` | Switch to WT, then switch repository: the window stays WT (preferred screen). Bare target → Log, then back → WT. |
| `type_switch_bare_disabled` | On a bare repository `open_standard` / `open_wt` are disabled and do nothing. |
| `new_window_opens_second` | `app.new_window` gives two windows on one repository and one session with ref count 2. |
| `open_from_tool_window_focuses_same_repo` | With Log A and Log B open, "Log Window" from a tool window of B focuses B, not A. |
| `type_switch_superseded_repo_switch` | A slow repository switch followed by a type switch: the type switch wins and the late open is released. |

Visual baselines are unaffected (no layout change), apart from re-checking the menus if the
labels are in a baseline.

## 6. Steps

| Step | Content | Estimate |
|---|---|---|
| 11.8.1 | Extract `rehost`; `switch_screen` in `ScreenNavigator`/`Navigator`; carry-over of page and filter; bookkeeping. Tests: same window, session kept, finalize, rollback | 0.5 d |
| 11.8.2 | `RepositorySwitch.request_screen`, guard flag, `Application.open_or_focus_screen` rewrite, same-repository focus fix. Tests: guard cases, tool-window focus, superseded switch | 0.5 d |
| 11.8.3 | `app.new_window` + `force_new`, menu labels, WT toolbar and dead Query item, shortcut and `ShortcutsWindow` entry, POT. Tests: new window, bare | 0.25 d |
| 11.8.4 | README "Setup and switching", smoke-test steps, architecture note, `./ci.sh --headless` | 0.25 d |

## 7. Later (not in this step)

- Carrying a running job's progress and result dialog across a type switch, which would remove
  the BLOCKED case. This needs `OperationFeedback` to re-attach to an in-flight operation.
- Carrying the selected commit between Log and Standard History (both show the graph).

## 8. Open questions

- **Q1.** Should switching the type also become the startup default (`main-window-style`)?
  Recommendation: **no**, Preferences owns it. The alternative is "remember the last used
  type", which would make the Preferences setting a moving target.
- **Q2.** Is **Window → New Window** wanted, or is "switch only" enough? Recommendation: add it,
  otherwise Log and Working Tree can no longer be open side by side on one repository.
