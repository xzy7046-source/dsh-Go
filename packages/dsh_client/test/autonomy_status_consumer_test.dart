// G3 test-only Dart consumer over the recorded Node exchanges. Replays each
// recorded response only when the consumer's request equals the recorded one.
import 'package:test/test.dart';

import 'support/autonomy_status_consumer.dart';
import 'support/autonomy_wire_cases.dart';

class Replay {
  Replay(this.cases, this.script);
  final AutonomyWireCases cases;
  final List<String> script; // recorded case names, in the order the consumer must ask
  int calls = 0;

  Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    final name = script[calls++];
    expect(request, cases.request(name), reason: 'request #$calls must equal recorded "$name"');
    return cases.response(name);
  }
}

void main() {
  final cases = AutonomyWireCases.load();
  AutonomyStatusConsumer make(Replay r) => AutonomyStatusConsumer(r.call, instanceId: 'g3-test-instance');

  group('connection-level support state', () {
    test('legacy error on a fresh connection is unsupported', () async {
      final r = Replay(cases, ['legacy-not-supported']);
      final c = make(r);
      expect((await c.readFirst('legacy-not-supported')).outcome, AutonomyOutcome.unsupported);
      expect(c.support, AutonomySupport.unsupported);
    });

    test('same error after a supported first page is unknown, and drops the projection', () async {
      final r = Replay(cases, ['first-before', 'unavailable-after-supported']);
      final c = make(r);
      expect((await c.readFirst('first-before')).outcome, AutonomyOutcome.page);
      expect(c.support, AutonomySupport.supported);
      expect(c.projection!['auth'], 'granted');
      final res = await c.readFirst('unavailable-after-supported');
      expect(res.outcome, AutonomyOutcome.unknown);
      expect(c.support, AutonomySupport.supported);
      expect(c.projection, isNull);
    });

    test('a new connection starts unknown again, so the legacy error is unsupported', () async {
      final a = make(Replay(cases, ['first-before']));
      await a.readFirst('first-before');
      final b = make(Replay(cases, ['legacy-not-supported']));
      expect(b.support, AutonomySupport.unknown);
      expect((await b.readFirst('legacy-not-supported')).outcome, AutonomyOutcome.unsupported);
    });
  });

  group('denied read clears', () {
    test('instance-read-denied after a granted projection keeps nothing', () async {
      final r = Replay(cases, ['first-before', 'instance-read-denied']);
      final c = make(r);
      await c.readFirst('first-before');
      expect(c.projection, isNotNull);
      final res = await c.readFirst('instance-read-denied', instance: 'outside-test-scope');
      expect(res.outcome, AutonomyOutcome.denied);
      expect(res.error!.code, 'remote-access/denied');
      expect(res.projection, isNull);
      expect(c.projection, isNull);
      expect(c.support, AutonomySupport.supported); // denied is not "endpoint missing"
    });

    test('revoked and degraded first pages replace, never inherit, the old grant', () async {
      final c = make(Replay(cases, ['first-before', 'first-revoked', 'first-degraded']));
      await c.readFirst('first-before');
      await c.readFirst('first-revoked');
      expect(c.projection!['auth'], 'revoked');
      await c.readFirst('first-degraded');
      expect(c.projection!['auth'], 'unknown');
      expect(c.projection!['budget'], 'unknown');
    });
  });

  group('continuation invalidation, at most one re-read per chain', () {
    test('same-snapshot continuation succeeds with no re-read', () async {
      final r = Replay(cases, ['first-before', 'continuation-ok']);
      final c = make(r);
      await c.readFirst('first-before');
      final res = await c.readContinuation(
        'continuation-ok',
        rereadId: 'first-before',
        againId: 'continuation-after-change',
      );
      expect(res.outcome, AutonomyOutcome.page);
      expect(r.calls, 2);
    });

    test('invalidated once: exactly one first-page re-read, then the replayed invalidation stops', () async {
      final r = Replay(cases, [
        'first-before',
        'continuation-after-change',
        'first-before',
        'continuation-after-change',
      ]);
      final c = make(r);
      await c.readFirst('first-before');
      final res = await c.readContinuation(
        'continuation-after-change',
        rereadId: 'first-before',
        againId: 'continuation-after-change',
      );
      expect(res.outcome, AutonomyOutcome.refreshStopped);
      expect(res.error!.code, 'AUTONOMY_SNAPSHOT_INVALIDATED');
      expect(r.calls, 4, reason: '1 first + 1 invalid + 1 re-read + 1 invalid; no 5th call');
      expect(c.projection, isNull);
    });
  });
}
