import 'package:dsh_client/src/endpoint_compat.dart';
import 'package:dsh_client/src/errors.dart';

/// Test-path-only minimal consumer of `autonomy/status`. Not wired into
/// DshClient, providers or UI. One instance == one connection.
enum AutonomySupport { unknown, unsupported, supported }

enum AutonomyOutcome { page, unsupported, unknown, denied, refreshStopped }

class AutonomyResult {
  const AutonomyResult(this.outcome, {this.projection, this.error});
  final AutonomyOutcome outcome;
  final Map<String, dynamic>? projection;
  final DshRemoteException? error;
}

typedef AutonomyTransport = Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

class AutonomyStatusConsumer {
  AutonomyStatusConsumer(this._send, {required this.instanceId});

  static const endpoint = 'autonomy/status';
  static const invalidated = 'AUTONOMY_SNAPSHOT_INVALIDATED';

  final AutonomyTransport _send;
  final String instanceId;

  /// Per-connection: set only by a successful first page on this connection.
  AutonomySupport support = AutonomySupport.unknown;

  /// Last authoritative projection; cleared on any denied read.
  Map<String, dynamic>? projection;
  String? _cursor;

  Map<String, dynamic> _req(String id, {String? cursor, String? instance}) => {
    'protocolVersion': 0,
    'requestId': id,
    'instanceId': instance ?? instanceId,
    'cursor': ?cursor,
  };

  Future<AutonomyResult> readFirst(String requestId, {String? instance}) async {
    final res = await _send(_req(requestId, instance: instance));
    if (res['ok'] == true) {
      final value = (res['value'] as Map).cast<String, dynamic>();
      support = AutonomySupport.supported;
      projection = (value['projection'] as Map?)?.cast<String, dynamic>();
      _cursor = value['nextCursor'] as String?;
      return AutonomyResult(AutonomyOutcome.page, projection: projection);
    }
    final error = DshRemoteException.fromJson(res['error']);
    if (isRemoteEndpointAbsent(error, endpoint)) {
      // Same wire error: only this connection's history says which it is.
      if (support == AutonomySupport.supported) {
        projection = null;
        return AutonomyResult(AutonomyOutcome.unknown, error: error);
      }
      support = AutonomySupport.unsupported;
      return AutonomyResult(AutonomyOutcome.unsupported, error: error);
    }
    projection = null; // denied/other failure never keeps a prior grant
    _cursor = null;
    return AutonomyResult(AutonomyOutcome.denied, error: error);
  }

  /// Reads the next page. On snapshot invalidation the whole chain gets at most
  /// one first-page re-read; a second invalidation in the same chain stops.
  Future<AutonomyResult> readContinuation(String requestId, {required String rereadId, required String againId}) async {
    final cursor = _cursor!;
    final res = await _send(_req(requestId, cursor: cursor));
    if (res['ok'] == true) return const AutonomyResult(AutonomyOutcome.page);
    final error = DshRemoteException.fromJson(res['error']);
    if (error.code != invalidated) {
      projection = null;
      _cursor = null;
      return AutonomyResult(AutonomyOutcome.denied, error: error);
    }
    projection = null; // the old snapshot is no longer authoritative
    final fresh = await readFirst(rereadId); // the single re-read
    if (fresh.outcome != AutonomyOutcome.page || _cursor == null) return fresh;
    final res2 = await _send(_req(againId, cursor: _cursor));
    if (res2['ok'] == true) return const AutonomyResult(AutonomyOutcome.page);
    final error2 = DshRemoteException.fromJson(res2['error']);
    projection = null;
    _cursor = null;
    return AutonomyResult(
      error2.code == invalidated ? AutonomyOutcome.refreshStopped : AutonomyOutcome.denied,
      error: error2,
    );
  }
}
