// G3 expected-red record. Uses ONLY the product's own `isRemoteEndpointAbsent`
// against the recorded Node exchanges. Must stay red until the product has a
// connection-level support state; do not "fix" it by loosening the assertion.
import 'package:dsh_client/src/endpoint_compat.dart';
import 'package:dsh_client/src/errors.dart';
import 'package:test/test.dart';

import 'support/autonomy_wire_cases.dart';

void main() {
  final cases = AutonomyWireCases.load();
  const endpoint = 'autonomy/status';
  DshRemoteException err(String name) => DshRemoteException.fromJson(cases.response(name)['error']);

  test('8 recorded cases load', () => expect(cases.length, 8));

  test('legacy missing endpoint is absent (unsupported)', () {
    expect(isRemoteEndpointAbsent(err('legacy-not-supported'), endpoint), isTrue);
  });

  test('EXPECTED RED: same code after a supported first page must not read as absent', () {
    // The recorded error is byte-identical to the legacy one; only connection
    // history distinguishes them, and isRemoteEndpointAbsent has none.
    expect(isRemoteEndpointAbsent(err('unavailable-after-supported'), endpoint), isFalse);
  });
}
