# Manual Release Smoke Test

Run these steps interactively on a real clone with a configured upstream remote before tagging a release.

1. Run `nogit --version` and verify it prints the release version and git commit.
2. Clear or point `XDG_CONFIG_HOME` at an empty temp dir and launch `nogit`: verify the 3-step Welcome Wizard opens cleanly without warnings.
3. Complete the Welcome Wizard picking Standard mode and verifying config persistence.
4. Open a real repository with remotes via **Repository → Open…** (`Ctrl+O`) and confirm all panels populate asynchronously.
5. Verify **Preferences…** (`Ctrl+,`) opens, toggle a setting (e.g. diff context lines), close and reopen to verify GSettings persistence.
6. Verify **Window → Log Window** (`Ctrl+Shift+L`) renders the commit graph cleanly with smooth wheel and arrow-key scrolling through 500+ commits.
7. In Log Graph, type into Filter (`Ctrl+F`) to filter by subject or SHA, then click **HEAD** to snap back to HEAD.
8. Switch to **Working Tree Window** (`Ctrl+Shift+T`): modify a tracked file (two hunks) and create a new untracked file.
9. Select an unstaged file, stage one hunk from the diff toolbar (`Ctrl+H`), then stage the remaining file changes with `Ctrl+S` (and test `Ctrl+U` unstage).
10. Focus the Commit box, type a commit message, and press `Ctrl+Return` to commit directly cleanly.
11. Enable **Amend**, verify the previous commit message is pre-filled, modify it, and commit again; test pre-commit hook failure retry banner with a failing hook.
12. Create a new branch (`Ctrl+B`), switch to it, check `Ctrl+I` (**Investigate…**), and delete an unused branch.
13. Save a stash, inspect its diff in **Branches / Stashes**, apply and drop it cleanly.
14. Open **Repository → Repository Settings…** (`Ctrl+Shift+S`), verify remotes, user identity, and Submodules (if any) display accurately.
15. Test **Remote → Fetch** (`Ctrl+Shift+F`), **Pull…** (`Ctrl+Shift+P`), and **Push…** (`Ctrl+Shift+U`), triggering `nogit-askpass` over SSH/HTTPS against a remote.
16. Trigger a real merge conflict between two branches and verify the in-progress **Conflict Banner** appears across all open windows.
17. Open **Conflict Solver** (`Ctrl+Shift+K`), jump through conflicts with `F8` / `Shift+F8`, resolve with `Ctrl+Alt+Left` / `Right` / manual edit, and save (`Ctrl+S`).
18. Verify all-resolved banner appears, click **Continue**, and confirm merge finishes cleanly.
19. Open **Compare Editor** (`Ctrl+Shift+D`) and edit/save changes to disk with live reload confirmation.
20. Open **Index Editor** (`Ctrl+Shift+E`) to stage/unstage individual lines and verify Working Tree updates live.
21. Run **Branch → Interactive Rebase…**, reorder/squash a commit, and confirm `nogit-askpass sequence-editor` applies cleanly.
22. Run **Blame** on a renamed multi-commit file and verify age/author highlighting and parent-commit jump (`Alt+Up`).
23. Open **AI Agents** (`Ctrl+Shift+A`) (if `claude` or `codex` is enabled in Preferences), verify confirmation prompt shows exact worktree & command, start a session and check diff/merge-back.
24. Press `Ctrl+?` / `F1` to open **Keyboard Shortcuts**, filter by `"conflict"`, verify entries update live, then close with `Escape`.
25. Open **Help → About NoGit** and close windows with `Ctrl+W` / quit with `Ctrl+Q`, checking zero lingering background tasks or GTK errors in stderr.
26. **Setup once (Stage 11):** with a fresh settings state (`dconf reset -f /dev/nogit/`), start `./nogit`, close the welcome wizard with its window's close button, and start again: the wizard does not appear again (the last repository or the start window does). Then run **Preferences → Run Setup Again…** and close the wizard: no other window opens.
27. **Startup (Stage 12):** open a repository, quit and start: that repository's main window opens directly. Rename the folder, start again: the start window appears with the banner naming the reason. (The missing-repository case needs the real git backend; the demo backend opens any path.)
28. **Switch in place (Stage 11):** in a Log window, activate another repository in the Repositories panel: the same window changes, its title and panels follow, and the current row has the accent bar. Ctrl+Return on another row opens a second window.
29. **Busy guard (Stage 11):** start a push, then switch repositories from the panel: the "Operation in Progress" choice appears, and "Open in New Window" opens the other repository. Cancel leaves the window as it was.
30. **Drafts (Stage 11):** type a commit message in Working Tree, switch to another repository and back: the message is still there.
31. **Tool windows (Stage 11):** open **Blame** on a file, then switch the main window: Blame stays on the old repository, and its title names the file and that repository.
32. **Window type in place (Stage 11.8):** in a Log window, choose **Window → Working Tree Window**: the same window becomes Working Tree, with no second window. Choose **Window → Standard Window**, switch to Local Files, go back to Log and then to Standard: Local Files comes back, with its title. Ctrl+Alt+N opens a second Log window on the same repository; choosing **Window → Working Tree Window** in it changes only that window.
33. **Worktrees panel:** in a Log window, open the **Worktrees** tab next to Branches: the main worktree is listed in blue with its branch. In a Standard History window it is a tab next to Branches too.
34. **New worktree, each mode:** from **Repository → New Worktree…**, create one with **New Branch** (check the `git worktree add -b …` preview and the suggested `../<repo>-<branch>` folder), one with **Existing Branch** on a remote branch (a local tracking branch is made), and one with **Commit or Tag** on a tag (detached). Use "Stay here", "Switch this window to it" and "Open in new window" once each, and check each folder exists with the right branch (`git worktree list`). Drag a local branch from the Branches panel onto the Worktrees panel: the panel is outlined while you hover, and the dialog opens on **Existing Branch** with that branch; dragging HEAD does nothing.
35. **Copy files and color:** in **Repository Settings → Worktrees**, add `.env` and pick a default color. Create an untracked `.env`, create another worktree: the option to copy untracked files is shown, `.env` is copied, and the new worktree has the chosen color.
36. **Switch in place and in a new window:** open **Repository → Switch Worktree…** (`Ctrl+Alt+W`), filter by a folder name, press Enter: the same window shows that worktree, and the title names its folder. Press `Ctrl+Alt+W` again and Ctrl+Enter on another row: a second window opens on it. The status bar chip and the switcher button show each worktree's color.
37. **Marks:** in the Branches panel, a branch open in another worktree shows that worktree's color dot and folder, and the checked-out branch says "here". In the graph its pill has a small colored folder and the HEAD pill a dot; hovering the pill says "Checked out in <folder>".
38. **Handoff:** check out (double-click) a branch that is open in another worktree: the dialog offers **Switch to <folder>**, **Open in New Window** and **Check Out Detached Here** instead of git's error. Tick "Always switch without asking", use it, then restore it with **Preferences → User Interface → Restore all confirmation dialogs**.
39. **Remove a dirty worktree:** modify a file in a linked worktree, then **Remove Worktree…** it from the Worktrees panel while this window shows it: the dialog lists the changed file, the unpushed line and where the window goes. Use **Stash them first**, then remove with "Also delete branch …" ticked: the window moves to the main worktree, the folder and branch are gone, and the stash is in the Stashes list.
40. **Prune and Repositories panel:** delete a linked worktree's folder by hand: it shows as missing, and **Prune (1)** removes it after naming it. In the Repositories panel the remaining worktrees are listed under their repository; **Repository → Open…** on a linked worktree folder adds no second entry.

