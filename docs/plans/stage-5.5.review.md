# Step 5.5 review — Index Editor and Compare editing

Reviewed on 2026-12-05 against `docs/plans/stage-5-local-writes.md` §5.5, using the uncommitted
working tree. The 5.4 changes are still uncommitted in the same tree; this review covers only the
5.5 code:

- `edit_state.vala`, `editor_helpers.vala`
- `index_editor_vm.vala`, `index_editor_view.vala`
- `compare_vm.vala`, `compare_editor_view.vala`
- `diff_panes.vala`
- `changes_panel_vm.vala` (`prepare_patch_for_selection`)
- `write_index_entry` in the CLI and fake backends
- the new tests

**Verdict: not ready to mark ✅.**

- Two findings silently corrupt what the user saves (1, 2).
- Two can overwrite or write data the user didn't mean to (3, 4).
- The new window test is flaky (6).

Everything in the plan's list is there: edit toggle, confirmed index save that keeps the mode,
hunk buttons, Compare save with an mtime/etag check, the "•" title and close prompts.

Suite status: 57 of 58 suites pass. `window_instantiation` aborts in
`/windows/index_and_compare_editor_step55_round_trip` in about 1 of 3 runs (finding 6).

---

## Must fix

### 1. Index save runs clean/eol filters and stages changes the user didn't make — verified

`CliOperations.write_index_entry` hashes with `git hash-object -w --stdin --path=P`. With `--path`,
git applies that path's input filters: eol conversion, `text=auto`, and `filter=` clean commands.

The Index Editor edits the index blob, which is already in clean form. Saving must store it as-is.

Reproduced with real git:

- `f.txt` is committed with CRLF, then `*.txt text=auto` is added.
- Writing a one-line edit through `--path` stores the file with LF.
- `git diff --cached` shows **all 3 lines changed** instead of 1.
- Without `--path`, the CRLF bytes are kept.

**Fix:**

- Use `hash-object -w --stdin --no-filters`. With `--stdin`, dropping `--path` also implies no
  filters.
- After a save, reload the buffer from the index so it shows exactly what was stored.

**Test (CLI):** CRLF blob plus `text=auto`, edit one line, and assert that
`git diff --cached --numstat` is `1 1` and that `git show :f.txt` keeps `\r\n`.

### 2. Files that aren't UTF-8 get corrupted on save (both editors)

`EditBufferState.decode_utf8` uses `make_valid`, which replaces every invalid byte with U+FFFD. The
buffer then gets saved as UTF-8. In a Latin-1 or Windows-1252 file, every non-ASCII character is
rewritten, including lines the user never touched. The Index Editor stages that; the Compare editor
writes it to disk.

**Fix:**

- Refuse editing when `!((string) data).validate ((ssize_t) data.length)`, with the message "Only
  UTF-8 text files can be edited". Return `can_edit = false`, or refuse in `begin_edit` the way
  binary files are refused.
- Converting to and from a detected charset can come later.

**Test (VM, both editors):** a file containing byte `0xE9` leaves the editor read-only and keeps the
file and index unchanged.

### 3. Index save has no lost-update check

`IndexEditorViewModel.begin_edit` reads `:path` once. `save ()` writes the buffer back with no
check, so a change made to that index entry in the meantime is silently overwritten. Ways that can
happen:

- staging a hunk or file from the main window or the Changes panel
- `git add` in a terminal
- a second Index Editor open on the same file

`on_status_changed` reloads the rows during editing, so the diff even shows the new index content
next to the stale buffer. The plan asks for this check in Compare, and the risk is the same here.

**Fix:**

- Record the stage-0 oid (`ls-files -s`) in `begin_edit`.
- Pass it to `write_index_entry` (for example, as an `expected_oid` parameter).
- In the CLI, compare it under the write job before `update-index`. Refuse with `GitError.CONFLICT`
  and the message "The staged content of P changed since editing started", and offer Reload.
- The fake backend mirrors this.

**Test (CLI + VM):** begin editing, stage another change to the same file, save → refused, and the
index keeps the other change.

### 4. The Compare editor follows symlinks and can write outside the repository

`begin_edit` and `save ()` use `FileQueryInfoFlags.NONE`, `load_contents_async` and
`replace_contents_bytes_async`, and all three follow symlinks. For a tracked symlink:

- git's diff on the left shows the **link text**.
- The editor loads and saves the **target file**. When the link points outside the work tree (for
  example `../../shared.conf` or `/etc/...`), Save writes there.

**Fix:**

- Query with `NOFOLLOW_SYMLINKS`.
- Make `can_edit` false unless the file type is `REGULAR`, which also covers symlinks, special
  files and directories. The right-pane note should say why ("Symbolic link — read-only").

**Test (VM):** a symlink in the work tree to a file outside it gives `can_edit == false`, and a
forced `begin_edit` is refused.

### 5. Edit is enabled for conflicted and staged-deleted entries — verified

`can_edit` only excludes untracked files, binary files, or a notice. For a conflicted path, git has
only stages 1–3, so `begin_edit` fails with git's raw text:
`fatal: path 'c.txt' is in the index, but not at stage 0` (reproduced). A file deleted in the index
fails the same way.

`FakeGitBackend.write_index_entry` also clears the conflict silently. Real
`update-index --cacheinfo` does the same: it replaces stages 1–3 with stage 0 (verified). So if the
read side is ever relaxed, saving would "resolve" a conflict with no warning.

**Fix:**

- Use the session status entry: no Edit when it is conflicted or deleted in the index.
- Show a clear note: "Resolve the conflict first (Conflict Solver)" or "Deleted in the index".

**Test (VM):** the demo's conflicted `README.md` gives `can_edit == false` with that note.

### 6. Flaky window test: GTK warning "snapshot … without a current allocation"

`/windows/index_and_compare_editor_step55_round_trip` intermittently aborts on
`Gtk-WARNING: Trying to snapshot GtkBox … without a current allocation`. Runs on 2026-12-05:

- alone: failed 1 of 3
- full suite: failed 1 of 3

The warning comes from the UI code; the test only makes it fatal. Likely causes: a pane is shown or
re-populated (`render`, `set_text` on edit toggle, `queue_draw` on ribbons) between layout and
snapshot. The comment in `diff_panes.vala` suggests replacing the shared vadjustment with a
bidirectional value binding was an attempt to work around this.

**Fix:**

- Find which `GtkBox` it is: run with `G_DEBUG=fatal-warnings` under gdb, or break on `g_log`.
- Defer re-renders triggered by property notifications to an idle callback, or make sure widgets
  are allocated before snapshot.
- The test must pass 20 times in a row before 5.5 counts as done.

---

## Should fix

### 7. The Edit toggle stays pressed when `begin_edit` fails

`EditorHelpers.bind_edit_toggle` calls `on_start` and relies on `notify["editing"]` to sync the
toggle back. When `begin_edit` refuses (binary, read error, and later 2/4/5), `editing` never
changes, so no notification fires. The toggle then shows "editing" over a read-only pane, and the
next click does nothing visible.

Quick double toggles while `begin_edit` is pending can also end with `editing = true` and the toggle
off.

**Fix:**

- Make `on_start` async, or give it a completion callback, and reset the toggle when it returns
  false.
- Ignore toggles while a `begin_edit` is pending.

### 8. Compare edit mode leaves diff decorations that no longer match

In edit mode, the right pane is plain text but the left pane keeps its aligned rows with gap lines.
As a result:

- `DiffPanes` still draws ribbons from the old `vm.blocks` and accepts ribbon clicks. The Index
  Editor correctly passes `null` blocks while editing.
- Overview stripes and change navigation (`prev/next_change` scroll rows) point at the wrong lines.
- The BIDIRECTIONAL `value` binding between the two vadjustments clamps the left pane to the
  shorter right pane's range, so the end of the left pane can't be reached.
- The Unified/Side-by-side toggle and the `view_unified` action stay enabled. `begin_edit` forces
  side-by-side, but switching to Unified during editing shows a diff without the edits.

**Fix:**

- Skip ribbons, ribbon clicks and stripes while `right_editing`.
- Disable the mode toggle and actions while editing.
- Sync scrolling by fraction while editing, or turn the sync off.

### 9. Index Editor's `repo.unstage_all` ignores the old path of renames

`install_repo_actions` builds the list from `e.path` only. For a staged rename, the old-path
deletion stays staged. 5.2 fixed this elsewhere ("renames: both paths").

**Fix:** add `e.orig_path` when it is set, or better, reuse the existing unstage-all used by the
main windows.

### 10. The demo write fallback is in the UI and leaks into real repositories

- `CompareEditorView` imports `NoGit.Fixtures` and casts `raw_backend as FakeGitBackend` to install
  a fallback writer, so a view depends on the fixtures library.
- `CompareViewModel.begin_edit` takes the fallback path whenever the file doesn't exist on disk. In
  a real repository where the file was deleted meanwhile, this path is taken, and `save` then fails
  with the misleading "changed since it was loaded".

**Fix:**

- Add a services-level `WorktreeWriter` (real: GIO with the etag check; demo: writes to
  `FakeRepoState`), injected by `DemoServices` the same way as `TrashService` / `DemoTrashService`.
- The VM then has one path, and the "missing on disk" case becomes a clear "P no longer exists"
  error.

---

## Nits

11. **Per-keystroke cost.** Every buffer change copies the whole buffer into `editable_text`, and
    `EditBufferState.update_text` compares it with `loaded_text`. Both are O(file size) on each
    key. There is also no size limit on what `begin_edit` loads into a `GtkTextView`.
    - Refuse editing above `settings.max_diff_bytes`.
    - Track dirty with `Gtk.TextBuffer.modified`, or with a change counter plus a lazy compare, and
      read the text only on save.
12. **Fragile reload trigger.** `ChangesPanelViewModel` decides to reload by comparing
    `prep.refused_message` with the literal "No changes match the current file state.". Add a flag
    (`needs_reload`) or an enum to `PatchPrepResult`.
13. **Redundant condition.** In `IndexEditorViewModel.update_capabilities`,
    `notice == null && notice != "Binary file"` has a redundant second half.
14. **No undo after a save.** After a successful save, the editors stay in edit mode with the saved
    text. That's fine, but `Gtk.TextBuffer` undo history still reaches back to before the save. Call
    `begin_irreversible_action` / `end_irreversible_action` around `mark_saved`, or document that
    behaviour.
15. **Watcher and job queue.** Compare's file write bypasses the job queue and the watcher suspend.
    This is acceptable for a single file, but note it in the plan, because the two status refreshes
    (watcher plus `refresh_now`) are expected.

---

## Tests to add with the fixes

| Finding | Test |
|---|---|
| 1 | CLI: CRLF index blob + `text=auto`, one-line edit → `numstat 1 1`, bytes keep `\r\n` |
| 2 | VM: non-UTF-8 file stays read-only in both editors; file and index unchanged |
| 3 | CLI + fake + VM: index changed after `begin_edit` → save refused, other change kept |
| 4 | VM: symlink (to a file outside the work tree) is not editable |
| 5 | VM: conflicted and staged-deleted entries are not editable, with a note |
| 6 | window test passes 20× in a row (`meson test --repeat 20 window_instantiation`) |
| 7 | window: refused `begin_edit` (binary file) leaves the toggle off |
| 8 | window: ribbons/stripes not drawn and mode toggle insensitive while Compare is editing |
| 9 | VM/window: unstage all with a staged rename leaves nothing staged |

After the fixes, set the 5.5 row in the plan's Progress table back to ✅ with the date and list
these points.

---

## Re-check — 2026-12-05

Build: clean. Full suite: **58/58 pass**. The flaky window test was also run 100 times on its own
(see 6).

| # | Status | Notes |
|---|---|---|
| 1 | ✅ fixed | `hash-object -w --stdin --no-filters`. CLI test `/cli_ops/write_index_entry_no_filters_crlf_and_conflict`: CRLF blob + `text=auto`, exact bytes kept. After a save, the buffer is reloaded from the stored blob. |
| 2 | ✅ fixed | `EditBufferState.decode_utf8` validates and refuses ("Only UTF-8 text files can be edited") in both editors. VM test with `0xE9`. |
| 3 | ✅ fixed | `write_index_entry (…, expected_oid)` → `GitError.CONFLICT` when the stage-0 oid changed. Implemented in the CLI and the fake; covered by CLI, fake and VM tests. See follow-up A. |
| 4 | ✅ fixed | New `WorktreeWriter` / `GioWorktreeWriter`: `NOFOLLOW_SYMLINKS`, regular files only, type re-checked after the read. Note "Symbolic link — read-only". VM test with a link outside the work tree. |
| 5 | ✅ fixed | `blocked_index_notice`: conflicted → "Resolve the conflict first (Conflict Solver)"; deleted in the index → "Deleted in the index". VM tests. |
| 6 | ❌ **not fixed** | `/windows/index_and_compare_editor_step55_round_trip` still aborts on `Gtk-WARNING: Trying to snapshot GtkBox … without a current allocation`: **4 of 100** direct runs, 2 of 20 under `meson test`. The gdb backtrace places it in `wait_window_cond ("index edit off & realigned")`, `test_window_instantiation.vala:2695`, right after `ie_edit.set_active (false)`. That is the Index Editor re-render on leaving edit mode: `render ()` repopulates the panes and toggles `badge_staged` / `badge_wt` visibility. It is a UI bug, not a test bug. |
| 7 | ✅ fixed | `ToggleEditStart` takes a completion callback and resets the toggle on failure. A pending flag ignores clicks while `begin_edit` runs. Window test (binary file). |
| 8 | ✅ fixed | Ribbons and ribbon clicks are skipped while `right_editing`; stripes too. Scroll sync is proportional while editing. Mode, reload and navigation actions are disabled while editing. Window test. |
| 9 | ✅ fixed | Uses `RepositoryOperations.unstage_all`, which adds `orig_path`. VM and window tests. |
| 10 | ✅ fixed | `WorktreeWriter` service injected through the session, with a demo implementation from `DemoServices`. No `NoGit.Fixtures` import in the view. A missing file gives "P no longer exists on disk." |
| 11 | ✅ fixed | `EditableBufferModel`: keystrokes only flip a dirty bit (`Gtk.TextBuffer.modified`), and the text is read on save. Loads are capped at `max_diff_bytes` in both editors. |
| 12 | ✅ fixed | `PatchPrepResult.needs_reload`. |
| 13 | ✅ fixed | The redundant condition is gone. |
| 14 | ✅ fixed | Loads and saves run as irreversible actions (`get_can_undo () == false` after a save, asserted in the window test). |
| 15 | — | Not addressed (note only). |

### Remaining work

**6. The GTK warning (blocking).** The new evidence above is in the table.

- Find the box: in a failing run, the address in the warning can be matched against
  `badge_staged`, `badge_wt` and the gutter boxes. Logging their pointers once in the test is
  enough.
- Likely fix: coalesce the work triggered by `notify["editing"]` and `rows_changed` into one idle
  render (`GLib.Idle.add` with a pending flag) instead of calling `render ()` synchronously from
  property notifications. Avoid toggling visibility while a frame is being laid out.
- Done when the test passes at least 100 direct runs in a row.

**A. Small race in the lost-update guard (new, minor).** `IndexEditorViewModel.begin_edit_impl`
reads the blob first and then `index_entry_oid`. If the index changes between the two calls, the
recorded oid is the newer one while the buffer holds the older content, so the guard lets the save
through.

- Fix: read the oid first, then read the blob for that oid (`cat-file blob <oid>`). Alternatively,
  read the oid before and after the read and retry if they differ.

---

## Final check — 2026-12-05

All review items are closed. Build: clean. Full suite: **58/58 pass**. `window_instantiation`,
`visual_baseline` and `viewmodels` each passed 5 repeated runs.

| # | Status | Notes |
|---|---|---|
| 6 | ✅ fixed | `IndexEditorView` batches renders into one `RenderScheduler` idle at `HIGH_IDLE + 15`, which runs before GTK's redraw. It no longer renders directly from `rows_changed` / `notify["editing"]`. `DiffPanes.validate_text_view` / `prevalidate_on_frame` make the three text views finish layout during the frame's update and layout phases, so nothing gets resized mid-paint. `/windows/index_and_compare_editor_step55_round_trip`: **200 of 200** direct runs pass (before: 4 of 100 failed). |
| A | ✅ fixed | `IndexEditorViewModel.read_index_consistent` reads the oid before and after the blob, retries up to 3 times, and fails with `GitError.CONFLICT` if the oid keeps changing. Used by `begin_edit` and by the reload after a save. The new `FakeGitBackend.method_entered` test hook drives `/viewmodels/index_editor_edit_reads_consistent_oid`, which stages other content between the blob read and the oid read. The editor ends up with that content and saves it without a false conflict. |

Note on 6 (no action needed now):

- Text layout is now validated whenever a buffer changes and in every frame while the window is
  mapped.
- Already-valid lines cost almost nothing, but the first validation lays out the whole file
  synchronously instead of in GtkTextView's background idle.
- This is bounded by `max_diff_bytes`. If very large diffs feel slow, check it here first.
