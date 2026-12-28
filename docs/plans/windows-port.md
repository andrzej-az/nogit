# Windows port

Target: a native build with MSYS2 (UCRT64), driving Git for Windows.

## Status

**Phase 1: compiles behind platform switches (done; Linux verified, Windows not yet built).**

- `meson.build` sets `is_windows`. On Windows it passes `--define=WINDOWS` to valac, leaves out
  `--pkg posix` (`posix_vala_args`), and makes `libsecret-1` optional (`--define=HAVE_LIBSECRET`
  only when found).
- `nogit.exe` uses the GUI subsystem (`win_subsystem: 'windows'`). `nogit-askpass.exe` stays a
  console program and installs into `bindir`, next to `nogit.exe`.
- The desktop entry, AppStream metainfo and `update-desktop-database` are skipped on Windows.
- `NoGit.Core.InstallPaths` (`src/core/util/install_paths.vala`) finds the helper, locale and schema
  folders from the executable on Windows, and from the build-time prefix elsewhere. It also gives
  the process ID (`getpid` / `_getpid`).
- `#if WINDOWS` branches:
  - `AgentProcess`: no `setpgid` and no process-group signals. `stop_async ()` force-exits the
    agent itself.
  - `GitRunner.CancelWatch`: `force_exit ()` instead of SIGTERM followed by a delayed kill.
  - `NoGit.Core.ProcessLauncher` / `ChildProcess` (`src/core/util/child_process.vala`): git
    (`GitRunner`, `BatchReader`, and the version, LFS and worktree-status probes) is started by
    `win32_spawn.c` with `CreateProcessW` and `CREATE_NO_WINDOW`, not by GSubprocess. GLib
    starts children of a GUI program through `gspawn-win64-helper.exe`, which gives every
    console program a console of its own, so a console window flashed up for each git command.
    The child now gets a console without a window, shared by what it starts (hooks, ssh,
    `nogit-askpass`). Its pipes are its Win32 standard handles, and only they are inherited.
    Agents and `ssh-add` still go through GSubprocess.
  - `AskpassServer`: skips the `unix::uid` / `unix::mode` checks. The socket uses
    `GUnixSocketAddress`, which GIO supports on Windows 10+ (AF_UNIX).
  - `nogit-askpass`: reads stdin through C stdio instead of `GUnixInputStream`.
- Without libsecret, `CredentialService.HAS_SECRET_STORE` is false. NoGit then stores no
  credentials and adds no `credential.helper` of its own, so git uses the user's configured
  helper, normally Git Credential Manager. `nogit-askpass credential ...` answers nothing.
- Two tests that use posix.vapi (`scale_workflow`, `robustness_repo`) are not built on Windows.

**Phase 2: path canonicalization (done; Linux verified, Windows not yet built).**

- `PathUtil.canonical_path` on Windows normalizes the path lexically (`/` to `\`, `.`/`..`,
  upper-case drive letter, no `\\?\` prefix, no trailing separator except `C:\`). It then
  resolves the longest existing part with `GetFinalPathNameByHandleW` (`src/core/util/win32_path.c`:
  on-disk case, 8.3 names, symlinks and junctions) and puts back the part that doesn't exist yet.
  So git's `C:/x/y` and GLib's `c:\X\y` give the same repository key. Linux is unchanged.
- `PathUtil.same_path`, `is_inside_or_same` and `is_strictly_inside` replace the hand-written
  `root + "/"` prefix checks: `.git/modules` containment (4 places), worktree prune, the
  "inside a repository" check, and home shortening in `Format.display_path`. On Windows they
  ignore case and accept either separator.
- `PathUtil.git_relative_path` gives repository-relative paths with `/`. It is used by the file
  watchers and the Investigate file picker; `get_relative_path` would give `\` on Windows.
- `PathUtil.is_windows_style_local_path` (`C:\repo`, `C:/repo`, `\\srv\share`, `.\repo`) is
  checked only when `PathUtil.WINDOWS_PATHS` is set (elsewhere `C:/repo` is an scp-style host).
  It is used in remote URL validation, host extraction, `submodule add` local URLs, and the
  default folder name for clone and submodule add.
- The pure helpers take an explicit `windows` flag (`same_path_for`, `is_inside_for`), so
  `/core_utils/*` tests both rule sets on Linux.

**Phase 3: agent process tree (done; Linux verified, Windows not yet built).**

- `AgentProcess.start` puts the agent in a Job Object (`src/services/agents/win32_job.c`) right
  after spawning it. `stop_async` terminates the whole job: the agent and every process it
  started, as SIGKILL to the process group does on Unix. There is no graceful step on Windows,
  because a console-less agent can't be sent Ctrl+C. The job has no kill-on-close limit, so a
  natural exit or a NoGit crash leaves children running, as on Unix.
- GSubprocess can't start a process suspended, so anything the agent starts in the moment
  before the job is attached stays outside it. In practice agents take far longer to start
  children.
- `WindowsLaunch.prepare_argv` (used by `AgentProcess.start` and the version probe): an npm
  `.cmd` shim (`claude.cmd`, `codex.cmd`) is replaced by the `node <script>` it would run, using
  the `node.exe` next to the shim or from PATH. Any other `.cmd` / `.bat` is refused when an
  argument holds a character cmd.exe would act on ("BatBadBut", CVE-2024-24576); the error asks
  for the agent's `.exe`. Prompts go to agents over stdin, so arguments are only flags, a
  model name, a session ID and the working folder.
- `/agents/windows_launch` tests the shim parsing and the argument check on Linux.

**Phase 4: askpass channel (done; Linux verified, Windows not yet built).**

- `PlatformSecurity` (`src/core/util/platform_security.vala`, `win32_security.c`):
  `random_bytes` uses BCryptGenRandom on Windows and `/dev/urandom` elsewhere. On Windows,
  `ensure_private_dir` creates the askpass socket folder with a protected owner-only DACL
  (inherited by the socket file). For an existing folder, it checks that it is a plain folder
  (not a junction) owned by the user, then resets its DACL. On Unix, a folder with loose
  permissions is refused rather than repaired, as before.
- `AskpassServer` uses both: tokens come from `PlatformSecurity.random_bytes`. The `GLib.Random`
  fallback stays for when no CSPRNG is available.
- `PathUtil.git_shell_quote_path` quotes helper paths for the shell git runs them with
  (`GIT_SEQUENCE_EDITOR`, `credential.helper=!...`). On Windows that is Git for Windows' MSYS sh,
  so `\` becomes `/` (`'C:/Program Files/NoGit/bin/nogit-askpass.exe'`).
- No Windows Credential Manager store: Git for Windows ships Git Credential Manager, and NoGit
  leaves credentials to it (phase 1). A second store would compete with it.
- `/core_utils/git_shell_quote_and_random` tests the quoting and the CSPRNG. The 0755-folder
  test in `/credentials` is Unix-only.

**Phase 5: file watcher (done; Linux verified, Windows not yet built).**

- `DirectoryTreeMonitor` on Windows keeps its logic but swaps the operating-system layer:
  - One recursive `ReadDirectoryChangesW` watch on the working tree
    (`src/services/watch/win32_tree_watch.c`) replaces the GFileMonitor per folder. That watch
    uses overlapped I/O on its own thread, delivers events to the main context, and skips
    `.git/`.
  - The per-folder monitors become a set of watched folder names. A change counts only when
    its folder is in the set (`classify_tree_event`), so ignored trees cost nothing beyond the
    drop, as before.
  - No per-folder handles are held, which on Windows would block renaming or deleting those
    folders in other programs.
  - Lost events (buffer overflow) trigger a full status refresh. A failed watch falls back to
    polling.
- Network detection: `/proc/self/mounts` becomes `GetDriveTypeW`/`GetVolumeInformationW`
  (`nogit_win32_fs_type`). Network drives and UNC shares report `"remote"`, which
  `is_network_fs_type` counts as network, so those repositories poll.
- Budget: `/proc/sys/fs/inotify/max_user_watches` becomes a fixed 1,000,000 (`WINDOWS_BUDGET`),
  since watched folders are only names in a set.
- `/services/watcher/tree_event_filter_and_fs_types` tests the event filter and `"remote"` on
  Linux.

**Phase 6: packaging and CI (written; Linux verified, nothing run on Windows yet).**

- `nogit.exe` resources (`data/windows/`): `nogit.ico`, with 9 sizes rendered from the app SVG,
  and an application manifest (Windows 10/11 compatibility, long paths, `asInvoker`).
  `nogit.rc.in` carries the icon, the manifest and version information. `data/meson.build`
  configures it and compiles it with `windows.compile_resources` into the executable.
  The configured script compiles with `llvm-windres`.
- `nogit.exe` stays a GUI-subsystem program. With command-line arguments it attaches to the
  console it was started from (`src/app/win32_console.c`), so `--version`, `--list` and
  `--help` print there. Output that is already redirected (pipe, file) is left alone.
- `GitRunner.default_git_command ()`: with no configured path and no `git` on PATH, Windows
  also tries Git for Windows' standard folders (`%ProgramW6432%`, `%ProgramFiles%`,
  `%LOCALAPPDATA%\Programs`, each with `Git\cmd\git.exe`). The welcome wizard and
  preferences check use the same value.
- `build-aux/windows/bundle.sh` builds a release and installs it into a relocatable folder,
  then adds:
  - the gspawn helpers and `gdbus.exe`;
  - MSYS2's gdk-pixbuf loaders and their cache;
  - GTK's schemas, compiled together with NoGit's;
  - the Adwaita and hicolor icon themes;
  - GTK/GLib catalogs for the languages NoGit ships;
  - every DLL from the MSYS2 prefix that `ldd` reports.

  It then strips the binaries.
- `build-aux/windows/nogit.iss` (Inno Setup 6) is the installer:
  - per user by default, with an option to install for all users;
  - Start menu entry with the AppUserModelID `dev.nogit.NoGit`, and an optional desktop icon;
  - clears the old `bin`/`lib`/`share` folders on upgrade;
  - warns when Git for Windows isn't found.
- `build-aux/windows/ci.sh` is the Windows counterpart of `./ci.sh`:
  - builds with fatal Vala warnings and runs the unit, git, integration and ui suites;
  - smoke-tests the CLI;
  - bundles the app and checks the bundle's layout;
  - runs the bundled `nogit.exe --version`/`--list` with only `System32` on PATH, which proves
    the bundle carries every DLL it needs;
  - builds the installer when `iscc` is found.

  The repository has no hosted CI, so this script is the job. A hosted runner would call it
  after installing the MSYS2 packages listed at its top.
- `tests/meson.build`: the visual baselines and the Linux `install_layout` test don't run on
  Windows.

To check the Windows branches from Linux, rerun the valac commands from
`ninja -t commands src/app/nogit src/askpass/nogit-askpass` with `--define=WINDOWS` instead of
`--define=HAVE_LIBSECRET` and without `--pkg posix`. As of phase 6 they pass with
`--fatal-warnings`. The cross build below goes further: it compiles and links everything,
`win32_*.c` included.

### Cross-compiling on Linux (Docker)

`build-aux/windows/cross/` builds the Windows app and its installer on Linux, without Windows.
Wine runs only the installer compiler:

```bash
build-aux/windows/cross/docker-build.sh
```

That builds the `nogit-win-cross` image (once) and runs it on the source tree. The output
lands in `build-win-cross/`: `src/app/nogit.exe` and the test programs from a debug build with
fatal Vala warnings, then `bundle/` from a release build, then `nogit-<version>-setup.exe`.
Pass `--bundle` to stop before the installer. Without membership of the docker group, run it
with `sudo`: the container still runs as you, so the output stays yours.

How it works:

- `msys2-sysroot.py` downloads MSYS2's own UCRT64 packages (`packages.txt` plus their
  dependencies, each checked against the repository's SHA-256) and unpacks them into a
  sysroot. These are the same GTK DLLs an MSYS2 build uses.
- `cross-build.sh` writes a Meson cross file:
  - host clang and lld targeting `x86_64-w64-windows-gnu`, with `--sysroot` set to the
    MSYS2 prefix;
  - `llvm-windres` for the resource script;
  - native `valac`, with the sysroot's `.vapi` files first.

  It then builds. With `--bundle`, it also runs `bundle.sh` in cross mode
  (`NOGIT_CROSS_SYSROOT`), which installs into the bundle folder and finds DLLs through
  `llvm-objdump` import tables, the same way as in MSYS2.
- MSYS2 writes `loaders.cache` when gdk-pixbuf is installed, so a sysroot has none, and the
  loaders can't be queried without running Windows code. The cross bundle writes the one
  entry GTK needs, for librsvg's SVG loader, with the module path relative to the install
  root. Relative paths resolve there because MSYS2's gdk-pixbuf is relocatable (see
  `build_module_path` in `gdk-pixbuf-io.c`). GTK 4 loads PNG, JPEG and TIFF itself, so the
  other loaders are left out of the cross bundle.
- With `--installer`, `cross-build.sh` runs Inno Setup's `ISCC.exe` (`NOGIT_ISCC`) under Wine
  on `build-aux/windows/nogit.iss`, the same script `ci.sh` uses. Wine wants a prefix owned by
  whoever runs it, so each build makes a temporary one and removes it afterwards
  (`NOGIT_WINEPREFIX` keeps one between builds instead).
- The `Dockerfile` (Arch Linux) bakes the sysroot and Inno Setup into the image, so container
  builds run offline and repeat until the image is rebuilt (`docker build --no-cache` to update
  the MSYS2 packages):
  - Inno Setup 6 (pinned version and SHA-256, from the GitHub release) is installed once,
    silently, under Wine and Xvfb.
  - Only its program folder is kept, in `/opt/innosetup`, since `ISCC.exe` needs no registry
    entries.
  - The Arch side is pinned: the base image by digest, and its packages by an Arch Linux
    Archive snapshot date (`ARCH_SNAPSHOT`). Moving them is a deliberate edit; the MSYS2
    packages are not pinned (MSYS2 keeps no dated snapshots of its database).

  Without Docker, run `cross-build.sh` directly; it needs the host tools its header lists.

Tests still need Windows (`build-aux/windows/ci.sh`). The cross build only compiles them.

Verified on Linux, both by running `cross-build.sh --bundle` directly and with
`docker-build.sh` (Docker, `--installer`):

- everything compiles and links;
- every import of every exe and DLL in the bundle resolves either inside the bundle or to a
  Windows system DLL;
- `nogit.exe` is a GUI-subsystem program and carries its icon, manifest and version
  resources;
- the container's output is owned by the user who ran it, sudo or not;
- `nogit-<version>-setup.exe` (about 22 MB) is built, with NoGit's icon and version
  information.

Neither the app nor the installer has run on Windows yet.

The cross build found two Windows problems, both in tests: `FileUtils.symlink` (now the
`make_symlink` helper in `tests/support/repo_builder.vala`, which uses `CreateSymbolicLinkW`
and needs Developer Mode on Windows) and `Process.exit_status` (POSIX `WEXITSTATUS`).

### Building on Windows (untested)

In an MSYS2 UCRT64 shell:

```bash
pacman -S --needed git mingw-w64-ucrt-x86_64-{toolchain,meson,ninja,vala,pkgconf,gtk4,libgee,json-glib,gettext,libxml2,librsvg,adwaita-icon-theme,python}
```

```bash
build-aux/windows/ci.sh
```

That builds and tests the app, then writes the bundle to `build-win/bundle/` and, with Inno
Setup 6 installed, the installer to `build-win/nogit-<version>-setup.exe`. Use
`build-aux/windows/bundle.sh` alone for just the bundle.

Git for Windows is needed at run time and is not bundled. NoGit finds it on PATH or in its
standard folders, or it can be set in the welcome wizard.

## Remaining phases

2. ~~Path canonicalization~~: done, see above. Still to check on Windows: whether `RepoInfo`
   paths built from git's `C:/...` output need `canonical_path` before display, and whether
   pathspecs NoGit builds from user input ever contain `\`.
3. ~~Agent process tree~~: done, see above. Still to check on Windows: that both the native
   `claude.exe` and npm installs start and stop cleanly, and that a stopped agent leaves no
   `node.exe` behind.
4. ~~Askpass and credentials~~: done, see above. Still to check on Windows: that GIO's AF_UNIX
   `GSocketService` works for the askpass socket (Windows 10 1803+), and that an HTTPS push
   prompts through NoGit's dialog and an SSH host-key question reaches it. Socket paths are
   limited to 107 bytes: when `%TEMP%\nogit` is too deep (long user name, redirected `%TEMP%`),
   the socket goes in `%USERPROFILE%\.nogit`, and if that is too deep as well, NoGit says so.
5. ~~File watcher~~: done, see above. Still to check on Windows:
   - that edits, new folders, renames and deletes refresh the views;
   - that a large checkout (`git checkout` of many files) overflows into one refresh, not a
     stall;
   - that the root watch doesn't stop the repository folder itself from being renamed or moved.

   `RepositoryWatcher` still puts GFileMonitors on folders inside `.git` (refs, logs, modules),
   which could get the same single-watch treatment if they block renames.
6. ~~Packaging and CI~~: written, see above. The first Windows run is the real test of the
   whole port. Run `build-aux/windows/ci.sh` and expect fixes in:
   - the `win32_*.c` helpers, which now compile and link (cross build) but have never run;
   - tests that assume POSIX paths or shells;
   - the bundle's DLL list.

   Also check:
   - that the installed app shows its icon in Explorer, the taskbar and Alt+Tab;
   - that it starts with no console window and finds its schemas, icons and translations;
   - that `nogit --list` prints in cmd and PowerShell;
   - that a per-user install, an upgrade and an uninstall work.

   Code signing (Authenticode) isn't set up, so SmartScreen will warn about the installer.

Things to test along the way: CRLF content (`core.autocrlf=true`) in hunk staging and in the
conflict solver; and the cost of git spawns, which is much higher on Windows.
