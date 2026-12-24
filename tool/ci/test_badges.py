"""Tests the website's CI badges (tool/ci/ci_badges.py): which run counts as the latest, how each result is drawn, and
how long one is kept when GitHub does not answer. Run from the root: python3 -B -m unittest tool.ci.test_badges."""

import json
import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree

from tool.ci.ci_badges import latest, refresh, svg


def run(number, result, **fields):
    return dict({'head_branch': 'main', 'status': 'completed', 'event': 'push',
                 'id': number, 'conclusion': result, 'head_sha': 'a' * 40}, **fields)


class BadgeTest(unittest.TestCase):
    def test_latest_result_is_not_latest_success(self):
        def get(url):
            self.assertIn('branch=main&status=completed', url)
            runs = [run(108, 'success', head_branch='fork'), run(107, 'failure', event='pull_request'),
                    run(106, None, status='in_progress'), run(105, 'cancelled'),
                    run(104, 'failure'), run(103, 'success')]
            return dict(total_count=len(runs), workflow_runs=runs)
        self.assertEqual(latest('Uplink', 'pr-ci.yml', get)['run'], 104)

    def test_cancelled_page(self):
        def get(url):
            runs = [run(i, 'cancelled') for i in range(101, 1, -1)] if url.endswith('page=1') else [run(1, 'success')]
            return dict(total_count=101, workflow_runs=runs)
        self.assertEqual(latest('repo', 'ci.yml', get)['run'], 1)

    def test_render(self):
        for result, word in [('success', 'passing'), ('failure', 'failing'), ('timed_out', 'failing'),
                             ('neutral', 'neutral'), ('skipped', 'skipped'), ('unknown', 'unknown')]:
            image = ElementTree.fromstring(svg('A & B', run(1, result)))
            self.assertEqual(image.attrib['aria-label'], 'A & B CI · ' + word)

    def test_cache_and_expiry(self):
        badges = {'uplink': dict(label='Uplink', repo='Uplink', workflow='pr-ci.yml')}
        def offline(url):
            raise OSError('Offline')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            image = root / 'public/uplink.svg'
            self.assertFalse(refresh(root, badges, 100, lambda _: dict(total_count=1, workflow_runs=[run(1, 'success')])))
            self.assertFalse(refresh(root, badges, 110, offline))
            self.assertTrue(refresh(root, badges, 350, offline))
            self.assertIn('passing', image.read_text())
            self.assertTrue(refresh(root, badges, 7400, offline))
            self.assertIn('stale', image.read_text())
            self.assertEqual(json.loads((root / 'state.json').read_text())['uplink']['run'], 1)
