// G3 batch: the test-path consumer over the REAL DshRpc + DshHttpCarrier
// envelope/unwrapping (not the in-memory Replay).
//  * "dart-stub-http": responses come from a Dart loopback HttpServer serving
//    the recorded Node responses. Proves carrier unwrapping only; NOT Node.
//  * "node-loopback": runs only when DSH_G3_LOOPBACK_URL points at Sol's
//    loopback Node gateway (registered test endpoint); otherwise skipped.
// Test-only: no DshClient/UI/lockfile change; no real credentials.
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/src/carrier.dart';
import 'package:dsh_client/src/connection.dart';
import 'package:dsh_client/src/rpc.dart';
import 'package:test/test.dart';

import 'support/autonomy_status_consumer.dart';
import 'support/autonomy_wire_cases.dart';

/// Sends the consumer's request through DshRpc; maps thrown Remote errors back
/// to the `{ok:false,error}` shape the consumer reads, so the path under test
/// is the real carrier decode.
AutonomyTransport rpcTransport(DshRpc rpc, List<Map<String, dynamic>> seen) => (request) async {
  seen.add(request);
  final r = await rpc.callResult('autonomy/status', {'request': request});
  return switch (r) {
    RpcOk(:final value) => {'ok': true, 'value': value},
    RpcError(:final error) => {
      'ok': false,
      'error': {'code': error.code, 'message': error.message, 'details': error.details},
    },
  };
};

Future<void> sequence(DshRpc rpc, AutonomyWireCases cases, List<Map<String, dynamic>> seen) async {
  // a fresh connection: legacy error => unsupported
  final c = AutonomyStatusConsumer(rpcTransport(rpc, seen), instanceId: 'g3-test-instance');
  expect((await c.readFirst('legacy-not-supported')).outcome, AutonomyOutcome.unsupported);
}

void main() {
  final cases = AutonomyWireCases.load();

  group('dart-stub-http (carrier only, not Node)', () {
    late HttpServer server;
    late List<String> script;
    final seenByServer = <Map<String, dynamic>>[];

    setUp(() async {
      seenByServer.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final env = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
        final request = ((env['payload'] as Map)['args'] as Map)['request'] as Map<String, dynamic>;
        seenByServer.add(request);
        final name = script.removeAt(0);
        expect(req.uri.path, '/api/autonomy/status');
        expect(request, cases.request(name));
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'type': 'server-response', 'rpcId': env['rpcId'], 'result': cases.response(name)}));
        await req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    DshRpc rpc() => DshRpc(DshHttpCarrier(DshConnection(Uri.parse('http://127.0.0.1:${server.port}'))));

    test('legacy then supported then same error => unsupported / page / unknown (per connection)', () async {
      script = ['legacy-not-supported'];
      final seen = <Map<String, dynamic>>[];
      final a = AutonomyStatusConsumer(rpcTransport(rpc(), seen), instanceId: 'g3-test-instance');
      expect((await a.readFirst('legacy-not-supported')).outcome, AutonomyOutcome.unsupported);

      script = ['first-before', 'unavailable-after-supported'];
      final b = AutonomyStatusConsumer(rpcTransport(rpc(), seen), instanceId: 'g3-test-instance');
      expect((await b.readFirst('first-before')).outcome, AutonomyOutcome.page);
      expect((await b.readFirst('unavailable-after-supported')).outcome, AutonomyOutcome.unknown);
      expect(b.projection, isNull);
    });

    test('denied read clears the prior grant', () async {
      script = ['first-before', 'instance-read-denied'];
      final c = AutonomyStatusConsumer(rpcTransport(rpc(), []), instanceId: 'g3-test-instance');
      await c.readFirst('first-before');
      final r = await c.readFirst('instance-read-denied', instance: 'outside-test-scope');
      expect(r.outcome, AutonomyOutcome.denied);
      expect(c.projection, isNull);
    });

    test('invalidated chain: exactly one re-read, second invalidation stops', () async {
      script = ['first-before', 'continuation-after-change', 'first-before', 'continuation-after-change'];
      final c = AutonomyStatusConsumer(rpcTransport(rpc(), []), instanceId: 'g3-test-instance');
      await c.readFirst('first-before');
      final r = await c.readContinuation(
        'continuation-after-change',
        rereadId: 'first-before',
        againId: 'continuation-after-change',
      );
      expect(r.outcome, AutonomyOutcome.refreshStopped);
      expect(script, isEmpty);
    });
  });

  final url = Platform.environment['DSH_G3_LOOPBACK_URL'];
  group('node-loopback (Sol gateway, registered test endpoint)', () {
    // One call to this = one new connection (fresh DshConnection + consumer).
    AutonomyStatusConsumer connect() => AutonomyStatusConsumer(
      rpcTransport(DshRpc(DshHttpCarrier(DshConnection(Uri.parse(url!)))), []),
      instanceId: 'g3-test-instance',
    );

    test('1 legacy vs unavailable-after-supported, per connection', () async {
      final a = connect();
      expect((await a.readFirst('legacy-not-supported')).outcome, AutonomyOutcome.unsupported);
      final b = connect();
      expect((await b.readFirst('first-before')).outcome, AutonomyOutcome.page);
      expect((await b.readFirst('unavailable-after-supported')).outcome, AutonomyOutcome.unknown);
      expect(b.support, AutonomySupport.supported);
      expect(b.projection, isNull);
      final c = connect(); // does not inherit b's judgement
      expect(c.support, AutonomySupport.unknown);
      expect((await c.readFirst('legacy-not-supported')).outcome, AutonomyOutcome.unsupported);
    });

    test('2 same snapshot across pages; denied read carries no projection and clears the grant', () async {
      final c = connect();
      final first = await c.readFirst('first-before');
      expect(first.projection!['auth'], 'granted');
      final page = await c.readContinuation(
        'continuation-ok',
        rereadId: 'first-before',
        againId: 'continuation-after-change',
      );
      expect(page.outcome, AutonomyOutcome.page);
      final denied = await c.readFirst('instance-read-denied', instance: 'outside-test-scope');
      expect(denied.outcome, AutonomyOutcome.denied);
      expect(denied.projection, isNull);
      expect(c.projection, isNull);
    });

    test('3 invalidation: exactly one first-page re-read, second invalidation stops', () async {
      final c = connect();
      await c.readFirst('first-before');
      final r = await c.readContinuation(
        'continuation-after-change',
        rereadId: 'first-before',
        againId: 'continuation-after-change',
      );
      expect(r.outcome, AutonomyOutcome.refreshStopped);
      expect(r.error!.code, 'AUTONOMY_SNAPSHOT_INVALIDATED');
    });

    test('4 synthetic revoked / authority-unavailable replace the old grant (test source, not Kotlin)', () async {
      final c = connect();
      await c.readFirst('first-before');
      await c.readFirst('first-revoked');
      expect(c.projection!['auth'], 'revoked');
      await c.readFirst('first-degraded');
      expect(c.projection!['auth'], 'unknown');
      expect(c.projection!['budget'], 'unknown');
    });
  }, skip: url == null ? 'DSH_G3_LOOPBACK_URL not set: start the Node loopback runner' : false);
}
