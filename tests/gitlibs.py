import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

LOCKER = sys.argv.pop(1)
ENV = dict(os.environ, GIT_CONFIG_GLOBAL='/dev/null', GIT_CONFIG_NOSYSTEM='1')
COMMIT = b'tree %s\nauthor A <a@example.invalid> 0 +0000\ncommitter A <a@example.invalid> 0 +0000\n\nfixture\n'


def git(*args, input=None):
    return subprocess.run(['git', *args], input=input, stdout=subprocess.PIPE, env=ENV, check=True).stdout


class GitlibsTest(unittest.TestCase):
    def lock(self, commit, tags):
        """Locks a home whose only gitlib checks out `commit`, with %s standing for its tree, tagged with `tags`.
        Returns the commit's raw bytes and its lock entry."""
        with tempfile.TemporaryDirectory() as home:
            repo = Path(home, '.gitlibs/_repos/https/example.invalid/lib')
            git('init', '--quiet', '--bare', repo)
            git('--git-dir', repo, 'remote', 'add', 'origin', 'https://example.invalid/lib.git')
            blob = git('--git-dir', repo, 'hash-object', '-w', '--stdin', input=b'{}\n').decode().strip()
            tree = git('--git-dir', repo, 'mktree', input=f'100644 blob {blob}\tdeps.edn\n'.encode()).strip()
            raw = commit % tree
            rev = git('--git-dir', repo, 'hash-object', '--literally', '-w', '-t', 'commit', '--stdin', input=raw).decode().strip()
            for tag in tags:
                git('--git-dir', repo, 'tag', tag, rev)
            git('--git-dir', repo, 'worktree', 'add', '--quiet', '--detach', Path(home, '.gitlibs/libs/test/lib', rev), rev)
            return raw, json.loads(subprocess.check_output([LOCKER, home]))['git'][f'test/lib/{rev}']

    def test_commit_object_keeps_non_utf8_bytes(self):
        raw, entry = self.lock(COMMIT.replace(b'\n\nfixture', b'\nencoding ISO-8859-1\n\ncaf\xe9'), ['v1'])
        self.assertEqual(raw, base64.b64decode(entry['commit_object']))

    def test_tag_names_keep_non_breaking_spaces(self):
        _, entry = self.lock(COMMIT, ['v1\u00a0beta', 'v2'])
        self.assertEqual(['v1\u00a0beta', 'v2'], entry['tags'])


if __name__ == '__main__':
    unittest.main()
