// The workflows here keep the shape the reports rely on: pull requests stay offline and only they cancel a running job.
// Run with node --test.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const root = new URL('../../', import.meta.url);
const read = file => readFileSync(new URL(file, root), 'utf8');

test('only pull requests cancel active runs so main can publish a complete report', () => {
  const offline = read('.github/workflows/pr-ci.yml');
  assert.ok(offline.includes("cancel-in-progress: ${{ github.event_name == 'pull_request' }}"));
  assert.ok(offline.includes('group: pr-ci-${{ github.event.pull_request.number || github.ref }}'));
});

test('UI coverage requires all methods and lines across the VM and Mac runs', () => {
  const coverage = read('.github/workflows/pr-ci.yml').split('\n  ui-coverage:')[1].split('\n  benchmark:')[0];
  assert.match(coverage, /for shard in vm0 vm1 vm2 vm3 mac mac-launch; do test -s/);
  assert.ok(coverage.includes('dart tool/ci/quality/ui_coverage.dart --strict build/qa/ui.json - build/qa/reports/*.info'));
  assert.ok(coverage.includes('if: always()\n        uses: actions/upload-artifact'));
});

test('public PR jobs stay offline and live CI uses the single-pass runner', () => {
  const offline = read('.github/workflows/pr-ci.yml');
  const live = read('.github/workflows/live-relays.yml');
  assert.doesNotMatch(offline, /live_once\.dart|UPLINK_LIVE:\s*['"]?1/);
  assert.doesNotMatch(live, /pull_request|live_e2e\.dart|continue-on-error/);
  assert.match(live, /dart tool\/ci\/live_once\.dart/);
  assert.match(live, /include_files:\s*\n\s+description: [^\n]+\n\s+type: boolean\s+default: true/);
  assert.ok(live.includes("INCLUDE_FILES: ${{ github.event_name == 'schedule' || github.event_name == 'release' || inputs.include_files }}"));
  assert.match(live, /args=\(--without-files\)\s+if \[\[ "\$INCLUDE_FILES" == true \]\]; then args=\(\); fi/);
  for (const path of ['offline_shard.dart', 'browser_tests.dart', 'quality/ui_coverage.dart', 'perf/compare.dart']) {
    assert.ok(offline.includes(path), path);
  }
});
