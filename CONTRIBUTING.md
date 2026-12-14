# Contributing to NoGit

Thank you for contributing to NoGit.

## 1. Building & Running

Quick developer workflow using the top-level wrapper (configures `build/` and recompiles automatically):

```bash
./nogit
./nogit --demo
./nogit /path/to/repo
./nogit --gallery
```

Or with Meson directly:

```bash
meson setup build
meson compile -C build
GSETTINGS_SCHEMA_DIR=build/data ./build/src/app/nogit
```

## 2. Running Tests & CI

Run unit + git suites locally:

```bash
meson test -C build --no-suite visual --no-suite scale --print-errorlogs
```

When adding or modifying a `GitBackend` or `GitOperations` method, add or update a shared scenario in `tests/test_backend_contract.vala` so both `CliOperations` and `FakeGitBackend` are verified together (add a test to `tests/test_cli_operations.vala` / `tests/test_cli_backend.vala` only for CLI/process-specific behaviour).

Run the full CI pipeline (fatal Vala warnings, `G_DEBUG=fatal-warnings`, headless Weston visual baselines, CLI smoke check, packaging & i18n checks):

```bash
./ci.sh --headless
```

Helpful `./ci.sh` flags:
- `--keep`: reuse `build-ci/` instead of wiping.
- `--no-visual`: skip `tests/baseline/` comparison when host fonts differ.
- `--scale`: run the slow 1 000 000-commit / 50 000-file scale benchmark suite.
- `--git238`: run git-layer tests inside a git 2.38 container when Docker is available.

Test naming and placement (Phase 5):

- Name a test after the behaviour it checks, for example `/windows/branches_dialog_and_menu_actions`. Never name it after a stage, step or review (`stage7_*`, `step56_*`, `*review*`).
- Do not put a timing budget in a functional test. Budgets belong in `tests/test_perf_budgets.vala` (suite `perf`) and are measured as a median. A functional test may keep a generous guard (about 10× the budget) for pathological slowdowns.
- Use the shared helpers in `tests/support/` (`ui_test_kit.vala`, `vm_test_kit.vala`, `perf_kit.vala`) rather than copying them into a test file.
- A new window or view-model test goes into the file for its area, not into a new monolith.

## 3. Architecture & Coding Rules

- Respect strict layer boundaries (`core <- git <- services <- viewmodels <- ui <- app`). `tests/test_layering.vala` fails if `ui` or `gtk4` leaks into lower layers.
- Never capture `this` inside GTK signal closures in `View` subclasses; use `static` wiring helpers plus `WeakObjectRef` / `WeakWindowRef`.
- Never deprecate or ignore compiler warnings; CI builds with `-Dfatal_vala_warnings=true`.

## 4. Adding a New Screen

1. Add or update the `.ui` file in `ui/` (mark translatable strings `translatable="yes"` and add icon tooltips / `accessible-role` attributes).
2. Add the `.ui` path to `resources/nogit.gresource.xml` and `ui_files` in `meson.build`.
3. Create a `ViewModel` in `src/viewmodels/` (no GTK) and add it to `src/viewmodels/meson.build`.
4. Create a `View` subclass in `src/ui/views/` and register it in `src/ui/meson.build`.
5. Register the `screen_id` in `ScreenRegistry` (`src/app/screen_registry.vala`) and add sample fixture wiring in `DemoServices` if needed.
6. Run `nogit:accessibility` and generate/verify the visual baseline (`tests/baseline/`).

## 5. Updating Visual Baselines

When a UI change intentionally modifies rendered pixels:

```bash
meson compile -C build update-baseline
```

Inspect the rendered diffs in `build/tests/visual-out/` before committing updated PNGs in `tests/baseline/`.

## 6. Translation (`i18n`)

- In `.ui` files: mark user-visible labels, titles, tooltips, and placeholders with `translatable="yes"`. Skip sample/fixture data.
- In Vala files: mark user-facing strings with `_("...")` (or `N_("...")` in static tables), plurals with `ngettext (singular, plural, (ulong) count)`, and add `/* TRANSLATORS: ... */` comments above ambiguous strings or format arguments.
- Add any new translatable source file to `po/POTFILES.in`.
- Regenerate `po/nogit.pot`:
  ```bash
  meson compile -C build-ci nogit-pot
  ```
- Verify `nogit:pot_currency` and `nogit:i18n` (`en@pseudo` pseudo-locale build and render check) pass.

## 7. Keyboard Shortcuts

All global and window-scoped accelerators live in [src/ui/shortcut_registry.vala](src/ui/shortcut_registry.vala) (`ShortcutRegistry`).
When adding or editing a shortcut:
1. Choose the narrowest matching scope (`global`, `repo_window`, `working_tree`, `history`, `diff`, `editor`, `conflict_solver`, etc.) and avoid GTK built-in text-editing keys (`Ctrl+C/X/V/A/Z/Y`).
2. Ensure action strings match registered `app.*`, `win.*`, `repo.*`, or `view.*` actions.
3. Run `meson test -C build-ci nogit:accessibility` to verify `ShortcutRegistry.find_conflicts ()` reports zero conflicts.

## 8. Plans & Reviews

Finished stage roadmaps, implementation reviews and the superseded UI specs live in [docs/archive/](docs/archive/). Current plans go in [docs/plans/](docs/plans/).
