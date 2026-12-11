using NoGit.UI;

namespace NoGitTests {

    public class RenderSamples : GLib.Object {
        public static Gee.ArrayList<CommitGraphRow> graph_commits () {
            var list = new Gee.ArrayList<CommitGraphRow> ();
            list.add (new CommitGraphRow (
                "4e1167f1",
                {"c29a8f10"},
                0,
                true,
                true,
                {
                    new RefPillSpec ("origin = ▶ feature/2284-keyboard-command-shortcuts", "head"),
                    new RefPillSpec ("review/keyboard-ready", "remote")
                },
                "Pass",
                "SC",
                "Today 14:22",
                "Bind Ctrl+Shift+P to propulsion preset & update throttle view"
            ));
            list.add (new CommitGraphRow (
                "c29a8f10",
                {"9f31be04", "d30e54a1"},
                0,
                false,
                false,
                {},
                "Pass",
                "SC",
                "Today 11:08",
                "Merge branch 'docs/thermal-readiness' into feature/2284"
            ));
            list.add (new CommitGraphRow (
                "d30e54a1",
                {"7bc19a44"},
                2,
                false,
                false,
                {new RefPillSpec ("docs/thermal-readiness", "local")},
                "Pass",
                "MS",
                "Yesterday 18:45",
                "Document thermal radiator duty limits in console manual"
            ));
            list.add (new CommitGraphRow (
                "9f31be04",
                {"61e02c88"},
                0,
                false,
                false,
                {},
                "Pass",
                "CL",
                "Yesterday 16:12",
                "Add shortcut overlay tooltips to propulsion throttle slider"
            ));
            list.add (new CommitGraphRow (
                "a91c3d02",
                {"61e02c88", "e480a712"},
                1,
                false,
                false,
                {new RefPillSpec ("origin = develop", "local")},
                "Pass",
                "HR",
                "2d ago",
                "Merge pull request #418 from orbital/telemetry-backoff"
            ));
            list.add (new CommitGraphRow (
                "e480a712",
                {"52a7d91c"},
                4,
                false,
                false,
                {new RefPillSpec ("origin/telemetry-backoff", "remote")},
                null,
                "GG",
                "2d ago",
                "Use exponential jitter on ground-link websocket retry"
            ));
            list.add (new CommitGraphRow (
                "61e02c88",
                {"52a7d91c"},
                0,
                false,
                false,
                {},
                "Pass",
                "SC",
                "3d ago",
                "Wire command palette action IDs to NoGit-style keymap"
            ));
            list.add (new CommitGraphRow (
                "7bc19a44",
                {"52a7d91c"},
                3,
                false,
                false,
                {
                    new RefPillSpec ("~ release/4.2.0", "local"),
                    new RefPillSpec ("v4.2.0-rc2", "tag")
                },
                "Pass",
                "DG",
                "4d ago",
                "Prepare release/4.2.0 thermal & propulsion checklist"
            ));
            list.add (new CommitGraphRow (
                "52a7d91c",
                {"38b4e109"},
                1,
                false,
                false,
                {new RefPillSpec ("1 tag", "tag")},
                "Pass",
                "HR",
                "5d ago",
                "Stabilize propulsion chamber telemetry schema v4.2"
            ));
            list.add (new CommitGraphRow (
                "38b4e109",
                {"f70e9570", "8bddecb5"},
                1,
                false,
                false,
                {},
                "Pass",
                "CL",
                "6d ago",
                "Integrate orbital burn abort guardrails with flight sequencer"
            ));
            list.add (new CommitGraphRow (
                "8bddecb5",
                {"21d0c4a7"},
                2,
                false,
                false,
                {new RefPillSpec ("incoming", "remote")},
                null,
                "MS",
                "7d ago",
                "Validate auxiliary RCS valve thresholds during abort"
            ));
            list.add (new CommitGraphRow (
                "f70e9570",
                {"21d0c4a7"},
                1,
                false,
                false,
                {
                    new RefPillSpec ("main", "local"),
                    new RefPillSpec ("v4.2.0", "tag")
                },
                "Pass",
                "SC",
                "8d ago",
                "Update README propulsion safety tolerances and checklists"
            ));
            list.add (new CommitGraphRow (
                "21d0c4a7",
                {"1093ab55"},
                1,
                false,
                false,
                {new RefPillSpec ("v4.1.8", "tag")},
                "Pass",
                "DG",
                "11d ago",
                "Archive legacy controls.html markup into propulsion template"
            ));
            list.add (new CommitGraphRow (
                "1093ab55",
                {"0a7e4f20"},
                1,
                false,
                false,
                {},
                "Pass",
                "GG",
                "14d ago",
                "Add unit harness for nominal orbital burn CSV replay"
            ));
            list.add (new CommitGraphRow (
                "0a7e4f20",
                {"01c9d311"},
                1,
                false,
                false,
                {},
                null,
                "HR",
                "18d ago",
                "Refactor propulsion UI CSS tokens for dark console"
            ));
            list.add (new CommitGraphRow (
                "01c9d311",
                {},
                1,
                false,
                false,
                {new RefPillSpec ("flight-gate-12", "tag")},
                "Pass",
                "SC",
                "21d ago",
                "Initialize Odyssey flight console propulsion module"
            ));
            return list;
        }

        public static Gee.ArrayList<JournalGraphRow> journal_commits () {
            var list = new Gee.ArrayList<JournalGraphRow> ();
            list.add (new JournalGraphRow (
                "ahead", true,
                "SC", "Today 14:22",
                "Bind Ctrl+Shift+P to propulsion preset & update throttle view",
                {new RefPillSpec ("▶ feature/2284-keyboard-command-shortcuts", "head")}
            ));
            list.add (new JournalGraphRow (
                "ahead", false,
                "SC", "Today 11:08",
                "Merge branch 'docs/thermal-readiness' into feature/2284",
                {}
            ));
            list.add (new JournalGraphRow (
                "ahead", false,
                "CL", "Yesterday 16:12",
                "Add shortcut overlay tooltips to propulsion throttle slider",
                {}
            ));
            list.add (new JournalGraphRow (
                "incoming", false,
                "MS", "Today 13:50",
                "Sync throttle preset hotkeys with ground console docs",
                {new RefPillSpec ("origin/feature/2284-keyboard-command-shortcuts", "remote")}
            ));
            list.add (new JournalGraphRow (
                "common", false,
                "SC", "3d ago",
                "Wire command palette action IDs to NoGit-style keymap",
                {}
            ));
            list.add (new JournalGraphRow (
                "common", false,
                "HR", "5d ago",
                "Stabilize propulsion chamber telemetry schema v4.2",
                {new RefPillSpec ("1 tag", "tag")}
            ));
            list.add (new JournalGraphRow (
                "common", false,
                "CL", "6d ago",
                "Integrate orbital burn abort guardrails with flight sequencer",
                {}
            ));
            list.add (new JournalGraphRow (
                "common", false,
                "SC", "8d ago",
                "Update README propulsion safety tolerances and checklists",
                {new RefPillSpec ("main", "local")}
            ));
            return list;
        }

        public static Gee.ArrayList<RibbonSpec> default_diff_ribbons () {
            var list = new Gee.ArrayList<RibbonSpec> ();
            list.add (new RibbonSpec.diff (0.16, 0.24, 0.16, 0.24, "modified", ">>"));
            list.add (new RibbonSpec.diff (0.34, 0.48, 0.34, 0.48, "modified", ">>"));
            list.add (new RibbonSpec.diff (0.68, 0.70, 0.66, 0.87, "added", ">>"));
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
    }
}
