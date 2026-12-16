// Regression: a catalog reply from an OLD connection that arrives after a
// reconnect / host switch must not overwrite the NEW connection's list.
// Drives the real `schedulesProvider` (lib/state/features_state.dart) with a
// real DshClient over a fake carrier; the only fakes are the wire (carrier)
// and the active-connection selector. Use the bundled synthetic fixture,
// or point DSH_RECONNECT_FIXTURE at the shared fixture to cross-check it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/features_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../plugins/support/fake_plugin_host.dart';

const _defaultFixture = 'test/fixtures/schedule_reconnect_snapshots.json';

List<Object?> _items(Map<String, Object?> fixture, String key) =>
    ((fixture[key]! as Map)['items'] as List).cast<Object?>();

Future<void> _settle([int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _Conn extends Notifier<AsyncValue<HostConnection?>> {
  @override
  AsyncValue<HostConnection?> build() => const AsyncData(null);
  void set(AsyncValue<HostConnection?> v) => state = v;
}

final _connection = NotifierProvider<_Conn, AsyncValue<HostConnection?>>(_Conn.new);

void main() {
  final path = Platform.environment['DSH_RECONNECT_FIXTURE'] ?? _defaultFixture;
  final fixture = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final oldItems = _items(fixture, 'beforeDisconnect'); // title "Synthetic reminder", 2099-12-30
  final newItems = _items(fixture, 'afterReconnect'); // same id, newer updatedAt, 2099-12-31

  late ProviderContainer container;
  setUp(
    () => container = ProviderContainer(
      overrides: [activeConnectionProvider.overrideWith((ref) => ref.watch(_connection))],
    ),
  );
  tearDown(() => container.dispose());

  String? updatedAtOf(ProviderContainer c) => c.read(schedulesProvider).value?.single.updatedAt;
  final oldStamp = (oldItems.single! as Map)['updatedAt']! as String;
  final newStamp = (newItems.single! as Map)['updatedAt']! as String;

  test('fixtures differ in the way the test relies on', () {
    expect(oldStamp, isNot(newStamp));
    expect((oldItems.single! as Map)['kind'], 'once');
    expect((newItems.single! as Map)['kind'], 'once');
  });

  test('host switch: late catalog from the old connection does not replace the new list', () async {
    final oldHold = Completer<Object?>();
    final a = FakePluginCarrier()..handlers['schedule/catalog'] = (_) => oldHold.future;
    final b = FakePluginCarrier()..handlers['schedule/catalog'] = (_) => newItems;
    final clientA = DshClient.withCarrier(a);
    final clientB = DshClient.withCarrier(b);
    addTearDown(clientA.close);
    addTearDown(clientB.close);

    container.listen(schedulesProvider, (_, _) {});
    container.read(_connection.notifier).set(AsyncData(fakeHost(clientA)));
    await _settle();
    expect(a.argsOf('schedule/catalog'), hasLength(1), reason: 'old connection is asked and left pending');

    container.read(_connection.notifier).set(AsyncData(fakeHost(clientB)));
    await _settle();
    expect(updatedAtOf(container), newStamp);

    oldHold.complete(oldItems); // late reply
    await _settle();
    expect(updatedAtOf(container), newStamp, reason: 'stale reply from the old connection must be dropped');
  });

  test('same client, reconnect (HostReady) re-reads: the earlier in-flight read cannot win', () async {
    final firstHold = Completer<Object?>();
    var calls = 0;
    final carrier = FakePluginCarrier()
      ..handlers['schedule/catalog'] = (_) {
        calls++;
        return calls == 1 ? firstHold.future : newItems;
      };
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);

    container.listen(schedulesProvider, (_, _) {});
    container.read(_connection.notifier).set(AsyncData(fakeHost(client)));
    await _settle();
    expect(calls, 1);
    await client.mux.start(); // the app's own connection start; opens the $events link

    carrier.link!.push({
      'type': 'ready',
      'clientId': 'client-2',
      'host': {'home': '/home/u'},
    }); // reconnect
    await _settle();
    expect(calls, 2);
    expect(updatedAtOf(container), newStamp);

    firstHold.complete(oldItems); // late reply from the pre-reconnect read
    await _settle();
    expect(updatedAtOf(container), newStamp, reason: 'pre-reconnect reply must be dropped');
  });
}
