/*
 * FLauncher
 * Copyright (C) 2021  Étienne Fesser
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flauncher/gradients.dart';
import 'package:flauncher/providers/wallpaper_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mockito/mockito.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../mocks.mocks.dart';

MockSettingsService _createSettingsService({
  bool timeBasedWallpaperEnabled = false,
  bool unsplashSlideshowEnabled = false,
  int unsplashIntervalMinutes = 10,
  bool redditWallpaperEnabled = false,
  int redditIntervalMinutes = 10,
  List<String> redditSubreddits = const ['wallpapers'],
  String redditSort = 'hot',
  String redditClientId = '',
  String redditClientSecret = '',
  String? redditCurrentTitle,
  String? redditCurrentAuthor,
  String? redditCurrentSubreddit,
}) {
  final s = MockSettingsService();
  when(s.timeBasedWallpaperEnabled).thenReturn(timeBasedWallpaperEnabled);
  when(s.unsplashSlideshowEnabled).thenReturn(unsplashSlideshowEnabled);
  when(s.unsplashIntervalMinutes).thenReturn(unsplashIntervalMinutes);
  when(s.redditWallpaperEnabled).thenReturn(redditWallpaperEnabled);
  when(s.redditIntervalMinutes).thenReturn(redditIntervalMinutes);
  // A fresh list per read, like SharedPreferences.getStringList.
  when(s.redditSubreddits).thenAnswer((_) => List.of(redditSubreddits));
  when(s.redditSort).thenReturn(redditSort);
  when(s.redditClientId).thenReturn(redditClientId);
  when(s.redditClientSecret).thenReturn(redditClientSecret);
  when(s.redditCurrentTitle).thenReturn(redditCurrentTitle);
  when(s.redditCurrentAuthor).thenReturn(redditCurrentAuthor);
  when(s.redditCurrentSubreddit).thenReturn(redditCurrentSubreddit);
  return s;
}

void main() {
  late final _MockPathProviderPlatform pathProviderPlatform;
  setUpAll(() {
    pathProviderPlatform = _MockPathProviderPlatform();
    when(pathProviderPlatform.getApplicationDocumentsPath()).thenAnswer((_) => Future.value("."));
    PathProviderPlatform.instance = pathProviderPlatform;
  });

  test("pickWallpaper saves source file", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final settingsService = _createSettingsService();
    final wallpaperService = WallpaperService(settingsService);
    await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());

    final source = File("test_wallpaper_src");
    await source.writeAsBytes([0x01, 0x02]);
    addTearDown(() async {
      if (await source.exists()) await source.delete();
      final dest = File("./wallpaper");
      if (await dest.exists()) await dest.delete();
    });

    await wallpaperService.pickWallpaper(source);

    expect(await File("./wallpaper").exists(), isTrue);
    expect(await File("./wallpaper").readAsBytes(), [0x01, 0x02]);
  });

  test("pickWallpaperFromUri saves the selected image bytes", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('me.efesser.flauncher/method');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'loadContentUriImage') {
        return Uint8List.fromList([0x03, 0x04]);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final settingsService = _createSettingsService();
    final wallpaperService = WallpaperService(settingsService);
    await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());
    addTearDown(() async {
      final dest = File('./wallpaper');
      if (await dest.exists()) await dest.delete();
    });

    await wallpaperService.pickWallpaperFromUri('content://media/external/images/media/1');

    expect(await File('./wallpaper').readAsBytes(), [0x03, 0x04]);
  });

  test("setGradient", () async {
    final settingsService = _createSettingsService();
    final wallpaperService = WallpaperService(settingsService);

    await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());
    await wallpaperService.setGradient(FLauncherGradients.greatWhale);

    verify(settingsService.setGradientUuid(FLauncherGradients.greatWhale.uuid));
    expect(wallpaperService.wallpaper, null);
  });

  group("getGradient", () {
    test("without uuid from settings", () async {
      final settingsService = _createSettingsService();
      final wallpaperService = WallpaperService(settingsService);
      when(settingsService.gradientUuid).thenReturn(null);

      await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());
      final gradient = wallpaperService.gradient;

      expect(gradient, FLauncherGradients.nebula);
    });

    test("with uuid from settings", () async {
      final settingsService = _createSettingsService();
      final wallpaperService = WallpaperService(settingsService);
      when(settingsService.gradientUuid).thenReturn(FLauncherGradients.grassShampoo.uuid);
      await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());

      final gradient = wallpaperService.gradient;

      expect(gradient, FLauncherGradients.grassShampoo);
    });
  });

  group("reddit wallpaper", () {
    test("only one download runs at a time", () async {
      final settingsService = _createSettingsService(redditWallpaperEnabled: true);
      var requests = 0;
      final hang = Completer<http.Response>();
      final client = MockClient((_) {
        requests++;
        return hang.future;
      });
      final wallpaperService = WallpaperService(settingsService, httpClient: client);
      await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());
      await pumpEventQueue();
      expect(requests, 1); // the start-up fetch, now stalled

      wallpaperService.advanceRedditWallpaper();
      wallpaperService.advanceRedditWallpaper();
      await pumpEventQueue();
      expect(requests, 1);

      hang.complete(http.Response("down", 500));
      await pumpEventQueue();
      wallpaperService.dispose();
    });

    test("credit is null when disabled or file is missing", () async {
      final settingsService = _createSettingsService(
        redditWallpaperEnabled: false,
        redditCurrentSubreddit: 'wallpapers',
        redditCurrentAuthor: 'testuser',
      );
      final wallpaperService = WallpaperService(settingsService);
      await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());

      expect(wallpaperService.redditWallpaperCredit, isNull);
    });

    test("pickVideoWallpaper disables reddit wallpaper if enabled", () async {
      final settingsService = _createSettingsService(redditWallpaperEnabled: true);
      final wallpaperService = WallpaperService(settingsService);
      await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());

      final video = File("test_video.mp4");
      await video.writeAsBytes([0x01]);
      addTearDown(() async {
        if (await video.exists()) await video.delete();
        final dest = File("./wallpaper_video");
        if (await dest.exists()) await dest.delete();
      });

      await wallpaperService.pickVideoWallpaper(video);

      verify(settingsService.setRedditWallpaperEnabled(false)).called(1);
    });
  });

  group("wallpaper revision", () {
    test("unrelated settings change keeps revision", () async {
      final settingsService = _createSettingsService();
      final wallpaperService = WallpaperService(settingsService);
      await untilCalled(pathProviderPlatform.getApplicationDocumentsPath());
      await pumpEventQueue();
      final listener = verify(settingsService.addListener(captureAny)).captured.single as VoidCallback;

      final revision = wallpaperService.wallpaperRevision;
      listener();
      listener();

      expect(wallpaperService.wallpaperRevision, revision);
    });

    test("time-based tick with an unchanged video keeps revision", () {
      final video = File("./wallpaper_video")..writeAsBytesSync([0x01]);
      addTearDown(() {
        if (video.existsSync()) video.deleteSync();
      });
      fakeAsync((async) {
        final settingsService = _createSettingsService(timeBasedWallpaperEnabled: true);
        final wallpaperService = WallpaperService(settingsService);
        async.flushMicrotasks();
        expect(wallpaperService.wallpaperVideoFile, isNotNull);

        final revision = wallpaperService.wallpaperRevision;
        async.elapse(const Duration(minutes: 2, seconds: 1));

        expect(wallpaperService.wallpaperRevision, revision);
        wallpaperService.dispose();
      });
    });
  });
}

class _MockPathProviderPlatform extends Mock with MockPlatformInterfaceMixin implements PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() =>
      super.noSuchMethod(Invocation.method(#getApplicationDocumentsPath, []), returnValue: Future<String?>.value());
}
