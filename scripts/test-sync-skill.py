#!/usr/bin/env python3
"""Exercise skill syncing against disposable local Git repositories."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("sync-skill.sh")
SKILLS = ("architecture-sync", "prompt-workflow")


class SkillSyncTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="test-skill-sync-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.env = dict(os.environ)
        for key in list(self.env):
            if key.startswith("GIT_"):
                del self.env[key]
        self.env.update(
            GIT_CONFIG_GLOBAL=os.devnull,
            GIT_CONFIG_NOSYSTEM="1",
            GIT_AUTHOR_NAME="Skill sync test",
            GIT_AUTHOR_EMAIL="test@example.invalid",
            GIT_COMMITTER_NAME="Skill sync test",
            GIT_COMMITTER_EMAIL="test@example.invalid",
            TMPDIR=str(self.root / "tmp"),
        )
        (self.root / "tmp").mkdir()
        self.shared = self.init("shared")
        (self.shared / "LICENSE").write_text("Fixture license\n")
        self.commit(self.shared, "Existing shared repository")
        for skill in SKILLS:
            snapshot = self.init(skill)
            (snapshot / "SKILL.md").write_text(f"{skill}\ninitial\n")
            self.commit(snapshot, "Fresh snapshot")
            self.git(self.shared, "subtree", "add", f"--prefix={skill}", str(snapshot), "master")
        self.remote = self.root / "remote.git"
        self.run_cmd(["git", "clone", "--bare", str(self.shared), str(self.remote)])
        self.local = self.init("hdjanitor")
        (self.local / "scripts").mkdir()
        shutil.copy2(SCRIPT, self.local / "scripts/sync-skill.sh")
        (self.local / "app.txt").write_text("Untouched app\n")
        self.commit(self.local, "Existing application")
        for skill in SKILLS:
            tip = self.git(self.shared, "subtree", "split", f"--prefix={skill}")
            self.git(self.local, "fetch", str(self.shared), tip)
            self.git(self.local, "subtree", "add", f"--prefix=.agents/skills/{skill}", tip)
        self.env.update(
            GIT_CONFIG_COUNT="1",
            GIT_CONFIG_KEY_0=f"url.{self.remote.as_uri()}.insteadOf",
            GIT_CONFIG_VALUE_0="https://github.com/3den/skills.git",
        )

    def run_cmd(self, args, cwd=None, check=True):
        result = subprocess.run(args, cwd=cwd, env=self.env, text=True, capture_output=True)
        if check and result.returncode:
            self.fail(f"{args}\n{result.stdout}\n{result.stderr}")
        return result

    def git(self, repo, *args):
        return self.run_cmd(["git", "-C", str(repo), *args]).stdout.strip()

    def init(self, name):
        repo = self.root / name
        self.run_cmd(["git", "init", "-q", "-b", "master", str(repo)])
        return repo

    def commit(self, repo, message):
        self.git(repo, "add", ".")
        self.git(repo, "commit", "-qm", message)

    def sync(self, action, skill="architecture-sync", check=True):
        return self.run_cmd(["bash", "scripts/sync-skill.sh", action, skill], cwd=self.local, check=check)

    def local_skill(self, skill="architecture-sync"):
        return self.local / ".agents/skills" / skill

    def upstream_edit(self, text):
        (self.shared / "architecture-sync/SKILL.md").write_text(text)
        self.commit(self.shared, "Upstream edit")
        self.git(self.shared, "push", str(self.remote), "master")

    def test_round_trip_and_repeated_syncs(self):
        other = self.git(self.local, "rev-parse", "HEAD:.agents/skills/prompt-workflow")
        (self.local_skill() / "SKILL.md").write_text("Local edit\n")
        self.commit(self.local, "Local skill edit")
        self.sync("push")
        self.assertEqual(self.git(self.remote, "show", "master:architecture-sync/SKILL.md"), "Local edit")
        remote_head = self.git(self.remote, "rev-parse", "master")
        self.sync("push")
        self.assertEqual(self.git(self.remote, "rev-parse", "master"), remote_head)
        self.git(self.shared, "fetch", str(self.remote), "master")
        self.git(self.shared, "merge", "--ff-only", "FETCH_HEAD")
        self.upstream_edit("Local edit\nUpstream edit\n")
        self.sync("pull")
        self.assertEqual((self.local_skill() / "SKILL.md").read_text(), "Local edit\nUpstream edit\n")
        local_head = self.git(self.local, "rev-parse", "HEAD")
        self.sync("pull")
        self.assertEqual(self.git(self.local, "rev-parse", "HEAD"), local_head)
        self.sync("push", "prompt-workflow")
        self.sync("pull", "prompt-workflow")
        self.assertEqual(self.git(self.local, "rev-parse", "HEAD:.agents/skills/prompt-workflow"), other)
        self.assertEqual((self.local / "app.txt").read_text(), "Untouched app\n")
        self.assertEqual(self.git(self.local, "status", "--porcelain"), "")
        # A new consumer clone must have all ancestry needed for another edit.
        clone = self.root / "fresh-hdjanitor"
        self.run_cmd(["git", "clone", str(self.local), str(clone)])
        self.local = clone
        (self.local_skill() / "new-reference.md").write_text("Fresh clone edit\n")
        self.commit(self.local, "Edit from a fresh clone")
        self.sync("push")
        self.sync("pull")
        self.assertEqual(self.git(self.remote, "show", "master:architecture-sync/new-reference.md"), "Fresh clone edit")
        self.assertEqual(list((self.root / "tmp").glob("hdjanitor-skills.*")), [])

    def test_dirty_tree_and_invalid_arguments(self):
        head = self.git(self.local, "rev-parse", "HEAD")
        (self.local / "untracked.txt").write_text("Keep me\n")
        result = self.sync("pull", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Commit or stash", result.stderr)
        self.assertEqual(self.git(self.local, "rev-parse", "HEAD"), head)
        for action, skill in [("delete", "architecture-sync"), ("push", "../other")]:
            self.assertEqual(self.sync(action, skill, check=False).returncode, 2)

    def test_pull_conflict_keeps_local_recovery(self):
        (self.local_skill() / "SKILL.md").write_text("Local version\n")
        self.commit(self.local, "Local edit")
        self.upstream_edit("Upstream version\n")
        result = self.sync("pull", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("git merge --abort", result.stderr)
        self.assertTrue(self.git(self.local, "ls-files", "--unmerged"))
        self.git(self.local, "merge", "--abort")
        self.assertEqual((self.local_skill() / "SKILL.md").read_text(), "Local version\n")

    def test_push_conflict_keeps_local_tree_clean(self):
        (self.local_skill() / "SKILL.md").write_text("Local version\n")
        self.commit(self.local, "Local edit")
        self.upstream_edit("Upstream version\n")
        remote_head = self.git(self.remote, "rev-parse", "master")
        result = self.sync("push", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Temporary files retained", result.stderr)
        self.assertEqual(self.git(self.remote, "rev-parse", "master"), remote_head)
        self.assertEqual(self.git(self.local, "status", "--porcelain"), "")
        retained = list((self.root / "tmp").glob("hdjanitor-skills.*/shared"))
        self.assertEqual(len(retained), 1)
        self.assertTrue(self.git(retained[0], "ls-files", "--unmerged"))

    def test_rejected_push_preserves_remote_and_recovery_commit(self):
        hook = self.remote / "hooks/pre-receive"
        hook.write_text("#!/bin/sh\nexit 1\n")
        hook.chmod(0o755)
        remote_head = self.git(self.remote, "rev-parse", "master")
        (self.local_skill() / "SKILL.md").write_text("Local version\n")
        self.commit(self.local, "Local edit")
        result = self.sync("push", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.git(self.remote, "rev-parse", "master"), remote_head)
        retained = list((self.root / "tmp").glob("hdjanitor-skills.*/shared"))
        self.assertEqual(len(retained), 1)
        self.assertEqual(self.git(retained[0], "show", "HEAD:architecture-sync/SKILL.md"), "Local version")
        self.assertEqual(self.git(self.local, "status", "--porcelain"), "")


if __name__ == "__main__":
    unittest.main()
