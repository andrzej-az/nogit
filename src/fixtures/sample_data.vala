namespace NoGit.Fixtures {

    public class RepoEntry : GLib.Object {
        public string id { get; private set; }
        public string name { get; private set; }
        public string branch { get; private set; }
        public string tracking { get; private set; }
        public int ahead { get; private set; }
        public int behind { get; private set; }
        public string path { get; private set; }
        public string group { get; private set; }
        public bool favorite { get; private set; }
        public bool active { get; private set; }
        public string status { get; private set; }
        public string url { get; private set; }

        public RepoEntry (
            string id,
            string name,
            string branch,
            string tracking,
            int ahead,
            int behind,
            string path,
            string group,
            bool favorite,
            bool active,
            string status,
            string url
        ) {
            this.id = id;
            this.name = name;
            this.branch = branch;
            this.tracking = tracking;
            this.ahead = ahead;
            this.behind = behind;
            this.path = path;
            this.group = group;
            this.favorite = favorite;
            this.active = active;
            this.status = status;
            this.url = url;
        }
    }

    public class BranchEntry : GLib.Object {
        public string name { get; private set; }
        public string short_name { get; private set; }
        public string sha { get; private set; }
        public int lane { get; private set; }
        public string color { get; private set; }
        public bool is_head { get; private set; }
        public bool checked { get; private set; }
        public string tracking { get; private set; }
        public int ahead { get; private set; }
        public int behind { get; private set; }
        public string mapped_tilde { get; private set; }
        public string group { get; private set; }
        public bool same_state { get; private set; }
        public string branch { get; private set; }
        public string ref_name { get; private set; }
        public string action { get; private set; }
        public string subject { get; private set; }
        public string age { get; private set; }

        public BranchEntry (
            string name,
            string sha = "",
            int lane = 0,
            string color = "#4FA4D8",
            bool is_head = false,
            bool checked = true,
            string tracking = "",
            int ahead = 0,
            int behind = 0,
            string mapped_tilde = "",
            string short_name = "",
            string group = "",
            bool same_state = false,
            string branch = "",
            string ref_name = "",
            string action = "",
            string subject = "",
            string age = ""
        ) {
            this.name = name;
            this.short_name = short_name;
            this.sha = sha;
            this.lane = lane;
            this.color = color;
            this.is_head = is_head;
            this.checked = checked;
            this.tracking = tracking;
            this.ahead = ahead;
            this.behind = behind;
            this.mapped_tilde = mapped_tilde;
            this.group = group;
            this.same_state = same_state;
            this.branch = branch;
            this.ref_name = ref_name;
            this.action = action;
            this.subject = subject;
            this.age = age;
        }
    }

    public class RefPill : GLib.Object {
        public string label { get; private set; }
        public string kind { get; private set; }

        public RefPill (string label, string kind) {
            this.label = label;
            this.kind = kind;
        }
    }

    public class FileEntry : GLib.Object {
        public string name { get; private set; }
        public string relative_dir { get; private set; }
        public string path { get; private set; }
        public string state { get; private set; }
        public bool staged { get; private set; }
        public string icon_name { get; private set; }

        public FileEntry (
            string name,
            string state,
            string relative_dir,
            string path = "",
            bool staged = false,
            string icon_name = ""
        ) {
            this.name = name;
            this.state = state;
            this.relative_dir = relative_dir;
            this.path = path;
            this.staged = staged;
            this.icon_name = icon_name;
        }
    }

    public class CommitDialogFile : GLib.Object {
        public string name { get; private set; }
        public string relative_dir { get; private set; }
        public string path { get; private set; }
        public string state { get; private set; }
        public bool staged { get; private set; }
        public string icon_name { get; private set; }
        public bool checked { get; set; }

        public CommitDialogFile (
            string name,
            string relative_dir,
            string path,
            string state,
            bool staged,
            string icon_name,
            bool checked = true
        ) {
            this.name = name;
            this.relative_dir = relative_dir;
            this.path = path;
            this.state = state;
            this.staged = staged;
            this.icon_name = icon_name;
            this.checked = checked;
        }
    }

    public class GraphCommit : GLib.Object {
        public string sha { get; private set; }
        public Gee.ArrayList<string> parents { get; private set; }
        public int lane { get; private set; }
        public bool is_head { get; private set; }
        public bool selected { get; private set; }
        public Gee.ArrayList<RefPill> refs { get; private set; }
        public string? ci_status { get; private set; }
        public string author { get; private set; }
        public string initials { get; private set; }
        public string timestamp { get; private set; }
        public string subject { get; private set; }
        public string message { get; private set; }
        public Gee.ArrayList<FileEntry> files { get; private set; }

        public GraphCommit (
            string sha,
            string[] parents,
            int lane,
            bool is_head,
            bool selected,
            RefPill[] refs,
            string? ci_status,
            string author,
            string initials,
            string timestamp,
            string subject,
            string message,
            FileEntry[] files
        ) {
            this.sha = sha;
            this.parents = new Gee.ArrayList<string> ();
            foreach (string p in parents) {
                this.parents.add (p);
            }
            this.lane = lane;
            this.is_head = is_head;
            this.selected = selected;
            this.refs = new Gee.ArrayList<RefPill> ();
            foreach (var r in refs) {
                this.refs.add (r);
            }
            this.ci_status = ci_status;
            this.author = author;
            this.initials = initials;
            this.timestamp = timestamp;
            this.subject = subject;
            this.message = message;
            this.files = new Gee.ArrayList<FileEntry> ();
            foreach (var f in files) {
                this.files.add (f);
            }
        }
    }

    public class JournalCommit : GLib.Object {
        public string sha { get; private set; }
        public string state { get; private set; }
        public bool is_head { get; private set; }
        public bool is_origin { get; private set; }
        public string author { get; private set; }
        public string initials { get; private set; }
        public string timestamp { get; private set; }
        public string subject { get; private set; }
        public Gee.ArrayList<RefPill> refs { get; private set; }
        public bool selected { get; private set; }

        public JournalCommit (
            string sha,
            string state,
            bool is_head,
            bool is_origin,
            string author,
            string initials,
            string timestamp,
            string subject,
            RefPill[] refs,
            bool selected = false
        ) {
            this.sha = sha;
            this.state = state;
            this.is_head = is_head;
            this.is_origin = is_origin;
            this.author = author;
            this.initials = initials;
            this.timestamp = timestamp;
            this.subject = subject;
            this.refs = new Gee.ArrayList<RefPill> ();
            foreach (var r in refs) {
                this.refs.add (r);
            }
            this.selected = selected;
        }
    }

    public class DiffLine : GLib.Object {
        public int line_no { get; private set; }
        public string kind { get; private set; }
        public string text { get; private set; }

        public DiffLine (int line_no, string kind, string text) {
            this.line_no = line_no;
            this.kind = kind;
            this.text = text;
        }
    }

    public class RibbonSpec : GLib.Object {
        public double left_start { get; private set; }
        public double left_end { get; private set; }
        public double right_start { get; private set; }
        public double right_end { get; private set; }
        public string kind { get; private set; }
        public string? glyph { get; private set; }
        public double y { get; private set; }
        public double h { get; private set; }

        public RibbonSpec.diff (
            double left_start,
            double left_end,
            double right_start,
            double right_end,
            string kind,
            string? glyph = null
        ) {
            this.left_start = left_start;
            this.left_end = left_end;
            this.right_start = right_start;
            this.right_end = right_end;
            this.kind = kind;
            this.glyph = glyph;
            this.y = left_start;
            this.h = left_end - left_start;
        }

        public RibbonSpec.marker (double y, double h, string kind) {
            this.y = y;
            this.h = h;
            this.left_start = y;
            this.left_end = y + h;
            this.right_start = y;
            this.right_end = y + h;
            this.kind = kind;
            this.glyph = null;
        }
    }

    public class ConflictPaneSide : GLib.Object {
        public string title { get; private set; }
        public string sha { get; private set; }
        public Gee.ArrayList<DiffLine> lines { get; private set; }
        public string text { get; private set; }

        public ConflictPaneSide (string title, string sha, Gee.ArrayList<DiffLine> lines) {
            this.title = title;
            this.sha = sha;
            this.lines = lines;
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < lines.size; i++) {
                if (i > 0) {
                    sb.append_c ('\n');
                }
                sb.append (lines.get (i).text);
            }
            this.text = sb.str;
        }
    }

    public class ConflictPaneData : GLib.Object {
        public string file { get; private set; }
        public ConflictPaneSide ours { get; private set; }
        public ConflictPaneSide working { get; private set; }
        public ConflictPaneSide theirs { get; private set; }

        public ConflictPaneData (
            string file,
            ConflictPaneSide ours,
            ConflictPaneSide working,
            ConflictPaneSide theirs
        ) {
            this.file = file;
            this.ours = ours;
            this.working = working;
            this.theirs = theirs;
        }
    }

    public class AgentMessage : GLib.Object {
        public string role { get; private set; }
        public string content { get; private set; }
        public string timestamp { get; private set; }

        public AgentMessage (string role, string content, string timestamp = "") {
            this.role = role;
            this.content = content;
            this.timestamp = timestamp;
        }
    }

    public class AgentSession : GLib.Object {
        public string id { get; private set; }
        public string repo { get; private set; }
        public string provider { get; private set; }
        public string title { get; private set; }
        public string branch { get; private set; }
        public string status { get; private set; }
        public string model { get; private set; }
        public string effort { get; private set; }
        public string sandbox { get; private set; }
        public string worktree { get; private set; }
        public string launch_params { get; private set; }
        public Gee.ArrayList<string> bash_commands { get; private set; }
        public Gee.ArrayList<string> tool_uses { get; private set; }
        public string markdown_output { get; private set; }
        public Gee.ArrayList<AgentMessage> messages { get; private set; }

        public AgentSession (
            string id,
            string repo,
            string provider,
            string title,
            string branch,
            string status,
            string model,
            string effort,
            string sandbox,
            string worktree,
            string launch_params,
            string[] bash_commands,
            string[] tool_uses,
            string markdown_output,
            AgentMessage[]? messages = null
        ) {
            this.id = id;
            this.repo = repo;
            this.provider = provider;
            this.title = title;
            this.branch = branch;
            this.status = status;
            this.model = model;
            this.effort = effort;
            this.sandbox = sandbox;
            this.worktree = worktree;
            this.launch_params = launch_params;
            this.bash_commands = new Gee.ArrayList<string> ();
            foreach (string cmd in bash_commands) {
                this.bash_commands.add (cmd);
            }
            this.tool_uses = new Gee.ArrayList<string> ();
            foreach (string tu in tool_uses) {
                this.tool_uses.add (tu);
            }
            this.markdown_output = markdown_output;
            this.messages = new Gee.ArrayList<AgentMessage> ();
            if (messages != null) {
                foreach (var msg in messages) {
                    this.messages.add (msg);
                }
            } else {
                this.messages.add (new AgentMessage ("assistant", markdown_output));
            }
        }
    }

    public class BlameLine : GLib.Object {
        public int line_no { get; private set; }
        public string sha { get; private set; }
        public string status { get; private set; }
        public string author { get; private set; }
        public string initials { get; private set; }
        public string date { get; private set; }
        public double age_norm { get; private set; }
        public string code { get; private set; }
        public string commit_subject { get; private set; }

        public BlameLine (
            int line_no,
            string sha,
            string status,
            string author,
            string initials,
            string date,
            double age_norm,
            string code,
            string commit_subject
        ) {
            this.line_no = line_no;
            this.sha = sha;
            this.status = status;
            this.author = author;
            this.initials = initials;
            this.date = date;
            this.age_norm = age_norm;
            this.code = code;
            this.commit_subject = commit_subject;
        }
    }

    public class InvestigateCandidate : GLib.Object {
        public string similarity { get; private set; }
        public int similarity_pct { get; private set; }
        public string sha { get; private set; }
        public string author { get; private set; }
        public string initials { get; private set; }
        public string date { get; private set; }
        public string file_path { get; private set; }
        public string line_range { get; private set; }
        public string commit_subject { get; private set; }
        public string snippet_old { get; private set; }
        public string snippet_new { get; private set; }

        public InvestigateCandidate (
            string similarity,
            int similarity_pct,
            string sha,
            string author,
            string initials,
            string date,
            string file_path,
            string line_range,
            string commit_subject,
            string snippet_old,
            string snippet_new
        ) {
            this.similarity = similarity;
            this.similarity_pct = similarity_pct;
            this.sha = sha;
            this.author = author;
            this.initials = initials;
            this.date = date;
            this.file_path = file_path;
            this.line_range = line_range;
            this.commit_subject = commit_subject;
            this.snippet_old = snippet_old;
            this.snippet_new = snippet_new;
        }
    }

    public class SampleData : GLib.Object {
        private static Gee.ArrayList<RepoEntry>? _repositories = null;
        private static Gee.HashMap<string, Gee.ArrayList<BranchEntry>>? _branch_tree = null;
        private static Gee.ArrayList<GraphCommit>? _graph_commits = null;
        private static Gee.ArrayList<JournalCommit>? _journal_commits = null;
        private static Gee.ArrayList<FileEntry>? _local_files = null;
        private static Gee.ArrayList<DiffLine>? _propulsion_diff_left = null;
        private static Gee.ArrayList<DiffLine>? _propulsion_diff_right = null;
        private static ConflictPaneData? _conflict_panes = null;
        private static Gee.ArrayList<BlameLine>? _blame_lines = null;
        private static Gee.ArrayList<InvestigateCandidate>? _investigate_candidates = null;
        private static Gee.ArrayList<AgentSession>? _agent_sessions = null;

        public static Gee.ArrayList<RepoEntry> repositories () {
            if (_repositories != null) {
                return _repositories;
            }
            var list = new Gee.ArrayList<RepoEntry> ();
            list.add (new RepoEntry (
                "features-odyssey",
                "features-odyssey",
                "feature/2284-keyboard-command-shortcuts",
                "origin/feature/2284-keyboard-command-shortcuts",
                3,
                1,
                "~/Projects/orbital/features-odyssey",
                "Orbital Systems",
                true,
                true,
                "3 uncommitted changes",
                "https://git.orbital.example/odyssey/features-odyssey.git"
            ));
            list.add (new RepoEntry (
                "odyssey",
                "odyssey",
                "develop",
                "origin/develop",
                0,
                0,
                "~/Projects/orbital/odyssey",
                "Orbital Systems",
                true,
                false,
                "Clean",
                "https://git.orbital.example/odyssey/odyssey.git"
            ));
            list.add (new RepoEntry (
                "working-tree-odyssey",
                "working-tree-odyssey",
                "feature/2284-keyboard-command-shortcuts",
                "origin/feature/2284-keyboard-command-shortcuts",
                2,
                0,
                "~/Projects/orbital/working-tree-odyssey",
                "Orbital Systems",
                false,
                false,
                "9 changed, 196 hidden",
                "https://git.orbital.example/odyssey/working-tree-odyssey.git"
            ));
            list.add (new RepoEntry (
                "conflict-example",
                "conflict-example",
                "main",
                "origin/main",
                1,
                1,
                "~/Projects/orbital/conflict-example",
                "Sandbox",
                false,
                false,
                "Conflict in README.md",
                "https://git.orbital.example/odyssey/conflict-example.git"
            ));
            list.add (new RepoEntry (
                "odyssey-telemetry-sdk",
                "odyssey-telemetry-sdk",
                "release/4.2.0",
                "origin/release/4.2.0",
                0,
                0,
                "~/Projects/orbital/odyssey-telemetry-sdk",
                "Orbital Systems",
                true,
                false,
                "Clean",
                "https://git.orbital.example/odyssey/odyssey-telemetry-sdk.git"
            ));
            list.add (new RepoEntry (
                "ground-control-ui",
                "ground-control-ui",
                "main",
                "origin/main",
                0,
                2,
                "~/Projects/orbital/ground-control-ui",
                "Ground Systems",
                false,
                false,
                "2 incoming commits",
                "https://git.orbital.example/ground/ground-control-ui.git"
            ));
            _repositories = list;
            return _repositories;
        }

        public static Gee.HashMap<string, Gee.ArrayList<BranchEntry>> branch_tree () {
            if (_branch_tree != null) {
                return _branch_tree;
            }
            var map = new Gee.HashMap<string, Gee.ArrayList<BranchEntry>> ();

            var my_history = new Gee.ArrayList<BranchEntry> ();
            my_history.add (new BranchEntry ("develop", "a91c3d02", 1, "#4FA4D8", false, true, "= origin", 0, 0));
            my_history.add (new BranchEntry ("docs/thermal-readiness", "d30e54a1", 2, "#5CB874", false, true, "= origin", 1, 0));
            my_history.add (new BranchEntry ("feature/2284-keyboard-command-shortcuts", "4e1167f1", 0, "#D98245", true, true, "= origin", 3, 1));
            my_history.add (new BranchEntry ("release/4.2.0", "7bc19a44", 3, "#C86D9E", false, true, "= origin", 0, 0, "~ release/4.2.0"));
            map.set ("My History", my_history);

            var local_branches = new Gee.ArrayList<BranchEntry> ();
            local_branches.add (new BranchEntry ("feature/2284-keyboard-command-shortcuts", "4e1167f1", 0, "#D98245", true, true, "= origin", 3, 1, "", "2284-keyboa"));
            local_branches.add (new BranchEntry ("develop", "a91c3d02", 1, "#4FA4D8", false, true, "= origin", 0, 0, "", "develop"));
            local_branches.add (new BranchEntry ("docs/thermal-readiness", "d30e54a1", 2, "#5CB874", false, true, "= origin", 1, 0, "", "docs/thermal-readiness"));
            local_branches.add (new BranchEntry ("release/4.2.0", "7bc19a44", 3, "#C86D9E", false, true, "= origin", 0, 0, "~ release/4.2.0", "release/4.2.0"));
            map.set ("Local Branches", local_branches);

            var origin = new Gee.ArrayList<BranchEntry> ();
            origin.add (new BranchEntry ("origin/feature/2284-keyboard-command-shortcuts", "b720f91a", 0));
            origin.add (new BranchEntry ("origin/develop", "a91c3d02", 1));
            origin.add (new BranchEntry ("origin/docs/thermal-readiness", "d30e54a1", 2));
            origin.add (new BranchEntry ("origin/main", "f70e9570", 1));
            origin.add (new BranchEntry ("origin/release/4.2.0", "7bc19a44", 3));
            map.set ("origin", origin);

            var tags = new Gee.ArrayList<BranchEntry> ();
            tags.add (new BranchEntry ("v4.2.0-rc2", "7bc19a44", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "v4.2", true));
            tags.add (new BranchEntry ("v4.2.0", "f70e9570", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "v4.2", false));
            tags.add (new BranchEntry ("v4.1.8", "21d0c4a7", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "v4.1", false));
            tags.add (new BranchEntry ("review-milestone-4", "7bc19a44", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "milestones", true));
            tags.add (new BranchEntry ("flight-gate-12", "01c9d311", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "milestones", false));
            map.set ("Tags", tags);

            var other_refs = new Gee.ArrayList<BranchEntry> ();
            other_refs.add (new BranchEntry ("review/keyboard-ready", "4e1167f1"));
            other_refs.add (new BranchEntry ("refs/notes/ci-checks", "4e1167f1"));
            map.set ("Other Refs", other_refs);

            var stashes = new Gee.ArrayList<BranchEntry> ();
            stashes.add (new BranchEntry (
                "stash@{0}: WIP on feature/2284: throttle debounce",
                "e9c21a04", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "", false,
                "feature/2284-keyboard-command-shortcuts"
            ));
            stashes.add (new BranchEntry (
                "stash@{1}: On develop: telemetry panel grid",
                "93a0d17f", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "", false,
                "develop"
            ));
            map.set ("Stashes", stashes);

            var reflog = new Gee.ArrayList<BranchEntry> ();
            reflog.add (new BranchEntry (
                "HEAD@{0}", "4e1167f1", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "", false, "",
                "HEAD@{0}", "commit: Bind Ctrl+Shift+P to propulsion preset"
            ));
            reflog.add (new BranchEntry (
                "HEAD@{1}", "c29a8f10", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "", false, "",
                "HEAD@{1}", "merge docs/thermal-readiness: Fast-forward"
            ));
            reflog.add (new BranchEntry (
                "HEAD@{2}", "9f31be04", 0, "#4FA4D8", false, true, "", 0, 0, "", "", "", false, "",
                "HEAD@{2}", "commit: Add shortcut overlay tooltips"
            ));
            map.set ("Reflog", reflog);

            var recyclable = new Gee.ArrayList<BranchEntry> ();
            recyclable.add (new BranchEntry (
                "Experimental gimbal keyboard nudge (amended)", "c84a19e2",
                0, "#4FA4D8", false, true, "", 0, 0, "", "", "", false, "", "", "",
                "Experimental gimbal keyboard nudge (amended)", "1d ago"
            ));
            recyclable.add (new BranchEntry (
                "Draft throttle curve preset table (rebased)", "510b7d31",
                0, "#4FA4D8", false, true, "", 0, 0, "", "", "", false, "", "", "",
                "Draft throttle curve preset table (rebased)", "3d ago"
            ));
            map.set ("Recyclable Commits", recyclable);

            _branch_tree = map;
            return _branch_tree;
        }

        public static Gee.ArrayList<GraphCommit> graph_commits () {
            if (_graph_commits != null) {
                return _graph_commits;
            }
            var list = new Gee.ArrayList<GraphCommit> ();
            list.add (new GraphCommit (
                "4e1167f1",
                {"c29a8f10"},
                0,
                true,
                true,
                {
                    new RefPill ("origin = ▶ feature/2284-keyboard-command-shortcuts", "head"),
                    new RefPill ("review/keyboard-ready", "remote")
                },
                "Pass",
                "Stuart Corrans",
                "SC",
                "Today 14:22",
                "Bind Ctrl+Shift+P to propulsion preset & update throttle view",
                "Bind Ctrl+Shift+P to propulsion preset & update throttle view\n\n" +
                "Adds keyboard command shortcuts for stage ignition presets and\n" +
                "updates propulsion.html validation feedback.\n\n" +
                "Tested-by: Odyssey HIL Bench",
                {
                    new FileEntry ("propulsion.html", "Modified", "console/web/templates"),
                    new FileEntry ("console.md", "Modified", "console/docs")
                }
            ));
            list.add (new GraphCommit (
                "c29a8f10",
                {"9f31be04", "d30e54a1"},
                0,
                false,
                false,
                {},
                "Pass",
                "Stuart Corrans",
                "SC",
                "Today 11:08",
                "Merge branch 'docs/thermal-readiness' into feature/2284",
                "Merge branch 'docs/thermal-readiness' into feature/2284",
                {
                    new FileEntry ("console.md", "Modified", "console/docs")
                }
            ));
            list.add (new GraphCommit (
                "d30e54a1",
                {"7bc19a44"},
                2,
                false,
                false,
                {new RefPill ("docs/thermal-readiness", "local")},
                "Pass",
                "Maya Singh",
                "MS",
                "Yesterday 18:45",
                "Document thermal radiator duty limits in console manual",
                "Document thermal radiator duty limits in console manual",
                {
                    new FileEntry ("console.md", "Modified", "console/docs"),
                    new FileEntry ("ground-station-notes.md", "Added", "docs")
                }
            ));
            list.add (new GraphCommit (
                "9f31be04",
                {"61e02c88"},
                0,
                false,
                false,
                {},
                "Pass",
                "Clara Lindqvist",
                "CL",
                "Yesterday 16:12",
                "Add shortcut overlay tooltips to propulsion throttle slider",
                "Add shortcut overlay tooltips to propulsion throttle slider",
                {
                    new FileEntry ("propulsion.html", "Modified", "console/web/templates")
                }
            ));
            list.add (new GraphCommit (
                "a91c3d02",
                {"61e02c88", "e480a712"},
                1,
                false,
                false,
                {new RefPill ("origin = develop", "local")},
                "Pass",
                "Henrik Lind",
                "HR",
                "2d ago",
                "Merge pull request #418 from orbital/telemetry-backoff",
                "Merge pull request #418 from orbital/telemetry-backoff",
                {
                    new FileEntry ("mission-preview.json", "Modified", "sim")
                }
            ));
            list.add (new GraphCommit (
                "e480a712",
                {"52a7d91c"},
                4,
                false,
                false,
                {new RefPill ("origin/telemetry-backoff", "remote")},
                null,
                "Gabriel Gomez",
                "GG",
                "2d ago",
                "Use exponential jitter on ground-link websocket retry",
                "Use exponential jitter on ground-link websocket retry",
                {
                    new FileEntry ("mission-preview.json", "Modified", "sim")
                }
            ));
            list.add (new GraphCommit (
                "61e02c88",
                {"52a7d91c"},
                0,
                false,
                false,
                {},
                "Pass",
                "Stuart Corrans",
                "SC",
                "3d ago",
                "Wire command palette action IDs to NoGit-style keymap",
                "Wire command palette action IDs to NoGit-style keymap",
                {
                    new FileEntry ("propulsion.html", "Modified", "console/web/templates")
                }
            ));
            list.add (new GraphCommit (
                "7bc19a44",
                {"52a7d91c"},
                3,
                false,
                false,
                {
                    new RefPill ("~ release/4.2.0", "local"),
                    new RefPill ("v4.2.0-rc2", "tag")
                },
                "Pass",
                "Daria Novak",
                "DG",
                "4d ago",
                "Prepare release/4.2.0 thermal & propulsion checklist",
                "Prepare release/4.2.0 thermal & propulsion checklist",
                {
                    new FileEntry ("release.toml", "Modified", "."),
                    new FileEntry ("deployment-checklist.md", "Added", "docs")
                }
            ));
            list.add (new GraphCommit (
                "52a7d91c",
                {"38b4e109"},
                1,
                false,
                false,
                {new RefPill ("1 tag", "tag")},
                "Pass",
                "Henrik Lind",
                "HR",
                "5d ago",
                "Stabilize propulsion chamber telemetry schema v4.2",
                "Stabilize propulsion chamber telemetry schema v4.2",
                {
                    new FileEntry ("propulsion.html", "Modified", "console/web/templates"),
                    new FileEntry ("nominal.csv", "Modified", "sim")
                }
            ));
            list.add (new GraphCommit (
                "38b4e109",
                {"f70e9570", "8bddecb5"},
                1,
                false,
                false,
                {},
                "Pass",
                "Clara Lindqvist",
                "CL",
                "6d ago",
                "Integrate orbital burn abort guardrails with flight sequencer",
                "Integrate orbital burn abort guardrails with flight sequencer",
                {
                    new FileEntry ("propulsion.html", "Modified", "console/web/templates")
                }
            ));
            list.add (new GraphCommit (
                "8bddecb5",
                {"21d0c4a7"},
                2,
                false,
                false,
                {new RefPill ("incoming", "remote")},
                null,
                "Maya Singh",
                "MS",
                "7d ago",
                "Validate auxiliary RCS valve thresholds during abort",
                "Validate auxiliary RCS valve thresholds during abort",
                {
                    new FileEntry ("README.md", "Modified", ".")
                }
            ));
            list.add (new GraphCommit (
                "f70e9570",
                {"21d0c4a7"},
                1,
                false,
                false,
                {
                    new RefPill ("main", "local"),
                    new RefPill ("v4.2.0", "tag")
                },
                "Pass",
                "Stuart Corrans",
                "SC",
                "8d ago",
                "Update README propulsion safety tolerances and checklists",
                "Update README propulsion safety tolerances and checklists",
                {
                    new FileEntry ("README.md", "Modified", ".")
                }
            ));
            list.add (new GraphCommit (
                "21d0c4a7",
                {"1093ab55"},
                1,
                false,
                false,
                {new RefPill ("v4.1.8", "tag")},
                "Pass",
                "Daria Novak",
                "DG",
                "11d ago",
                "Archive legacy controls.html markup into propulsion template",
                "Archive legacy controls.html markup into propulsion template",
                {
                    new FileEntry ("propulsion.html", "Added", "console/web/templates"),
                    new FileEntry ("controls.html", "Removed", "console/web/templates")
                }
            ));
            list.add (new GraphCommit (
                "1093ab55",
                {"0a7e4f20"},
                1,
                false,
                false,
                {},
                "Pass",
                "Gabriel Gomez",
                "GG",
                "14d ago",
                "Add unit harness for nominal orbital burn CSV replay",
                "Add unit harness for nominal orbital burn CSV replay",
                {
                    new FileEntry ("nominal.csv", "Added", "sim")
                }
            ));
            list.add (new GraphCommit (
                "0a7e4f20",
                {"01c9d311"},
                1,
                false,
                false,
                {},
                null,
                "Henrik Lind",
                "HR",
                "18d ago",
                "Refactor propulsion UI CSS tokens for dark console",
                "Refactor propulsion UI CSS tokens for dark console",
                {
                    new FileEntry ("controls.html", "Modified", "console/web/templates")
                }
            ));
            list.add (new GraphCommit (
                "01c9d311",
                {},
                1,
                false,
                false,
                {new RefPill ("flight-gate-12", "tag")},
                "Pass",
                "Stuart Corrans",
                "SC",
                "21d ago",
                "Initialize Odyssey flight console propulsion module",
                "Initialize Odyssey flight console propulsion module",
                {
                    new FileEntry ("controls.html", "Added", "console/web/templates"),
                    new FileEntry ("README.md", "Added", ".")
                }
            ));
            _graph_commits = list;
            return _graph_commits;
        }

        public static Gee.ArrayList<JournalCommit> journal_commits () {
            if (_journal_commits != null) {
                return _journal_commits;
            }
            var list = new Gee.ArrayList<JournalCommit> ();
            list.add (new JournalCommit (
                "4e1167f1", "ahead", true, false,
                "Stuart Corrans", "SC", "Today 14:22",
                "Bind Ctrl+Shift+P to propulsion preset & update throttle view",
                {new RefPill ("▶ feature/2284-keyboard-command-shortcuts", "head")}
            ));
            list.add (new JournalCommit (
                "c29a8f10", "ahead", false, false,
                "Stuart Corrans", "SC", "Today 11:08",
                "Merge branch 'docs/thermal-readiness' into feature/2284",
                {}
            ));
            list.add (new JournalCommit (
                "9f31be04", "ahead", false, false,
                "Clara Lindqvist", "CL", "Yesterday 16:12",
                "Add shortcut overlay tooltips to propulsion throttle slider",
                {}
            ));
            list.add (new JournalCommit (
                "b720f91a", "incoming", false, true,
                "Maya Singh", "MS", "Today 13:50",
                "Sync throttle preset hotkeys with ground console docs",
                {new RefPill ("origin/feature/2284-keyboard-command-shortcuts", "remote")}
            ));
            list.add (new JournalCommit (
                "61e02c88", "common", false, false,
                "Stuart Corrans", "SC", "3d ago",
                "Wire command palette action IDs to NoGit-style keymap",
                {}
            ));
            list.add (new JournalCommit (
                "52a7d91c", "common", false, false,
                "Henrik Lind", "HR", "5d ago",
                "Stabilize propulsion chamber telemetry schema v4.2",
                {new RefPill ("1 tag", "tag")}
            ));
            list.add (new JournalCommit (
                "38b4e109", "common", false, false,
                "Clara Lindqvist", "CL", "6d ago",
                "Integrate orbital burn abort guardrails with flight sequencer",
                {}
            ));
            list.add (new JournalCommit (
                "f70e9570", "common", false, false,
                "Stuart Corrans", "SC", "8d ago",
                "Update README propulsion safety tolerances and checklists",
                {new RefPill ("main", "local")}
            ));
            _journal_commits = list;
            return _journal_commits;
        }

        public static Gee.ArrayList<DiffLine> propulsion_diff_left () {
            if (_propulsion_diff_left != null) {
                return _propulsion_diff_left;
            }
            var list = new Gee.ArrayList<DiffLine> ();
            list.add (new DiffLine (1, "normal", "<section class=\"propulsion-panel\" data-stage=\"main\">"));
            list.add (new DiffLine (2, "normal", "  <header class=\"panel-title\">"));
            list.add (new DiffLine (3, "normal", "    <h2>Propulsion &amp; Throttle Control</h2>"));
            list.add (new DiffLine (4, "modified", "    <span class=\"badge\">Manual Mode</span>"));
            list.add (new DiffLine (5, "normal", "  </header>"));
            list.add (new DiffLine (6, "normal", "  <div class=\"throttle-row\">"));
            list.add (new DiffLine (7, "modified", "    <label for=\"throttle\">Main Throttle (%)</label>"));
            list.add (new DiffLine (8, "modified", "    <input id=\"throttle\" type=\"range\" min=\"0\" max=\"100\" value=\"72\" />"));
            list.add (new DiffLine (9, "normal", "  </div>"));
            list.add (new DiffLine (10, "normal", "  <div class=\"telemetry-grid\">"));
            list.add (new DiffLine (11, "normal", "    <div class=\"metric\">Chamber: 24.8 MPa</div>"));
            list.add (new DiffLine (12, "normal", "    <div class=\"metric\">Nozzle Temp: 1,420 K</div>"));
            list.add (new DiffLine (13, "empty", ""));
            list.add (new DiffLine (14, "empty", ""));
            list.add (new DiffLine (15, "empty", ""));
            list.add (new DiffLine (16, "normal", "  </div>"));
            list.add (new DiffLine (17, "normal", "</section>"));
            _propulsion_diff_left = list;
            return _propulsion_diff_left;
        }

        public static Gee.ArrayList<DiffLine> propulsion_diff_right () {
            if (_propulsion_diff_right != null) {
                return _propulsion_diff_right;
            }
            var list = new Gee.ArrayList<DiffLine> ();
            list.add (new DiffLine (1, "normal", "<section class=\"propulsion-panel\" data-stage=\"main\">"));
            list.add (new DiffLine (2, "normal", "  <header class=\"panel-title\">"));
            list.add (new DiffLine (3, "normal", "    <h2>Propulsion &amp; Throttle Control</h2>"));
            list.add (new DiffLine (4, "modified", "    <span class=\"badge shortcut\" data-shortcut=\"Ctrl+Shift+P\">Preset Mode</span>"));
            list.add (new DiffLine (5, "normal", "  </header>"));
            list.add (new DiffLine (6, "normal", "  <div class=\"throttle-row\">"));
            list.add (new DiffLine (7, "modified", "    <label for=\"throttle\">Main Throttle (%) <kbd>Ctrl+Shift+P</kbd></label>"));
            list.add (new DiffLine (8, "modified", "    <input id=\"throttle\" type=\"range\" min=\"0\" max=\"100\" step=\"2\" value=\"76\" />"));
            list.add (new DiffLine (9, "normal", "  </div>"));
            list.add (new DiffLine (10, "normal", "  <div class=\"telemetry-grid\">"));
            list.add (new DiffLine (11, "normal", "    <div class=\"metric\">Chamber: 24.8 MPa</div>"));
            list.add (new DiffLine (12, "normal", "    <div class=\"metric\">Nozzle Temp: 1,420 K</div>"));
            list.add (new DiffLine (13, "added", "    <div class=\"metric shortcut-hint\">Arm Preset: Ctrl+Shift+P</div>"));
            list.add (new DiffLine (14, "added", "    <div class=\"metric guard-status\">Abort Guard: Armed (RCS Ready)</div>"));
            list.add (new DiffLine (15, "added", "    <div class=\"metric thermal-margin\">Thermal Margin: +180 K</div>"));
            list.add (new DiffLine (16, "normal", "  </div>"));
            list.add (new DiffLine (17, "normal", "</section>"));
            _propulsion_diff_right = list;
            return _propulsion_diff_right;
        }

        public static ConflictPaneData conflict_panes () {
            if (_conflict_panes != null) {
                return _conflict_panes;
            }
            var ours_lines = new Gee.ArrayList<DiffLine> ();
            ours_lines.add (new DiffLine (1, "normal", "# Odyssey Flight Console"));
            ours_lines.add (new DiffLine (2, "normal", ""));
            ours_lines.add (new DiffLine (3, "normal", "## Propulsion Safety & Telemetry"));
            ours_lines.add (new DiffLine (4, "conflict", "- Max chamber pressure: 24.8 MPa (nominal)"));
            ours_lines.add (new DiffLine (5, "conflict", "- Throttle preset shortcut: `Ctrl+Shift+P`"));
            ours_lines.add (new DiffLine (6, "conflict", "- Ignition arm timeout: 3000 ms"));
            ours_lines.add (new DiffLine (7, "normal", ""));
            ours_lines.add (new DiffLine (8, "normal", "## Pre-Burn Checklist"));
            ours_lines.add (new DiffLine (9, "modified", "1. Verify gimbal lock limits before Stage 2 burn."));
            ours_lines.add (new DiffLine (10, "normal", "2. Confirm ground telemetry heartbeat is green."));

            var working_lines = new Gee.ArrayList<DiffLine> ();
            working_lines.add (new DiffLine (1, "normal", "# Odyssey Flight Console"));
            working_lines.add (new DiffLine (2, "normal", ""));
            working_lines.add (new DiffLine (3, "normal", "## Propulsion Safety & Telemetry"));
            working_lines.add (new DiffLine (4, "conflict", "<<<<<<< HEAD"));
            working_lines.add (new DiffLine (5, "conflict", "- Max chamber pressure: 24.8 MPa (nominal)"));
            working_lines.add (new DiffLine (6, "conflict", "- Throttle preset shortcut: `Ctrl+Shift+P`"));
            working_lines.add (new DiffLine (7, "conflict", "- Ignition arm timeout: 3000 ms"));
            working_lines.add (new DiffLine (8, "conflict", "======="));
            working_lines.add (new DiffLine (9, "conflict", "- Max chamber pressure: 25.4 MPa (auxiliary RCS)"));
            working_lines.add (new DiffLine (10, "conflict", "- Throttle preset shortcut: `Alt+Shift+P`"));
            working_lines.add (new DiffLine (11, "conflict", "- Ignition arm timeout: 2500 ms"));
            working_lines.add (new DiffLine (12, "conflict", ">>>>>>> incoming"));
            working_lines.add (new DiffLine (13, "normal", ""));
            working_lines.add (new DiffLine (14, "normal", "## Pre-Burn Checklist"));
            working_lines.add (new DiffLine (15, "modified", "1. Verify gimbal lock & RCS purge before Stage 2 burn."));
            working_lines.add (new DiffLine (16, "normal", "2. Confirm ground telemetry heartbeat is green."));

            var theirs_lines = new Gee.ArrayList<DiffLine> ();
            theirs_lines.add (new DiffLine (1, "normal", "# Odyssey Flight Console"));
            theirs_lines.add (new DiffLine (2, "normal", ""));
            theirs_lines.add (new DiffLine (3, "normal", "## Propulsion Safety & Telemetry"));
            theirs_lines.add (new DiffLine (4, "conflict", "- Max chamber pressure: 25.4 MPa (auxiliary RCS)"));
            theirs_lines.add (new DiffLine (5, "conflict", "- Throttle preset shortcut: `Alt+Shift+P`"));
            theirs_lines.add (new DiffLine (6, "conflict", "- Ignition arm timeout: 2500 ms"));
            theirs_lines.add (new DiffLine (7, "normal", ""));
            theirs_lines.add (new DiffLine (8, "normal", "## Pre-Burn Checklist"));
            theirs_lines.add (new DiffLine (9, "modified", "1. Verify gimbal lock & RCS purge before Stage 2 burn."));
            theirs_lines.add (new DiffLine (10, "normal", "2. Confirm ground telemetry heartbeat is green."));

            _conflict_panes = new ConflictPaneData (
                "README.md",
                new ConflictPaneSide ("main (\"ours\", f70e9570)", "f70e9570", ours_lines),
                new ConflictPaneSide ("Working Tree", "WORKING", working_lines),
                new ConflictPaneSide ("incoming (\"theirs\", 8bddecb5)", "8bddecb5", theirs_lines)
            );
            return _conflict_panes;
        }

        public static Gee.ArrayList<BlameLine> blame_lines () {
            if (_blame_lines != null) {
                return _blame_lines;
            }
            var list = new Gee.ArrayList<BlameLine> ();
            list.add (new BlameLine (1, "21d0c4a7", "~", "Daria Novak", "DG", "11d", 0.62, "<section class=\"propulsion-panel\" data-stage=\"main\">", "Archive legacy controls.html markup into propulsion template"));
            list.add (new BlameLine (2, "0a7e4f20", "M", "Henrik Lind", "HR", "18d", 0.85, "  <header class=\"panel-title\">", "Refactor propulsion UI CSS tokens for dark console"));
            list.add (new BlameLine (3, "01c9d311", "~", "Stuart Corrans", "SC", "21d", 1.0, "    <h2>Propulsion &amp; Throttle Control</h2>", "Initialize Odyssey flight console propulsion module"));
            list.add (new BlameLine (4, "4e1167f1", "M", "Stuart Corrans", "SC", "2h", 0.05, "    <span class=\"badge shortcut\" data-shortcut=\"Ctrl+Shift+P\">Preset Mode</span>", "Bind Ctrl+Shift+P to propulsion preset & update throttle view"));
            list.add (new BlameLine (5, "0a7e4f20", "~", "Henrik Lind", "HR", "18d", 0.85, "  </header>", "Refactor propulsion UI CSS tokens for dark console"));
            list.add (new BlameLine (6, "21d0c4a7", "~", "Daria Novak", "DG", "11d", 0.62, "  <div class=\"throttle-row\">", "Archive legacy controls.html markup into propulsion template"));
            list.add (new BlameLine (7, "4e1167f1", "M", "Stuart Corrans", "SC", "2h", 0.05, "    <label for=\"throttle\">Main Throttle (%) <kbd>Ctrl+Shift+P</kbd></label>", "Bind Ctrl+Shift+P to propulsion preset & update throttle view"));
            list.add (new BlameLine (8, "9f31be04", "M", "Clara Lindqvist", "CL", "1d", 0.16, "    <input id=\"throttle\" type=\"range\" min=\"0\" max=\"100\" step=\"2\" value=\"76\" />", "Add shortcut overlay tooltips to propulsion throttle slider"));
            list.add (new BlameLine (9, "21d0c4a7", "~", "Daria Novak", "DG", "11d", 0.62, "  </div>", "Archive legacy controls.html markup into propulsion template"));
            list.add (new BlameLine (10, "52a7d91c", "~", "Henrik Lind", "HR", "5d", 0.38, "  <div class=\"telemetry-grid\">", "Stabilize propulsion chamber telemetry schema v4.2"));
            list.add (new BlameLine (11, "52a7d91c", "M", "Henrik Lind", "HR", "5d", 0.38, "    <div class=\"metric\">Chamber: 24.8 MPa</div>", "Stabilize propulsion chamber telemetry schema v4.2"));
            list.add (new BlameLine (12, "52a7d91c", "M", "Henrik Lind", "HR", "5d", 0.38, "    <div class=\"metric\">Nozzle Temp: 1,420 K</div>", "Stabilize propulsion chamber telemetry schema v4.2"));
            list.add (new BlameLine (13, "4e1167f1", "M", "Stuart Corrans", "SC", "2h", 0.05, "    <div class=\"metric shortcut-hint\">Arm Preset: Ctrl+Shift+P</div>", "Bind Ctrl+Shift+P to propulsion preset & update throttle view"));
            list.add (new BlameLine (14, "38b4e109", "M", "Clara Lindqvist", "CL", "6d", 0.44, "    <div class=\"metric guard-status\">Abort Guard: Armed (RCS Ready)</div>", "Integrate orbital burn abort guardrails with flight sequencer"));
            list.add (new BlameLine (15, "d30e54a1", "M", "Maya Singh", "MS", "1d", 0.20, "    <div class=\"metric thermal-margin\">Thermal Margin: +180 K</div>", "Document thermal radiator duty limits in console manual"));
            list.add (new BlameLine (16, "21d0c4a7", "~", "Daria Novak", "DG", "11d", 0.62, "  </div>", "Archive legacy controls.html markup into propulsion template"));
            _blame_lines = list;
            return _blame_lines;
        }

        public static Gee.ArrayList<InvestigateCandidate> investigate_candidates () {
            if (_investigate_candidates != null) {
                return _investigate_candidates;
            }
            var list = new Gee.ArrayList<InvestigateCandidate> ();
            list.add (new InvestigateCandidate (
                "94%", 94, "21d0c4a7", "Daria Novak", "DG", "11d ago",
                "console/web/templates/controls.html", "lines 18–26",
                "Archive legacy controls.html markup into propulsion template",
                "<div class=\"metric\">Chamber: 24.5 MPa</div>\n<div class=\"metric\">Nozzle Temp: 1,390 K</div>",
                "<div class=\"metric\">Chamber: 24.8 MPa</div>\n<div class=\"metric\">Nozzle Temp: 1,420 K</div>"
            ));
            list.add (new InvestigateCandidate (
                "78%", 78, "38b4e109", "Clara Lindqvist", "CL", "6d ago",
                "flight/burn_panel.html", "lines 42–49",
                "Integrate orbital burn abort guardrails with flight sequencer",
                "<div class=\"guard-box\">Abort Guard: Standby</div>",
                "<div class=\"metric guard-status\">Abort Guard: Armed (RCS Ready)</div>"
            ));
            list.add (new InvestigateCandidate (
                "61%", 61, "61e02c88", "Stuart Corrans", "SC", "3d ago",
                "sim/throttle_widget.html", "lines 9–15",
                "Wire command palette action IDs to NoGit-style keymap",
                "<button data-action=\"preset\">Preset</button>",
                "<span class=\"badge shortcut\" data-shortcut=\"Ctrl+Shift+P\">Preset Mode</span>"
            ));
            list.add (new InvestigateCandidate (
                "45%", 45, "01c9d311", "Stuart Corrans", "SC", "21d ago",
                "console/docs/console.md", "lines 3–10",
                "Initialize Odyssey flight console propulsion module",
                "Propulsion throttle defaults to 72% manual mode.",
                "<input id=\"throttle\" type=\"range\" min=\"0\" max=\"100\" step=\"2\" value=\"76\" />"
            ));
            _investigate_candidates = list;
            return _investigate_candidates;
        }

        public static Gee.ArrayList<AgentSession> agent_sessions () {
            if (_agent_sessions != null) {
                return _agent_sessions;
            }
            var list = new Gee.ArrayList<AgentSession> ();
            list.add (new AgentSession (
                "codex-2284",
                "features-odyssey",
                "Codex",
                "Keyboard shortcut accessibility audit",
                "agent/codex-2284",
                "running",
                "gpt-6.1-sol",
                "xhigh",
                "Workspace Write",
                "/tmp/odyssey-wt-codex-2284",
                "Provider: Codex | Model: gpt-6.1-sol | Effort: xhigh | Worktree: agent/codex-2284",
                {
                    "git status --short",
                    "rg -n 'data-shortcut' console/web/templates/",
                    "pytest tests/test_keyboard_shortcuts.py -q",
                    "npm run lint:a11y"
                },
                {
                    "read_file(console/web/templates/propulsion.html)",
                    "read_file(console/docs/console.md)",
                    "search_files(console/web/templates/*.html)",
                    "edit_file(console/web/templates/propulsion.html)",
                    "run_command(pytest tests/test_keyboard_shortcuts.py)",
                    "git_diff(HEAD)"
                },
                "### Keyboard Shortcut Audit (`propulsion.html`)\n\n" +
                "- Bound `Ctrl+Shift+P` to **Preset Mode** badge and added `<kbd>Ctrl+Shift+P</kbd>` aria-hint.\n" +
                "- Verified `Main Throttle (%)` range input step increment (`step=\"2\"`) stays focus-accessible.\n" +
                "- All 14 keyboard navigation checks pass under `agent/codex-2284`."
            ));
            list.add (new AgentSession (
                "claude-2284",
                "features-odyssey",
                "Claude",
                "Throttle form test coverage",
                "agent/claude-2284",
                "unread",
                "claude-opus-4",
                "high",
                "Workspace Write",
                "/tmp/odyssey-wt-claude-2284",
                "Provider: Claude | Model: claude-opus-4 | Effort: high | Worktree: agent/claude-2284",
                {
                    "pytest tests/test_throttle_form.py -v",
                    "git diff --stat develop..HEAD"
                },
                {
                    "read_file(console/web/templates/propulsion.html)",
                    "read_file(sim/nominal.csv)",
                    "write_file(tests/test_throttle_form.py)"
                },
                "### Throttle Form Coverage\n\n" +
                "Added boundary tests for `0%`, `76%`, and `100%` throttle preset transitions with RCS abort guard armed."
            ));
            list.add (new AgentSession (
                "draft-shortcuts",
                "features-odyssey",
                "Codex",
                "Draft prompt",
                "feature/2284-keyboard-command-shortcuts",
                "draft",
                "gpt-6.1-sol",
                "medium",
                "Read Only",
                "",
                "Provider: Codex | Model: gpt-6.1-sol | Effort: medium | Sandbox: Read Only",
                {},
                {},
                "Drafting follow-up check for `README.md` conflict resolution notes..."
            ));
            list.add (new AgentSession (
                "odyssey-ws-reconnect",
                "odyssey",
                "Codex",
                "Telemetry WebSocket reconnect fix",
                "agent/ws-reconnect",
                "read",
                "gpt-6.1-sol",
                "high",
                "Workspace Write",
                "/tmp/odyssey-wt-ws-reconnect",
                "Provider: Codex | Model: gpt-6.1-sol | Effort: high | Worktree: agent/ws-reconnect",
                {"pytest tests/test_websocket_backoff.py -v"},
                {
                    "read_file(sim/mission-preview.json)",
                    "run_command(pytest tests/test_websocket_backoff.py)"
                },
                "### WebSocket Exponential Backoff\n\n" +
                "Verified jitter bounds (`250 ms` to `8000 ms`) across simulated telemetry dropouts."
            ));
            _agent_sessions = list;
            return _agent_sessions;
        }

        public static Gee.ArrayList<FileEntry> local_files () {
            if (_local_files != null) {
                return _local_files;
            }
            var list = new Gee.ArrayList<FileEntry> ();
            list.add (new FileEntry ("propulsion.html", "Modified", "console/web/templates", "console/web/templates/propulsion.html", false, "sg-file-modified-symbolic"));
            list.add (new FileEntry ("README.md", "Conflict", ".", "README.md", false, "sg-file-conflict-symbolic"));
            list.add (new FileEntry ("console.md", "Modified", "console/docs", "console/docs/console.md", false, "sg-file-modified-symbolic"));
            list.add (new FileEntry ("ground-station-notes.md", "Untracked", "docs", "docs/ground-station-notes.md", false, "sg-file-untracked-symbolic"));
            list.add (new FileEntry ("mission-preview.json", "Modified", "sim", "sim/mission-preview.json", false, "sg-file-modified-symbolic"));
            list.add (new FileEntry ("nominal.csv", "Added", "sim", "sim/nominal.csv", false, "sg-file-added-symbolic"));
            list.add (new FileEntry ("features-review.md", "Staged", "docs", "docs/features-review.md", true, "sg-file-added-symbolic"));
            list.add (new FileEntry ("deployment-checklist.md", "Staged", "docs", "docs/deployment-checklist.md", true, "sg-file-modified-symbolic"));
            list.add (new FileEntry ("mission-control.md", "Staged", "docs", "docs/mission-control.md", true, "sg-file-modified-symbolic"));
            list.add (new FileEntry ("release.toml", "Staged", ".", "release.toml", true, "sg-file-modified-symbolic"));
            _local_files = list;
            return _local_files;
        }

        public static Gee.ArrayList<CommitDialogFile> commit_local_files () {
            var list = new Gee.ArrayList<CommitDialogFile> ();
            list.add (new CommitDialogFile ("propulsion.html", "console/web/templates", "console/web/templates/propulsion.html", "Modified", false, "sg-file-modified-symbolic", true));
            list.add (new CommitDialogFile ("console.md", "console/docs", "console/docs/console.md", "Modified", false, "sg-file-modified-symbolic", true));
            list.add (new CommitDialogFile ("ground-station-notes.md", "docs", "docs/ground-station-notes.md", "Untracked", false, "sg-file-untracked-symbolic", true));
            list.add (new CommitDialogFile ("mission-preview.json", "sim", "sim/mission-preview.json", "Modified", false, "sg-file-modified-symbolic", true));
            list.add (new CommitDialogFile ("nominal.csv", "sim", "sim/nominal.csv", "Added", false, "sg-file-added-symbolic", true));
            list.add (new CommitDialogFile ("throttle_preset.vala", "console/src", "console/src/throttle_preset.vala", "Modified", false, "sg-file-modified-symbolic", true));
            list.add (new CommitDialogFile ("abort_guard.json", "sim", "sim/abort_guard.json", "Modified", false, "sg-file-modified-symbolic", true));
            list.add (new CommitDialogFile ("README.md", ".", "README.md", "Modified", false, "sg-file-modified-symbolic", true));
            return list;
        }

        public static Gee.ArrayList<CommitDialogFile> commit_staged_files () {
            var list = new Gee.ArrayList<CommitDialogFile> ();
            list.add (new CommitDialogFile ("features-review.md", "docs", "docs/features-review.md", "Staged", true, "sg-file-added-symbolic", true));
            list.add (new CommitDialogFile ("deployment-checklist.md", "docs", "docs/deployment-checklist.md", "Staged", true, "sg-file-modified-symbolic", true));
            list.add (new CommitDialogFile ("mission-control.md", "docs", "docs/mission-control.md", "Staged", true, "sg-file-modified-symbolic", true));
            list.add (new CommitDialogFile ("release.toml", ".", "release.toml", "Staged", true, "sg-file-modified-symbolic", true));
            return list;
        }

        public static string[] branch_suggestions () {
            return {
                "feature/",
                "bugfix/",
                "hotfix/",
                "release/4.2.x",
                "feature/keyboard-shortcuts"
            };
        }

        public static Gee.ArrayList<DiffLine> index_editor_staged_lines () {
            var left = propulsion_diff_left ();
            var right = propulsion_diff_right ();
            var staged = new Gee.ArrayList<DiffLine> ();
            for (int i = 0; i < right.size; i++) {
                var item = right.get (i);
                if (item.line_no <= 12) {
                    staged.add (new DiffLine (item.line_no, item.kind, item.text));
                } else if (i < left.size) {
                    var l = left.get (i);
                    staged.add (new DiffLine (l.line_no, l.kind, l.text));
                }
            }
            return staged;
        }

        public static Gee.ArrayList<GraphCommit> investigate_nav_commits () {
            var shas = new Gee.HashSet<string> ();
            shas.add ("4e1167f1");
            shas.add ("c29a8f10");
            shas.add ("9f31be04");
            shas.add ("61e02c88");
            shas.add ("52a7d91c");
            shas.add ("38b4e109");
            shas.add ("21d0c4a7");
            shas.add ("0a7e4f20");
            shas.add ("01c9d311");
            var result = new Gee.ArrayList<GraphCommit> ();
            foreach (var c in graph_commits ()) {
                if (shas.contains (c.sha)) {
                    result.add (c);
                }
            }
            return result;
        }

        public static Gee.ArrayList<GraphCommit> scoped_log_commits () {
            var result = new Gee.ArrayList<GraphCommit> ();
            foreach (var c in graph_commits ()) {
                bool match = c.sha == "c29a8f10" || c.sha == "01c9d311";
                if (!match) {
                    foreach (var f in c.files) {
                        if (f.name == "propulsion.html" || f.name == "controls.html" || f.name == "release.toml") {
                            match = true;
                            break;
                        }
                    }
                }
                if (match) {
                    result.add (c);
                }
            }
            return result;
        }

        public static Gee.ArrayList<FileEntry> scoped_log_files () {
            var list = new Gee.ArrayList<FileEntry> ();
            foreach (var f in graph_commits ().get (0).files) {
                list.add (f);
            }
            list.add (new FileEntry ("controls.html", "Renamed", "console/web/templates"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> default_diff_ribbons () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.diff (0.16, 0.24, 0.16, 0.24, "modified", ">>"));
            list.add (new RibbonSpec.diff (0.34, 0.48, 0.34, 0.48, "modified", ">>"));
            list.add (new RibbonSpec.diff (0.68, 0.70, 0.66, 0.87, "added", ">>"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> propulsion_ribbons () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.diff (0.17, 0.24, 0.17, 0.24, "modified", ">>"));
            list.add (new RibbonSpec.diff (0.35, 0.47, 0.35, 0.47, "modified", ">>"));
            list.add (new RibbonSpec.diff (0.70, 0.72, 0.70, 0.88, "added", ">>"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> index_left_ribbons () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.diff (0.17, 0.24, 0.17, 0.24, "modified", ">>"));
            list.add (new RibbonSpec.diff (0.35, 0.47, 0.35, 0.47, "modified", ">>"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> index_right_ribbons () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.diff (0.70, 0.72, 0.70, 0.88, "added", "<<"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> conflict_left_ribbons () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.diff (0.20, 0.42, 0.18, 0.66, "conflict", ">>"));
            list.add (new RibbonSpec.diff (0.74, 0.84, 0.78, 0.88, "modified", ">>"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> conflict_right_ribbons () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.diff (0.18, 0.66, 0.20, 0.42, "conflict", "<<"));
            list.add (new RibbonSpec.diff (0.78, 0.88, 0.74, 0.84, "modified", "<<"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> default_overview_markers () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.marker (0.14, 0.05, "modified"));
            list.add (new RibbonSpec.marker (0.28, 0.08, "conflict"));
            list.add (new RibbonSpec.marker (0.48, 0.06, "modified"));
            list.add (new RibbonSpec.marker (0.68, 0.10, "added"));
            list.add (new RibbonSpec.marker (0.86, 0.04, "conflict"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> propulsion_overview_markers () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.marker (0.18, 0.05, "modified"));
            list.add (new RibbonSpec.marker (0.36, 0.09, "modified"));
            list.add (new RibbonSpec.marker (0.70, 0.16, "added"));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> conflict_overview_markers () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.marker (0.22, 0.32, "conflict"));
            list.add (new RibbonSpec.marker (0.84, 0.06, "modified"));
            return list;
        }
    }
}
