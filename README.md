<p align="center">
  <img src="icons/hicolor/scalable/apps/dev.nogit.NoGit.svg" width="96" alt="NoGit icon">
</p>

<h1 align="center">NoGit</h1>

<p align="center">
  A fast, native desktop Git client for Linux and Windows.<br>
  See your history, stage exactly what you want, and resolve conflicts without leaving the window.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="#features">Features</a> ·
  <a href="docs/user-guide.md">User guide</a>
</p>

![The Log window: branches, commit graph, commit details and a side-by-side diff](docs/screenshots/log.png)

Current status: **1.0.0 beta**

## Features

<sub>The screenshots show the open source [PowerShell](https://github.com/PowerShell/PowerShell) repository with a few example branches, edits and agent conversations added. NoGit is not affiliated with PowerShell.</sub>

### See your whole history

The commit graph shows branches, tags and merges in color. Click a commit to see its files and changes. Filter by message, author or commit ID, and right-click a commit for more actions. Very large repositories (100,000+ commits) load as you scroll.

### Stage and commit exactly what you want

See changed files, their differences and the commit box side by side. Stage whole files or single blocks of changes, amend the last commit, and push in the same step.

![The Working Tree window: changed files, differences, commit box and branch journal](docs/screenshots/working-tree.png)

Need finer control? The **Index Editor** shows the last commit, the staged version and your working copy next to each other.

![The Index Editor with three versions of a file side by side](docs/screenshots/index-editor.png)

### Resolve conflicts visually

The **Conflict Solver** puts your version on the left, the incoming version on the right and the result in the middle. Take either side, take both, or edit the result by hand.

![The Conflict Solver with current, merged and incoming versions](docs/screenshots/conflict-solver.png)

### Compare and edit

Compare versions of a file with changed words highlighted. You can edit the working copy right in the comparison, with find and replace.

![The Compare window with changed words highlighted](docs/screenshots/compare.png)

### Find out where a line came from

**Blame** shows who last changed each line, and when. **Investigate** goes further: select some lines to find earlier versions of them, even if they were moved or copied from somewhere else.

![The Investigate window showing line authors and possible origins](docs/screenshots/investigate.png)

### Work on two branches at once

A Git *worktree* is a second folder of the same repository with another branch checked out. NoGit creates, color-codes, switches and safely removes worktrees, so there is no need to stash your work to look at another branch.

<p align="center">
  <img src="docs/screenshots/new-worktree.png" width="560" alt="The New Worktree dialog">
</p>

### Work with AI agents, if you want to

Run Claude Code or Codex (experimental) from inside NoGit. Each conversation works in its own separate folder and branch, so you can review the result before merging it back.

AI features are **off by default**. NoGit asks for confirmation before the first session, showing the exact command. [More about AI and privacy](docs/user-guide.md#ai-agents--privacy-defaults).

![The Agents view with an example conversation](docs/screenshots/agents.png)

### And the rest of your Git work

- Clone, fetch, pull, push and sync
- Merge, rebase, cherry-pick and revert, plus interactive rebase to reorder, combine or reword commits
- Branches, tags, stashes and Git-Flow
- Submodules, with warnings before you lose or forget to push work
- Repositories organized into groups
- Panels you can rearrange, toolbars you can customize, and your choice of fonts

## Install

Download the file for your system from the [Releases page](../../releases).

| System | What to download | How to install |
|---|---|---|
| Windows 10 or later | `-setup.exe` | Run it. You also need [Git for Windows](https://git-scm.com/download/win). |
| Debian 13, Ubuntu 24.04 | `.deb` for your version | `sudo apt install ./<file>.deb` |
| Fedora | `.rpm` | `sudo dnf install ./<file>.rpm` |
| Arch, Manjaro | `.pkg.tar.zst` | `sudo pacman -U <file>.pkg.tar.zst` |

NoGit needs Git 2.38 or newer. The Linux packages install Git for you.

Using another system, or want a Flatpak? See [building from source](docs/development.md#install).

## Getting started

1. **Start NoGit.** A short setup asks for your preferred window style and which Git program to use.
2. **Open a repository.** Use **Repository → Open…** (`Ctrl+O`) for a folder on your computer, or **Repository → Clone…** (`Ctrl+Shift+N`) to download one.
3. **Make a commit.** Choose **Window → Working Tree Window**, select the changed files, press `Ctrl+S` to stage them, write a message and press `Ctrl+Enter`.
4. **Share it.** Press **Push** in the toolbar.

### Pick the window that suits you

Switch at any time from the **Window** menu. Your repository stays open.

| Window | Best for |
|---|---|
| **Log** (default) | Exploring history and branches |
| **Working Tree** | Reviewing, staging and committing changes |
| **Standard** | One window with Local Files, History and Agents tabs |

### Handy shortcuts

| Shortcut | Action |
|---|---|
| `Ctrl+S` / `Ctrl+U` | Stage / unstage the selected files |
| `Ctrl+Enter` | Commit |
| `Ctrl+Shift+F` | Fetch |
| `Ctrl+Shift+P` / `Ctrl+Shift+U` | Pull / push |
| `Ctrl+B` | New branch |
| `Ctrl+Alt+W` | Switch worktree |
| `F7` / `F8` | Next change / next conflict |
| `F1` | Show all shortcuts |

## Learn more

- [User guide](docs/user-guide.md): windows, worktrees, submodules, AI and privacy
- [Development guide](docs/development.md): requirements, building, testing and packaging
- [Architecture](docs/architecture.md): how the code is organized
- [Contributing](CONTRIBUTING.md): how to help

## License

GPL-3.0-or-later
