import 'package:flauncher/providers/phone_live_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps only screen and camera as live sources', () {
    final service = PhoneLiveService(events: const Stream.empty(), previewEvents: const Stream.empty());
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

  test('the Phone widget shows only while a cast plays', () {
    final service = PhoneLiveService(events: const Stream.empty(), previewEvents: const Stream.empty());
    expect(service.screenVisible, isFalse);

    service.update({'source': 'screen', 'phone': 'Pixel'});
    expect(service.screenVisible, isFalse);

    service.updatePreview({'state': 'playing', 'width': 1080, 'height': 2400});
    expect(service.screenVisible, isTrue);
    expect(service.previewAspect, closeTo(0.45, 0.001));

    service.updatePreview({'state': 'paused', 'width': 0, 'height': 0});
    expect(service.screenVisible, isFalse);
    expect(service.previewAspect, closeTo(0.45, 0.001));

    service.updatePreview({'state': 'playing', 'width': 1080, 'height': 2400});
    service.update({'source': 'camera', 'phone': 'Pixel'});
    expect(service.screenVisible, isFalse);
  });
}
