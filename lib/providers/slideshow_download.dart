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

import 'package:http/http.dart' as http;

/// Limit for metadata, listing and token requests. `http.Client` has no
/// response timeout of its own, so a stalled connection would hang forever.
const Duration slideshowRequestTimeout = Duration(seconds: 15);

/// Limit for a whole image download.
const Duration slideshowDownloadTimeout = Duration(seconds: 45);

/// Images larger than this are rejected instead of filling the heap.
const int slideshowMaxImageBytes = 15 * 1024 * 1024;

/// Streams [uri] into [target] through a `.part` file so a half-written image
/// is never displayed. Returns null on a non-200 answer, an empty or oversized
/// body, or when [timeout] passes. Other errors are rethrown.
Future<File?> downloadSlideshowImage(
  http.Client client,
  Uri uri,
  File target, {
  Map<String, String> headers = const {},
  int maxBytes = slideshowMaxImageBytes,
  Duration timeout = slideshowDownloadTimeout,
}) async {
  final deadline = DateTime.now().add(timeout);
  Duration remaining() {
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) throw TimeoutException('download exceeded $timeout', timeout);
    return left;
  }

  final tmp = File('${target.path}.part');
  IOSink? sink;
  try {
    final response = await client.send(http.Request('GET', uri)..headers.addAll(headers)).timeout(remaining());
    final declared = response.contentLength;
    if (response.statusCode != 200 || (declared != null && declared > maxBytes)) {
      response.stream.listen(null).cancel().ignore();
      return null;
    }

    await target.parent.create(recursive: true);
    sink = tmp.openWrite();
    var received = 0;
    // Idle limit catches a stalled stream; remaining() catches a slow trickle.
    final left = remaining();
    await for (final chunk in response.stream.timeout(left < slideshowRequestTimeout ? left : slideshowRequestTimeout)) {
      received += chunk.length;
      if (received > maxBytes) throw _TooLarge();
      sink.add(chunk);
      remaining();
    }
    await sink.flush();
    await sink.close();
    sink = null;
    if (received == 0) {
      await tmp.delete();
      return null;
    }
    return await tmp.rename(target.path);
  } on TimeoutException {
    return null;
  } on _TooLarge {
    return null;
  } finally {
    if (sink != null) {
      await sink.close().catchError((_) {});
      if (await tmp.exists()) await tmp.delete();
    }
  }
}

class _TooLarge implements Exception {}
