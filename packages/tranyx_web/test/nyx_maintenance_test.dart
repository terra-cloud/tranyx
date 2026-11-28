import 'package:test/test.dart';
import 'package:tranyx_web/nyx_maintenance.dart';

void main() {
  test('Nyx chat is in maintenance and does not invite a Gemini send', () {
    expect(nyxMaintenance, isTrue);
    expect(nyxMaintenanceMessage, 'Nyx AI is under maintenance, check back soon');
  });
}
