import 'dart:typed_data';

import 'package:flauncher/providers/watch_next_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

Map<String, dynamic> _item(int id) => {'id': id, 'title': 'Item $id', 'posterUri': 'content://poster/$id'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockFLauncherChannel channel;

  setUp(() {
    channel = MockFLauncherChannel();
    when(channel.checkWatchNextPermission()).thenAnswer((_) async => true);
    when(channel.loadContentUriImage(any)).thenAnswer((_) async => Uint8List.fromList([1, 2, 3]));
  });

  test("poster cache only keeps posters for the current items", () async {
    when(channel.getWatchNextItems()).thenAnswer((_) async => [_item(1), _item(2)]);
    final service = WatchNextService(channel);
    await pumpEventQueue();
    expect(service.posterCacheSize, 2);

    when(channel.getWatchNextItems()).thenAnswer((_) async => [_item(3), _item(4), _item(5)]);
    await service.refreshItems();
    await pumpEventQueue();

    expect(service.posterCacheSize, 3);
    expect(service.getCachedPoster('content://poster/1'), isNull);
    expect(service.getCachedPoster('content://poster/5'), isNotNull);
    service.dispose();
  });

  test("a failed poster is fetched again after retryFailedPosters", () async {
    when(channel.getWatchNextItems()).thenAnswer((_) async => [_item(1)]);
    when(channel.loadContentUriImage(any)).thenThrow(Exception("offline"));
    final service = WatchNextService(channel);
    await pumpEventQueue();
    expect(service.hasPosterLoadFailed('content://poster/1'), isTrue);
    expect(service.getPosterUriForItem(service.items.first), 'placeholder://1');

    when(channel.loadContentUriImage(any)).thenAnswer((_) async => Uint8List.fromList([1]));
    service.retryFailedPosters();
    await pumpEventQueue();

    verify(channel.loadContentUriImage('content://poster/1')).called(2);
    expect(service.getCachedPoster('content://poster/1'), isNotNull);
    expect(service.getPosterUriForItem(service.items.first), 'content://poster/1');
    service.dispose();
  });

  test("no refreshes while paused", () async {
    when(channel.getWatchNextItems()).thenAnswer((_) async => [_item(1)]);
    final service = WatchNextService(channel);
    await pumpEventQueue();
    service.pause();
    clearInteractions(channel);
    // The periodic timer is gone, so nothing is fetched until resume().
    await Future<void>.delayed(const Duration(milliseconds: 50));
    verifyNever(channel.getWatchNextItems());
    await service.resume();
    verify(channel.getWatchNextItems()).called(1);
    service.dispose();
  });
}
