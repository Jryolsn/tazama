import 'dart:convert';

import 'package:flauncher/home_assistant/home_assistant_service.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// A Home Assistant dashboard in a web view, signed in with the long-lived token.
class HomeAssistantDashboard extends StatefulWidget {
  final HomeAssistantService ha;
  final String path;

  const HomeAssistantDashboard({super.key, required this.ha, required this.path});

  @override
  State<HomeAssistantDashboard> createState() => _HomeAssistantDashboardState();
}

class _HomeAssistantDashboardState extends State<HomeAssistantDashboard> {
  late final WebViewController _controller;
  late final Uri _origin;
  String? _error;

  @override
  void initState() {
    super.initState();
    _origin = Uri.parse(widget.ha.url!);
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0B0D1A))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) =>
            isSameOrigin(_origin, request.url) ? NavigationDecision.navigate : NavigationDecision.prevent,
        onWebResourceError: (error) {
          if (error.isForMainFrame != false && mounted) setState(() => _error = error.description);
        },
      ));
    _open();
  }

  void _open() {
    final base = widget.ha.url!;
    // The frontend reads its session from localStorage; a far expiry keeps it from trying to refresh.
    // The copy is wiped again when the dashboard closes.
    final tokens = jsonEncode({
      'hassUrl': base,
      'clientId': '$base/',
      'access_token': widget.ha.token,
      'token_type': 'Bearer',
      'expires_in': 1800,
      'refresh_token': '',
      'expires': 4102444800000,
    });
    final target = jsonEncode('$base/${widget.path}');
    final html = '<html><body style="background:#0b0d1a"><script>'
        'localStorage.setItem("hassTokens", ${jsonEncode(tokens)});'
        'location.replace($target);'
        '</script></body></html>';
    setState(() => _error = null);
    _controller.loadHtmlString(html, baseUrl: base);
  }

  @override
  void dispose() {
    // Don't leave the token in the web view's storage on disk.
    clearHaWebStorage().catchError((Object e) => debugPrint('Could not clear web view storage: $e'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0B0D1A),
        body: _error == null
            ? WebViewWidget(controller: _controller)
            : Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.white54),
                  const SizedBox(height: 12),
                  const Text("Home Assistant didn't answer", style: TextStyle(fontSize: 20)),
                  const SizedBox(height: 4),
                  Text(_error!, style: const TextStyle(color: Colors.white54)),
                  const SizedBox(height: 20),
                  FilledButton(autofocus: true, onPressed: _open, child: const Text('Try again')),
                ]),
              ),
      );
}

/// Pages from the Home Assistant server (and the local bootstrap page) may load; links elsewhere don't.
@visibleForTesting
bool isSameOrigin(Uri origin, String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme == 'about' || uri.scheme == 'data' || uri.scheme == 'blob') return true;
  return uri.scheme == origin.scheme && uri.host == origin.host && uri.port == origin.port;
}
