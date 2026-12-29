# NoGit User Guide

Detailed notes on windows, worktrees, submodules and AI agents. For an overview with screenshots, see the [README](../README.md).

## Setup and switching repositories

- **Setup runs once.** The welcome wizard appears on the first start. Finishing, skipping or closing it saves the choices (window style, theme, Git executable). **Preferences → User Interface → Run Setup Again…** opens it again without changing the first-run result.
- **Start-up.** NoGit opens the last used repository directly. With no repository to open, the start window appears, with **Repository → Open…**, **Clone…** and **Init…** and the reason when a repository failed to open.
- **Repository menu.** **Open…**, **Clone…**, **Init…** and **Add Group…** are in the Repository menu of every window. **Open…** (`Ctrl+O`) in a main window shows the chosen repository in that window.
- **Switch in place.** Choosing another repository in the Repositories panel shows it in the same window. Ctrl+double-click or Ctrl+Return in the panel, and **Open in New Window** in the menus, open a second window instead.
- **Standard window.** The repository button at the top shows the repository and branch; its popover lists recent repositories.
- **Window type in place.** **Window → Standard / Log / Working Tree** changes the current window to that type, on the same repository. No second window opens. The Standard page you left, and the Log repositories filter, come back when you return. **Window → New Window** (`Ctrl+Alt+N`) opens another window of the same type.

## Worktrees

A linked worktree is a second folder of the same repository with its own branch checked out, so two branches can be open at once.

- **Switcher.** **Repository → Switch Worktree…** (`Ctrl+Alt+W`), the button next to the repository button in the Standard window, or the "Worktree: <folder>" chip in the status bar opens a list of every worktree with its branch, folder, changed files, ahead/behind and badges (AGENT, missing, locked). Enter switches this window to it; Ctrl+Enter opens it in a new window. Its footer has **New Worktree…** and **Prune Stale**.
- **Colors.** Each worktree has a color (the main worktree is blue). It shows in the switcher, the status bar chip, the Worktrees and Repositories panels, the Branches panel (a dot and the folder after a branch open elsewhere, "here" for this one) and the graph and journal pills (a folder mark on a branch open in another worktree, a dot on HEAD). Colors are kept in the repository's git config, so every window agrees. **Change Color** is in the worktree menus. With more than one worktree, the window title also names the worktree's folder.
- **Worktrees panel.** A tab next to Branches in the Log, Working Tree and Standard History windows. It has **New Worktree…**, **Prune (n)** and a filter. Double-click or Return switches; Ctrl+double-click or Ctrl+Return opens a new window. The right-click menu has Switch Here, Open in New Window, Reveal in File Manager, Rename / Move…, Change Color, Lock… / Unlock and Remove Worktree…. The Repositories panel lists worktrees under their repository too (the **Group by Worktree** toggle turns that off); opening a linked worktree folder never adds a second repository entry.
- **New Worktree.** From **Repository → New Worktree…**, the Worktrees panel, the switcher, a branch's **Check Out in New Worktree…** (or dragging the branch from the Branches panel onto the Worktrees panel) or a commit's **New Worktree from Here…**. Three modes: a new branch, an existing branch (a remote branch gets a local tracking branch), or a commit or tag (detached). The folder is suggested, a color picked, submodules can be initialised, and untracked files such as `.env` copied. It shows the exact `git worktree add` command, and then switches this window, opens a new one, or stays.
- **Check-out handoff.** Checking out a branch that is open in another worktree offers **Switch to <folder>**, **Open in New Window** or **Check Out Detached Here** instead of git's error. "Always switch without asking" can be undone with **Preferences → User Interface → Restore all confirmation dialogs**.
- **Safe removal.** **Remove Worktree…** lists the changed and untracked files that would be lost (with **Stash them first**), says whether the branch has commits on no remote, can also delete the branch and its remote branch, and says where this window goes when it shows the removed worktree. Locked worktrees can be unlocked first; agent worktrees are removed through their agent session.
- **Settings.** **Preferences → Commands → Worktrees**: new worktrees go next to the repository (`{repo}-{branch}`, the pattern can be changed) or into one folder (`~/worktrees/<repo>/<branch>` by default), and what to do after creating one. **Repository Settings → Worktrees**: the untracked files to copy into new worktrees (one pattern per line) and the default color.

## Submodules

- **Recursive panel & lazy status:** The Repositories panel displays nested repository groups, registered repositories, and recursive submodules with branch/tag/describe/uninitialised labels, bold dirty indicators (lazy-loaded in parallel for nested trees), and one-click open/focus.
- **Safety & sync:** Head-moving submodule operations run a detached-work guard (`status` + unreachable commits with one-click branch creation); out-of-sync pointers after switch, pull, or watcher updates show an inline banner governed by **Preferences → Commands → Submodules**; pushing warns before pushing pointers to submodule commits not yet on any remote-tracking branch.
- **Diffs, conflicts, settings, and agents:** Mode-`160000` pointer changes render structured commit cards ("Brings in" / "Drops") and a dedicated **Conflict Solver** submodule resolution page with a Commit Picker; **Repository Settings → Submodules** manages URLs, tracked branches, sync, and two-step removal; **Add Submodule** clones with Stage 6 credentials; AI agent worktrees optionally initialise submodules recursively on creation.

## AI Agents & Privacy Defaults

- **Off by default:** Both AI providers (`claude` for Claude Code and `codex` for experimental Codex CLI) are disabled until explicitly turned on in **Preferences → AI Integration**. While disabled, NoGit never spawns provider binaries.
- **Explicit consent:** Starting the first agent session or triggering a prompt preset (including Commit Dialog **Generate…**, which uses staged diffs only) displays a confirmation showing the exact command, working directory, or diff size and file list (capped at 200 KiB; binary files send filename only). `Full Access` sandbox mode requires confirmation on every turn (both composer turns and worktree presets).
- **Worktree isolation & cleanup:** Sessions always execute inside their own linked git worktree on a `nogit/agent/<slug>-<id>` branch rather than the user's main working tree. Deleting a session refuses to force-remove dirty worktrees or unmerged branches without a separate explicit confirmation naming them.
- **Scrubbed environment:** Provider subprocesses strip `NOGIT_*`, `GIT_ASKPASS`, `SSH_ASKPASS`, `SSH_ASKPASS_REQUIRE`, `GIT_EDITOR`, and `GIT_SEQUENCE_EDITOR` and set `GIT_TERMINAL_PROMPT=0` (while preserving normal SSH agent variables such as `SSH_AUTH_SOCK` so authorized pushes work), and clear `agent_transcripts` on demand in **Preferences → Privacy**.
