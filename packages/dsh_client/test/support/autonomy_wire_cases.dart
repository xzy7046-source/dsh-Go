import 'dart:convert';
import 'dart:io';

/// Eight recorded Node gateway exchanges for `autonomy/status` (research repo
/// `c1dab3d`, contract `91ce6a0`). Test input only: not a production path.
class AutonomyWireCases {
  AutonomyWireCases._(this._byName);

  factory AutonomyWireCases.load() {
    final doc = jsonDecode(File('test/fixtures/autonomy_status_wire_cases.json').readAsStringSync()) as Map;
    final calls = (doc['calls'] as List).cast<Map<String, dynamic>>();
    return AutonomyWireCases._({for (final c in calls) c['name'] as String: c});
  }

  final Map<String, Map<String, dynamic>> _byName;

  int get length => _byName.length;
  Map<String, dynamic> request(String name) => (_byName[name]!['request'] as Map).cast<String, dynamic>();
  Map<String, dynamic> response(String name) => (_byName[name]!['response'] as Map).cast<String, dynamic>();
}
