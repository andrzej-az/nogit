# Review — Stage 11: Usability (setup once, startup, switching repositories in place)

**Date:** 2026-12-09
**Plan:** [stage-11-usability.md](stage-11-usability.md)
**Scope:** the uncommitted tree on top of `4c9bb80` (Stage 9, committed). Everything in the diff
belongs to this stage: 58 files (51 modified, 7 new), about 1 900 lines added.

## Fix status (2026-12-09, after the fixes)

Findings 1–9 are fixed, each with a test; see the per-finding notes below. `./ci.sh --headless --keep`
passes (74/74 suites, 5/5 packaging checks).

| # | Finding | Status | Evidence |
|---|---|---|---|
| 1 | Close during a switch leaks the session | Fixed | `Navigator.switch_repository` checks, after the open, that the window still shows the same view; otherwise it releases the session. `close_during_slow_switch_releases_session`. |
| 2 | Two switches in flight | Fixed | Per-window generation (`nogit-switch-generation`); the latest call wins. `latest_switch_wins`. |
| 3 | Run Setup Again undone by Preferences | Fixed | The draft is discarded and Preferences closes before the wizard opens (asking first if there are changes). `has_unapplied_changes` now includes the window style. |
| 4 | Revisit wizard saves on close | Fixed | Closing the revisit wizard does not dismiss (saves nothing). `wizard_close_button_completes` checks it. |
| 5 | Invalid Git path saved on dismiss | Fixed | `save_choices` saves the path only when `git_valid`. `dismiss_skips_invalid_git`. |
| 6 | Standard window amend guard | Fixed | `StandardWindowView.has_unsaved_edits`. `standard_amend_guard`. |
| 7 | "Double-click" but single click opens | Fixed | `activate-on-single-click` is `false` on the Select Repository list. (Not covered by a headless test: synthetic double-clicks aren't reliable here.) |
| 8 | "Open in New Window" on the current row | Fixed | The panel hides the item on the current row, and `activate_row` ignores it there. Test updated. |
| 9 | Installed schema shadows the build schema | Fixed | Lookup order: explicit, `NOGIT_SCHEMA_DIR`, default source, installed folder, build tree. `NOGIT_INSTALLED_SCHEMA_DIR` overrides the installed folder (packagers and tests). `default_source_before_installed_dir` uses a decoy schema. |

Nits fixed: the release flag is set on first load; the doc comment for `open_last_repository` is in
place; translator comments added for the tool title and "Opening %s…"; the hint assertion is strict;
the Select Repository window closes only after a successful switch.

Not fixed (still open): the Ctrl+click and Ctrl+Return paths are still untested through real key or
click events; the footer group count includes the pseudo groups; Ctrl+O from a main window opens a
new selection window each time; the start-up window isn't tracked as a window of its repository;
the bare-repository app actions aren't re-evaluated on focus change; switch errors use the raw
message; focus after a switch lands on the first button.

## Verdict

**Not ready to mark done (before the fixes).** The core idea holds up. Re-hosting a window instead of rebinding view
models or replacing the window is the right call, and the main path is solid:
- old views and builders are finalized;
- 20 switches leave no residue;
- dock layouts, drafts, carry-over and the rollback path work;
- CI is green.

One must-fix and seven should-fix findings remain:
- **The must-fix (1):** the switch is not safe against what can happen while it waits for the new
  repository to open. Closing the window during that wait leaks a session into a dead window.
- **Overlapping switches (2):** two quick clicks can land on the wrong repository.
- **The setup wizard's revisit path (3–5)** has three small correctness gaps.
- **Two UI texts or menu items (7, 8)** don't do what they say.
- **The schema lookup (9)** contradicts the plan's order in a way that can load a stale installed
  schema.

All of them are small, local fixes. None needs a design change.

## Test run

| Run | Result |
|---|---|
| `./ci.sh --headless --keep` (2026-12-09, after the missing tests were added) | **74/74**, plus 5/5 packaging and i18n. "CI passed". `repository_switching` 17 cases, about 14 s. |
| `test-repository-switching` with `G_DEBUG=fatal-warnings`, 3 runs | All 17 cases pass every run. One earlier run hit a GDK frame-clock critical in case 1; the helper now waits for the window to map. |
| Probes P1–P5 (temporary cases in a copy of `test_repository_switching.vala`, removed afterwards) | Results below. |

**Probes:**

| # | Probe | Result |
|---|---|---|
| P1 | Start a switch with a 400 ms fake `open` delay, close the window at once. Grace period set to 0. | The switch completes without error and loads a view into the closed window. **The target session stays open.** (finding 1) |
| P2 | Two switches in flight on one window: to B (slow, 300 ms open), then back to A. | The window ends on **B**; the later click (A) is lost. (finding 2) |
| P3 | Panel "Open in New Window" on the **current** row of a Log window opened through the navigator. | Window count stays at 1: nothing happens. (finding 8) |
| P4 | `repo_selection_list.get_activate_on_single_click ()` | `true`: one click opens, but the new hint says "Double-click". (finding 7) |
| P5 | Keyboard focus right after a switch | Lands on a `GtkToggleButton` (the first focusable widget), not the Repositories panel row the plan asked for. (nit) |

**Not checked:**
- the §7 manual checklist (`smoke-test.md` steps 26–31);
- Wayland window placement during a switch;
- the missing-last-repository start-up case. The demo backend opens any path, so that case needs
  the real git backend.

## Must fix

### 1. Closing a window while its switch is still opening leaks a session into a dead window

`Navigator.switch_repository` (`src/app/navigator.vala:256`) does three things in order:
1. captures `old_view`;
2. yields on `svc.open_repository (repository)`;
3. afterwards, calls `View.detach (window)` and `load_into` without checking that the window
   still shows `old_view`.

When the window is closed during the yield, the close already ran `release` → `detach`. The
switch then:
- loads a new view (with its own session reference, watcher registration and auto-fetch
  `window_opened`) into a window that has been destroyed and will never emit `close_request`
  again;
- never releases the new context.

P1 confirms it: after the window closed, the target repository's session is still open with the
grace period at 0. The window is gone from the user's view, but its watcher and auto-fetch
registration live on until NoGit quits.

A slow open is enough to hit this: a large repository, a network mount, or a first open that runs
the git version check.

**Fix:** right after the `yield`, check that the switch is still wanted. If not, release the new
session and return:

```vala
var session = yield svc.open_repository (repository);
if (View.for_window (window) != old_view || window_closed (window)) {
    svc.sessions.release (session);
    return;     // the window was closed or switched meanwhile
}
```

`window_closed` can be a data flag set by `connect_release`'s destroy handler, or
`!window.get_realized () && window.get_application () == null`. Add P1 as a test.

## Should fix

### 2. Two switches in flight on one window can land on the wrong repository

Same spot as finding 1. If the user activates B and then A before B has opened, the A call finds
A already open and its `session == old_session` check makes it a no-op. Then the B call
completes. The window shows B (P2).

The same race also lets the second call read `carried_mode_page ()` from a view that the first
call already detached.

**Fix:** a per-window switch generation:
- increment a counter stored on the window at the start of `switch_repository`;
- after the yield, bail out (releasing the session) unless it is still the latest.

This combines with finding 1's check. The most recent click wins.

### 3. "Run Setup Again" with Preferences still open silently reverts the wizard's choice

The button opens the wizard while Preferences stays open with its draft. If the user picks
another window style in the wizard and then presses OK or Apply in Preferences, `apply_async`
writes the draft back unconditionally (`prefs_vm.vala:561`,
`s.main_window_style = main_window_index …`). That undoes the wizard's choice.

In addition, `has_unapplied_changes ()` (`prefs_vm.vala:610`) only compares theme, the startup
checkbox and the git path. A changed window style in the draft is not noticed.

**Fix (as the plan said):** "Run Setup Again…" discards the Preferences draft and closes
Preferences before opening the wizard. If there are unapplied changes, it asks first. Then
`has_unapplied_changes` no longer needs to be exhaustive.

### 4. Closing the revisit wizard saves what the user was trying to cancel

The `close_request` handler (`welcome_wizard_view.vala:76`) calls `dismiss ()` in both modes.
In REVISIT mode, opening Run Setup Again, clicking another style card and then closing the
window to back out still saves the new style.

"Closing counts as done" is right for the first run only (plan §2).

**Fix:** in REVISIT mode, closing does nothing. Only call `dismiss ()` when `!vm.revisit`.

### 5. Dismissing the first-run wizard can save an invalid Git path

`save_choices ()` (`welcome_wizard_vm.vala:152`) writes `git_path` whenever it is non-empty.
Finish and Next are disabled while `git_valid` is false, but closing the window bypasses that. A
mistyped path entered on step 1 then becomes the configured Git executable, and the wizard never
comes back. Select Repository's environment banner does point at Preferences, but the user has
to find their way out.

**Fix:** `dismiss ()` only saves `git_path` when `git_valid`. The style and theme are still
saved.

### 6. The Standard window doesn't protect an edited amend message

Only `WorkingTreeView` overrides `has_unsaved_edits ()`. The Standard window's Local Files mode
has the same commit box (`StandardWindowView.commit_box_vm`). There, switching repositories with
an edited amend message discards it without asking. The Standard window is the default window
style.

**Fix:** add the same three-line override to `StandardWindowView`, and extend
`entry_point_carry_over_and_amend_guard` with a Standard case.

### 7. Select Repository says "Double-click", but one click opens

`repo_selection_list` keeps GTK's default `activate-on-single-click = true` (P4); the original
hint even said "Click a repository to open". The new hint
(`repo_selection_view.vala:77` and the style variant) says "Double-click to open…" and
"Ctrl+double-click for a new window". Ctrl+click already works, because the flag is captured on
the first press.

**Fix:** pick one, and match the text, the plan and the Repositories panel (which activates on
double-click):
- set `activate-on-single-click` to `false` in `repo_selection_view.ui` (consistent with the
  panel and the plan); or
- say "Click…" / "Ctrl+click…".

### 8. "Open in New Window" on the current row does nothing

The panel menu offers "Open in New Window" on the current repository (`panel_rows.vala:548`),
and `activate_row (current, NEW_WINDOW)` emits the request. But
`Navigator.open_repository_window` focuses an existing window for the same repository and screen,
and that is this window. Nothing visible happens (P3). The same applies to Ctrl+double-click on
the current row.

**Fix:** either hide the item on the current row (the plan's choice), or let the new-window path
skip focus-existing when the request comes from that same window.

### 9. An installed schema now beats `GSETTINGS_SCHEMA_DIR`

`schema_search_dirs` (`settings_service.vala:112`) puts the installed `SCHEMA_DIR`
(`<prefix>/share/glib-2.0/schemas`) **before** the default schema source, and the default source
is where `GSETTINGS_SCHEMA_DIR` applies. The plan's order was:
1. explicit;
2. `NOGIT_SCHEMA_DIR`;
3. default source;
4. installed;
5. build tree.

With the current order, a developer who has once run `meson install` into `/usr/local` and then
starts `./nogit` gets the **installed, possibly older** schema instead of the build tree's.
Settings bindings then fail for keys the older schema doesn't have, such as
`show-repo-selection-on-startup` (a GLib critical, and the setting isn't saved).

**Fix:** search the default source before `SCHEMA_DIR`, as planned. Add a unit test: with
`GSETTINGS_SCHEMA_DIR` pointing at the build schema and a decoy compiled schema in a folder
passed as `SCHEMA_DIR`, the build schema wins.

## Nits

- **`connect_release` wired twice:** `View.load` wires the close and destroy hooks without
  setting `nogit-release-wired` (`view.vala:229`), so the first re-host wires them again. It's
  harmless (the second `release` finds no view), but set the flag in `load` too.
- **Misplaced doc comment:** the comment for `open_last_repository` (`application.vala:350`) now
  sits above `OPENING_DELAY_MS`.
- **Footer counts:**
  - "5 groups" counts the "All Repositories" and "Favorites" pseudo-groups
    (`repo_selection_view.vala:490`); the demo has 3 real groups.
  - Favourite toggles don't update the footer (only `items_changed` does).
- **Ctrl+O from a main window builds a new Select Repository window each time.** Reuse an open one
  for the same origin.
- **The selection window closes before the guard runs** (`repo_selection_view.vala:749`). If the
  switch is then blocked or cancelled, the selection window is gone. Close it only when the switch
  succeeds.
- **The start-up window isn't tracked:** `open_last_repository` uses `Navigator.open_repository`,
  not `open_repository_window`. Choosing the same repository later in Select Repository opens a
  duplicate window. (The command-line path has the same gap, from before this stage.)
- **Bare/non-bare app actions:** `app.open_standard` and `app.open_wt` are only re-evaluated when
  a window becomes active. After switching to a bare repository they stay enabled (and the reverse
  after switching away from one) until the focus changes.
- **i18n:**
  - the tool name in tool-window titles comes from the English registry msgid
    (`spec.title.split (" — ")[0]`), so it stays English in a translated UI;
  - `_("%s — %s — %s")` and `_("Opening %s…")` need translator comments.
- **Switch errors** are shown with the raw `e.message` (`RepositorySwitch.request`) instead of
  `ErrorPresenter` (which already maps "not a repository" and friends). The panel row isn't
  refreshed to "missing" afterwards (plan §5.5).
- **Focus after a switch** lands on the first focusable button (P5). The plan asked for the new
  current row when the switch came from the panel.
- **`Navigator.test_fail_next_load`** is a public static test seam in production code. It's
  acceptable, but keep it the only one, or move to an injectable hook.
- **Tests:**
  - `selection_opening_hint_and_tool_titles` has an assertion that can't fail
    (`… || hint.get_label ().contains ("window")`, `tests/test_repository_switching.vala:407`).
  - The Ctrl paths (gesture and key controllers) aren't exercised: all mode tests call
    `activate_row (…, NEW_WINDOW)` directly. One synthesized Ctrl+Return would cover them.

## Deviations from the plan (accepted, but should be recorded in the plan)

- **Select Repository from a main window is transient, not modal**, because a modal child blocks
  `switch_repository`. Reasonable; the plan's §2 table still says modal.
- **No separate `repos_panel_current_dirty.png` baseline.** The Log and Working Tree baselines show
  the panel's current and dirty rows; I checked them by eye.
- **The timing test is a loose 2 s guard,** not the 150 ms target of exit criterion 8.
- **The fallback notice for in-memory settings** moved to §9 (built-in schema and startup
  recovery).

## Checked and fine

- **Re-hosting:**
  - `detach` flushes pending dock saves before `cleanup ()`, then clears window attachments and
    releases the context;
  - `load_into` moves the content into the existing window and keeps the header bar;
  - no view looks up its root window through the builder, so the destroyed temporary root is
    never used.
- **Finalization:** after 20 switches the old view is finalized and the `WindowAttachments`
  counts are unchanged (`twenty_switches_no_residue`, under fatal warnings).
- **Session references:**
  - a same-repository switch releases the reference it just took;
  - a failed load releases the new context, and the old repository is reopened from the
    still-cached session (`rollback_after_scripted_load_failure`).
- **The guard:**
  - a running job blocks the switch and offers "Open in New Window";
  - a running job wins over an unsaved amend message;
  - cancelling keeps the window (`running_job_blocks_switch`, guard table).
- **State carried across a switch:** commit drafts (flushed by `dispose_vm`, restored on return),
  the dock layout, the Standard mode page, the repositories filter.
- **Sync banner:** "Ignore" is shared by every window on the repository and survives a switch,
  including the second "not initialised" notice (`banner_ignores_shared_per_session`).
- **Start-up:**
  - the `StartupPlan` table;
  - real `Application.activate` runs for the wizard, the selection window and opening the last
    repository directly;
  - cancellation during a start-up open is honoured by `SessionManager.acquire` (the waiter
    removes itself and throws `CANCELLED`).
- **Wizard:** closing it counts as done on the first run (`wizard_close_button_completes`).
- **Settings:**
  - the build-tree schema is used only when no schema location is set, so the missing-schema test
    still sees the fallback;
  - `GLib.Settings.sync ()` runs on shutdown.
- **Ctrl+Return shortcut:** listed in the shortcuts window with scope `repo_panel`, which no screen
  installs. The commit box's Ctrl+Return is unaffected.
- **Layering:** `RepositorySwitch` reaches the app layer only through `ScreenNavigator`.
  `test_layering`, `i18n` and `pot_currency` pass.
- **Baselines:** the re-recorded baselines (Log, Working Tree, four tool windows, Select
  Repository, three Standard screens, Preferences) were checked by eye before recording.

## Next

1. Fix 1 and 2 together (a post-`yield` check plus a per-window generation), with P1 and P2 as
   tests.
2. Fix 3–6 (wizard revisit and Preferences, git path, Standard amend guard).
3. Fix 7 and 8 (hint text or activation mode; "Open in New Window" on the current row).
4. Fix 9 (schema order) with its unit test.
5. Re-run `./ci.sh --headless --keep` and the §7 smoke steps, then mark Stage 11 done.
