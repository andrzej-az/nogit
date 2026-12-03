# NoGit

A desktop git client for Linux, built with **Vala + GTK 4 + Meson**.

Current status: **UI mockup**. All 23 screens exist with sample data (dockable main windows,
tool windows, workflow dialogs), but there is no git logic yet. The plan for the backend,
the refactor and the integration is in [git-backend.md](git-backend.md).

## Identity

| Item | Value |
|---|---|
| Product name | NoGit |
| Application ID | `dev.nogit.NoGit` |
| GResource prefix | `/dev/nogit/NoGit` |
| Vala namespace | `NoGit` |
| Executable | `nogit` |
| Config directory | `$XDG_CONFIG_HOME/nogit` (dock layouts) |

## Requirements

- Vala ≥ 0.56, Meson ≥ 0.62, a C compiler
- GTK 4 ≥ 4.12, GLib/GIO, Cairo, Pango, json-glib-1.0, gee-0.8
- gtksourceview-5 and libsecret-1 (checked at configure time; used by later stages)
- git ≥ 2.38 (the backend will drive the git CLI)
- `xmllint` and `gtk4-builder-tool` (UI file validation tests)
- Optional: libgit2 ≥ 1.5 (`-Dlibgit2=enabled`), Weston (headless CI)

## Build and run

```bash
./nogit
```

The `nogit` wrapper configures `build/` on first use, recompiles when needed and starts the app.
Useful flags:

```bash
./nogit --list
```

```bash
./nogit --screen log_window
```

```bash
./nogit --render-all /tmp/nogit-shots
```

Plain Meson works too:

```bash
meson setup build
```

```bash
meson compile -C build
```

### Build options (`meson_options.txt`)

| Option | Default | Meaning |
|---|---|---|
| `demo` | `true` | Build the sample-data demo mode (defines `NOGIT_DEMO`) |
| `libgit2` | `disabled` | Optional libgit2 read adapter (defines `NOGIT_LIBGIT2`) |
| `fatal_vala_warnings` | `false` | Treat Vala warnings as errors (CI turns this on) |

## Tests

```bash
meson test -C build --print-errorlogs
```

| Suite | Contents |
|---|---|
| `ui` | `xmllint` and `gtk4-builder-tool validate` for every `.ui` file |
| `unit` | theme and icons, Cairo renderers, dock layout model and persistence |
| `integration` | instantiation of all screens, widget IDs, docking in every main window |
| `visual` | renders every screen and compares it with `tests/baseline/*.png` |

### Visual baselines

`tests/baseline/` holds one PNG per screen (plus the launcher), rendered with the default dock
layouts. The `visual` suite fails when more than 0.2 % of a screen's pixels differ, and writes
the actual render and a diff image (differences in red) to `build/tests/visual-out/`.

After an intended UI change, refresh the baselines and commit the new PNGs:

```bash
meson compile -C build update-baseline
```

Tuning: `NOGIT_VISUAL_MAX_DIFF` (fraction of pixels, default `0.002`) and
`NOGIT_VISUAL_CHANNEL_TOL` (per-channel tolerance 0–255, default `24`). The baselines depend
on installed fonts; on a machine with different fonts, skip the suite with `--no-suite visual`.

## CI

```bash
./ci.sh
```

Builds in `build-ci/` with `-Dfatal_vala_warnings=true`, runs all suites with
`G_DEBUG=fatal-warnings`, then smoke-tests the CLI. Without a display (or with `--headless`)
it starts a private headless Weston compositor. `--no-visual` skips the visual suite, `--keep`
reuses the existing `build-ci/`.

## Environment variables

| Variable | Purpose |
|---|---|
| `NOGIT_LAYOUT_DIR` | Directory for saved dock layouts (tests point it at a temp dir) |
| `NOGIT_LOG_LAYOUT_PATH` | Explicit path for the Log window layout file |

## Repository layout

```text
src/        Vala sources (theme, renderers, docking, widgets, window loader, sample data)
ui/         GtkBuilder .ui files, one per window family
styles/     nogit-dark.css
icons/      symbolic action and status icons (hicolor theme)
resources/  nogit.gresource.xml (bundles ui/, styles/, icons/)
tests/      GLib.Test suites and visual baselines
docs/       earlier design specs and implementation plans
```
