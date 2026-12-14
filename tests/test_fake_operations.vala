using NoGit.Core;
using NoGit.Git;
using NoGit.Fixtures;

namespace NoGitTests {

    private static void test_fake_branch_operations () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();

        // Create branch + validation/duplicate error
        Oid base_oid = st.head.oid;
        string orig_branch = st.head.branch;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feature/new-one", "HEAD", false, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        GLib.Error? err = null;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feature/new-one", "HEAD", false, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.BRANCH_EXISTS);

        err = null;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "bad..name", "HEAD", false, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.INVALID_REF_NAME);

        // Switch & rename current branch
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local ("feature/new-one"), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.branch == "feature/new-one");
        TestAsync.run ((done) => {
            fake.rename_branch.begin (info, "feature/new-one", "feature/renamed", null, (o, r) => {
                try { fake.rename_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.branch == "feature/renamed");

        // Commit on feature/renamed, switch back, overwrite check + stash_push, then unmerged delete
        st.worktree_files.set ("dirty_switch.txt", new GLib.Bytes ("v2\n".data));
        st.index_files.set ("dirty_switch.txt", new GLib.Bytes ("v2\n".data));
        st.rebuild_status ();
        Oid? commit_oid = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "Add dirty_switch" }, null, (o, r) => {
                try { commit_oid = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (commit_oid != null);
        // Dirty tracked file that changed between orig_branch and feature/renamed
        st.worktree_files.set ("dirty_switch.txt", new GLib.Bytes ("unsaved edit\n".data));
        st.rebuild_status ();
        err = null;
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.WOULD_OVERWRITE);
        assert (ErrorMapper.parse_would_overwrite_paths (err.message).contains ("dirty_switch.txt"));

        int stashes_before = st.stashes.size;
        TestAsync.run ((done) => {
            fake.stash_push.begin (info, "Fake stash", false, false, null, (o, r) => {
                try { fake.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == stashes_before + 1);
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.branch == orig_branch);

        // Unmerged delete fails with NOT_FULLY_MERGED then force deletes
        err = null;
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "feature/renamed", false, null, (o, r) => {
                try { fake.delete_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FULLY_MERGED);
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "feature/renamed", true, null, (o, r) => {
                try { fake.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // Switch detached
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.detached (base_oid), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.detached && Oid.equal (st.head.oid, base_oid));

        // delete_branch -d against upstream (mirrors CLI behavior)
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "merged-to-up", orig_branch, true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        st.worktree_files.set ("up_fake.txt", new GLib.Bytes ("u\n".data));
        st.index_files.set ("up_fake.txt", new GLib.Bytes ("u\n".data));
        st.rebuild_status ();
        Oid? up_oid = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "up commit" }, null, (o, r) => {
                try { up_oid = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (up_oid != null);
        st.refs.add (new Ref (
            "refs/remotes/origin/merged-to-up",
            "origin/merged-to-up",
            RefKind.REMOTE_BRANCH,
            up_oid,
            up_oid,
            false,
            null,
            null,
            "origin"
        ));
        for (int i = 0; i < st.refs.size; i++) {
            var rf = st.refs.get (i);
            if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == "merged-to-up") {
                st.refs.set (i, new Ref (
                    rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled, rf.is_head,
                    rf.symref_target, new UpstreamTrack ("refs/remotes/origin/merged-to-up", 0, 0, false), rf.remote_name
                ));
                break;
            }
        }
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "merged-to-up", false, null, (o, r) => {
                try { fake.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // Merged to HEAD only, upstream not merged -> NOT_FULLY_MERGED
        var orphan_up_oid = st.next_commit_oid ("orphan-upstream");
        var empty_parents = new Gee.ArrayList<Oid?> ();
        st.commits.add (new Commit (
            orphan_up_oid,
            empty_parents,
            new Signature ("Test", "t@example.com", new GLib.DateTime.now_utc ()),
            new Signature ("Test", "t@example.com", new GLib.DateTime.now_utc ()),
            "Orphan upstream"
        ));
        st.refs.add (new Ref (
            "refs/remotes/origin/orphan-up",
            "origin/orphan-up",
            RefKind.REMOTE_BRANCH,
            orphan_up_oid,
            orphan_up_oid,
            false,
            null,
            null,
            "origin"
        ));
        st.refs.add (new Ref (
            "refs/heads/head-only",
            "head-only",
            RefKind.LOCAL_BRANCH,
            base_oid,
            base_oid,
            false,
            null,
            new UpstreamTrack ("refs/remotes/origin/orphan-up", 0, 1, false)
        ));
        err = null;
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "head-only", false, null, (o, r) => {
                try { fake.delete_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FULLY_MERGED);

        // Unborn repo create_branch with checkout
        st.head = new HeadInfo ("main", null, false, true);
        st.refs.clear ();
        st.rebuild_status ();
        err = null;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "no-chk", "", false, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FOUND);
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feature/first", "", true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.unborn && st.head.branch == "feature/first");
    }

    private static void test_fake_config_remotes_and_init () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (GLib.File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;

        // 1. Local config set / unset preserves inherited global fallback
        TestAsync.run ((done) => {
            fake.set_config.begin (info, "user.name", "Fake Local", null, (o, r) => {
                try { fake.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("user.name") == "Fake Local");
        TestAsync.run ((done) => {
            fake.set_config.begin (info, "user.name", null, null, (o, r) => {
                try { fake.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("user.name") == "Stuart Corrans");

        // 2. Remote add / set-url / rename / remove + NOT_FOUND on missing remote
        TestAsync.run ((done) => {
            fake.remote_add.begin (info, "upstream", "https://example.com/upstream.git", null, (o, r) => {
                try { fake.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.upstream.url") == "https://example.com/upstream.git");

        TestAsync.run ((done) => {
            fake.remote_set_url.begin (info, "upstream", "git@example.com:team/up.git", null, (o, r) => {
                try { fake.remote_set_url.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.upstream.url") == "git@example.com:team/up.git");

        TestAsync.run ((done) => {
            fake.remote_rename.begin (info, "upstream", "mirror", null, (o, r) => {
                try { fake.remote_rename.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.upstream.url") == null);
        assert (st.config.get_string ("remote.mirror.url") == "git@example.com:team/up.git");

        TestAsync.run ((done) => {
            fake.remote_remove.begin (info, "mirror", null, (o, r) => {
                try { fake.remote_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.mirror.url") == null);

        GLib.Error? rm_err = null;
        TestAsync.run ((done) => {
            fake.remote_remove.begin (info, "missing", null, (o, r) => {
                try { fake.remote_remove.end (r); } catch (GLib.Error e) { rm_err = e; }
                done ();
            });
        });
        assert (rm_err is GitError.NOT_FOUND);

        // 3. Init creates an unborn empty repository openable via fake.open
        var init_dir = GLib.File.new_for_path ("/tmp/fake-init-59");
        RepoInfo? inited = null;
        TestAsync.run ((done) => {
            fake.init.begin (init_dir, "trunk", null, (o, r) => {
                try { inited = fake.init.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (inited != null && inited.work_tree.get_path () == "/tmp/fake-init-59");
        HeadInfo? h = null;
        TestAsync.run ((done) => {
            fake.head.begin (inited, null, (o, r) => {
                try { h = fake.head.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (h != null && h.unborn && h.branch == "trunk");
    }

    private class FakeProgressCollector : GLib.Object, ProgressSink {
        public int count = 0;
        public double last_fraction = -1.0;

        public void report (string phase, double fraction, string detail) {
            count++;
            last_fraction = fraction;
        }

        public void server_message (string line) {}
    }

    private static void test_fake_fetch_remote_model () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var st = fake.primary_state;
        assert (st.remote_states.has_key ("origin"));
        Oid remote_tip = st.add_remote_commit ("origin", "feature/2284-keyboard-command-shortcuts", "Incoming CI fix");

        var prog = new FakeProgressCollector ();
        TestAsync.run ((done) => {
            fake.fetch.begin (info, new FetchRequest () { remote = "origin" }, prog, null, null, (o, r) => {
                try { fake.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (prog.count >= 3);
        assert (Math.fabs (prog.last_fraction - 1.0) < 0.001);

        Ref? remote_ref = null;
        Ref? head_ref = null;
        foreach (var rf in st.refs) {
            if (rf.full_name == "refs/remotes/origin/feature/2284-keyboard-command-shortcuts") {
                remote_ref = rf;
            } else if (rf.is_head) {
                head_ref = rf;
            }
        }
        assert (remote_ref != null && Oid.equal (remote_ref.peeled, remote_tip));
        assert (head_ref != null && head_ref.upstream != null && head_ref.upstream.behind == 2);
    }

    private static void test_fake_push_modes_and_deletes () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();
        // 1. Push new branch with -u + --tags
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feat/fake-push", "HEAD", true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.create_tag.begin (info, "v0.9-fake", "HEAD", "release tag", null, (o, r) => {
                try { fake.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        PushResult? new_res = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push",
                set_upstream = true,
                tags = true
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { new_res = fake.push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (new_res != null && new_res.refs.get (0).flag == PushRefFlag.NEW);
        bool saw_tag = false;
        foreach (var pr in new_res.refs) {
            if (pr.dst == "refs/tags/v0.9-fake" && pr.flag == PushRefFlag.NEW) {
                saw_tag = true;
            }
        }
        assert (saw_tag);

        // 2. Non-FF rejection + force-with-lease stale/valid + delete + remote rejection
        Oid remote_tip = st.add_remote_commit ("origin", "feat/fake-push", "Diverged remote commit");
        GLib.Error? non_ff = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push"
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { fake.push.end (r); } catch (GLib.Error e) { non_ff = e; }
                done ();
            });
        });
        assert (non_ff != null && non_ff is GitError.REJECTED_NON_FF);

        GLib.Error? stale_err = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push",
                force_with_lease_oid = "deadbeef00000000000000000000000000000000"
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { fake.push.end (r); } catch (GLib.Error e) { stale_err = e; }
                done ();
            });
        });
        assert (stale_err != null && stale_err is GitError.REJECTED_NON_FF);

        PushResult? forced = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push",
                force_with_lease_oid = remote_tip.hex
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { forced = fake.push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (forced != null && forced.refs.get (0).flag == PushRefFlag.FORCED);

        PushResult? del_res = null;
        TestAsync.run ((done) => {
            fake.push_delete.begin (info, "origin", "refs/heads/feat/fake-push", null, null, null, (o, r) => {
                try { del_res = fake.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (del_res != null && del_res.refs.get (0).flag == PushRefFlag.DELETED);

        st.push_rejection_reason = "branch protected";
        GLib.Error? rej = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () { remote = "origin", src_ref = "HEAD", dst_ref = "refs/heads/main" };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { fake.push.end (r); } catch (GLib.Error e) { rej = e; }
                done ();
            });
        });
        assert (rej != null && rej is GitError.REMOTE_REJECTED && "branch protected" in rej.message);
        st.push_rejection_reason = null;
    }

    private static void test_fake_pull_ff_and_merge_modes () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();
        // Clear dirty demo tree so branch switch is clean
        TestAsync.run ((done) => {
            fake.stage_all.begin (info, null, (o, r) => {
                try { fake.stage_all.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "Clean tree before pull test" }, null, (o, r) => {
                try { fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        // 1. FF pull on a branch at origin/feature/2284-keyboard-command-shortcuts when remote advances cleanly
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feat/fake-ff", "origin/feature/2284-keyboard-command-shortcuts", true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        st.add_remote_commit ("origin", "feature/2284-keyboard-command-shortcuts", "Upstream FF commit");
        PullResult? ff_out = null;
        TestAsync.run ((done) => {
            var req = new PullRequest () {
                remote = "origin",
                branch = "feature/2284-keyboard-command-shortcuts",
                mode = PullMode.FF_ONLY,
                autostash = true
            };
            fake.pull.begin (info, req, null, null, null, (o, r) => {
                try { ff_out = fake.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (ff_out != null && ff_out.status == PullStatus.OK && ff_out.fast_forward);

        // 2. Diverged branch: FF_ONLY fails with NOT_FAST_FORWARD, MERGE creates merge commit
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local ("feature/2284-keyboard-command-shortcuts"), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        GLib.Error? non_ff = null;
        TestAsync.run ((done) => {
            var req = new PullRequest () {
                remote = "origin",
                branch = "feature/2284-keyboard-command-shortcuts",
                mode = PullMode.FF_ONLY,
                autostash = true
            };
            fake.pull.begin (info, req, null, null, null, (o, r) => {
                try { fake.pull.end (r); } catch (GLib.Error e) { non_ff = e; }
                done ();
            });
        });
        assert (non_ff != null && non_ff is GitError.NOT_FAST_FORWARD);

        PullResult? m_out = null;
        TestAsync.run ((done) => {
            var req = new PullRequest () {
                remote = "origin",
                branch = "feature/2284-keyboard-command-shortcuts",
                mode = PullMode.MERGE,
                autostash = true
            };
            fake.pull.begin (info, req, null, null, null, (o, r) => {
                try { m_out = fake.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (m_out != null && m_out.status == PullStatus.OK && !m_out.fast_forward);
    }

    private static void test_fake_clone_adds_repository () {
        var fake = new FakeGitBackend ();
        var prog = new FakeProgressCollector ();
        RepoInfo? cloned = null;
        TestAsync.run ((done) => {
            var req = new CloneRequest () {
                url = "https://git.orbital.example/team/new-repo.git",
                directory = File.new_for_path ("/tmp/fake-clone-repo")
            };
            fake.clone.begin (req, prog, null, null, (o, r) => {
                try { cloned = fake.clone.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cloned != null && cloned.work_tree.get_path () == "/tmp/fake-clone-repo");
        assert (fake.clone_calls == 1);
        assert (prog.count >= 3);

        RepoInfo? opened = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/tmp/fake-clone-repo"), null, (o, r) => {
                try { opened = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (opened != null);
    }

    private static void test_fake_stage8_worktree_and_global_config () {
        var fake = new FakeGitBackend ();
        var info = fake.primary_state.info;

        var wt_path = File.new_for_path ("/demo/worktrees/wt-agent");
        TestAsync.run ((done) => {
            fake.worktree_add.begin (info, wt_path, "nogit/agent/fake-1", null, true, null, (o, r) => {
                try { fake.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        fake.primary_state.dirty_worktree_paths.add ("/demo/worktrees/wt-agent");
        GLib.Error? dirty_err = null;
        TestAsync.run ((done) => {
            fake.worktree_remove.begin (info, wt_path, false, null, (o, r) => {
                try { fake.worktree_remove.end (r); } catch (GLib.Error e) { dirty_err = e; }
                done ();
            });
        });
        assert (dirty_err is GitError.WORKTREE_DIRTY);

        TestAsync.run ((done) => {
            fake.worktree_remove.begin (info, wt_path, true, null, (o, r) => {
                try { fake.worktree_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        TestAsync.run ((done) => {
            fake.set_global_config.begin ("user.email", "fake@example.com", null, (o, r) => {
                try { fake.set_global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ConfigSnapshot? gcfg = null;
        TestAsync.run ((done) => {
            fake.global_config.begin (null, (o, r) => {
                try { gcfg = fake.global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (gcfg != null && gcfg.get_string ("user.email") == "fake@example.com");
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/fake_ops/branch_operations", test_fake_branch_operations);
        Test.add_func ("/fake_ops/config_remotes_and_init", test_fake_config_remotes_and_init);
        Test.add_func ("/fake_ops/fetch_remote_model", test_fake_fetch_remote_model);
        Test.add_func ("/fake_ops/push_modes_and_deletes", test_fake_push_modes_and_deletes);
        Test.add_func ("/fake_ops/pull_ff_and_merge_modes", test_fake_pull_ff_and_merge_modes);
        Test.add_func ("/fake_ops/clone_adds_repository", test_fake_clone_adds_repository);
        Test.add_func ("/fake_ops/stage8_worktree_and_global_config",
            test_fake_stage8_worktree_and_global_config);

        return Test.run ();
    }
}
