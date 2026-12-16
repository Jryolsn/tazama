import 'package:flauncher/providers/phone_live_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps only screen and camera as live sources', () {
    final service = PhoneLiveService(events: const Stream.empty());
    var notified = 0;
    service.addListener(() => notified++);

    service.update({'source': 'screen', 'phone': 'Pixel'});
    expect(service.live, isTrue);
    expect(service.source, 'screen');
    expect(service.phone, 'Pixel');

    service.update({'source': 'screen', 'phone': 'Pixel'});
    expect(notified, 1);

    service.update({'source': 'bogus', 'phone': 'Pixel'});
    expect(service.live, isFalse);

    service.update({'source': '', 'phone': ''});
    expect(service.live, isFalse);
  });
}
