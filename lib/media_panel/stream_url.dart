/// Cleans a camera stream address typed by hand, e.g. `user:p@ss#1@192.168.1.20:554/stream1`.
///
/// Adds `rtsp://` when no scheme is given and percent-encodes the user name and password, so
/// characters such as `% # ? @ /` in a password don't break the address. Safe to run twice.
/// Returns null when the address can't be used.
String? cleanStreamUrl(String input) {
  var value = input.trim();
  if (value.isEmpty) return null;
  final schemeEnd = value.indexOf('://');
  final String scheme;
  if (schemeEnd < 0) {
    scheme = 'rtsp';
  } else {
    scheme = value.substring(0, schemeEnd);
    value = value.substring(schemeEnd + 3);
    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*$').hasMatch(scheme)) return null;
  }
  // The password may hold '@' or '/', so the host starts after the last '@'.
  final at = value.lastIndexOf('@');
  var rest = value;
  String? userInfo;
  if (at >= 0) {
    final raw = value.substring(0, at);
    rest = value.substring(at + 1);
    final colon = raw.indexOf(':');
    final user = colon < 0 ? raw : raw.substring(0, colon);
    final pass = colon < 0 ? null : raw.substring(colon + 1);
    userInfo = pass == null ? _encode(user) : '${_encode(user)}:${_encode(pass)}';
  }
  final candidate = '$scheme://${userInfo == null ? '' : '$userInfo@'}$rest';
  final uri = Uri.tryParse(candidate);
  if (uri == null || uri.host.isEmpty) return null;
  return candidate;
}

String _encode(String part) {
  String decoded;
  try {
    decoded = Uri.decodeComponent(part);
  } catch (_) {
    decoded = part;
  }
  return Uri.encodeComponent(decoded);
}
