import 'package:flauncher/models/app.dart';
import 'package:flauncher/widgets/app_menu.dart';
import 'package:flutter/material.dart';

/// Settings > Apps > app: the same [AppMenu] as holding OK on the app.
class AppDetailsPage extends StatelessWidget {
  static const String routeName = "app_details_page";

  final App application;

  const AppDetailsPage({super.key, required this.application});

  @override
  Widget build(BuildContext context) =>
      AppMenu(application: application, onClose: (_) => Navigator.of(context).pop());
}
