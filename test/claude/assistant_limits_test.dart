import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:uplink_core/uplink_core.dart' as core;

// Recorded from ClaudeAgent.sleepWatch, ClaudeShell._run and ClaudeRunner in 9d214343d.
// marker suffix, shell ended meanwhile, microseconds left, code, delay, restart
const _outcomes = [
  (' 17\n', true, -1, 17, null, false),
  ('\t-3 output', false, 99, -3, null, false),
  ('bogus', false, 0, 0, null, false),
  ('', false, -1, 0, null, false),
  (null, true, -1, 130, null, false),
  (null, false, -1, 124, null, true),
  (null, false, 0, null, 0, false),
  (null, false, 987, null, 987, false),
  (null, false, 1500000, null, 1000000, false),
];


void main() {
  test('the marker, interruption and deadline resolve in order', () {
    for (final (trailer, ended, left, code, wait, restart) in _outcomes) {
      final step = core.assistantPoll(trailer: trailer, ended: ended, leftUs: left);
      expect((step.code, step.waitUs, step.restart), (code, wait, restart));
    }
  });

  test('a sleep requires more than the full tick and tolerance', () {
    expect(core.assistantSlept(95000000), isFalse);
    expect(core.assistantSlept(95000001), isTrue);
    expect(ClaudeAgent.sleepTick.inSeconds, 5);
    expect(ClaudeAgent.sleptAfter.inSeconds, 90);
  });

  test('task deadlines keep the old host limits and the shell timeout is overridable', () {
    final limits = ClaudeAgent.limits;
    expect((limits.claim, limits.beat, limits.doing, limits.ready), (1500, 20000, 2500, 30000));
    expect((ClaudeAgent.connectWait.inSeconds, ClaudeAgent.receiveWait.inSeconds), (20, 600));
    expect((ClaudeRunner.fileWait.inSeconds, ClaudeRunner.endWait.inSeconds), (300, 30));
    expect((ClaudeShell('.').timeout.inSeconds, limits.interrupt), (1200, 3000));
    expect(ClaudeShell('.', timeout: Duration.zero).timeout, Duration.zero);
  });
}
