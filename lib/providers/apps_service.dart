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
import 'dart:collection';
import 'package:collection/collection.dart' as collection;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:drift/drift.dart';
import 'package:flauncher/database.dart';
import 'package:flauncher/flauncher_channel.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import 'dart:ui' as ui;

import '../models/app.dart';
import '../models/category.dart';
import '../models/web_shortcut.dart';

class AppsService extends ChangeNotifier
{
  final FLauncherChannel _fLauncherChannel;
  final FLauncherDatabase _database;

  bool _initialized = false;
  Object? _initError;
  Future<void> _taskQueue = Future.value();
  int _layoutVersion = 0;

  List<LauncherSection> _launcherSections = List.empty(growable: true);
  Map<String, App> _applications = Map();
  Map<String, Uint8List> _iconCache = Map();
  Map<String, Uint8List> _bannerCache = Map();

  Map<int, Category> _categoriesById = Map();

  static const String _webShortcutsKey = 'web_shortcuts';
  static const String _webKeepDataKey = 'web_shortcuts_keep_data';
  List<WebShortcut> _webShortcuts = [];
  bool _webKeepData = false;

  // Cached SharedPreferences instance to avoid repeated disk I/O
  SharedPreferences? _prefs;
  Future<SharedPreferences> get _prefsAsync async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  bool get initialized => _initialized;

  /// Set when loading the apps keeps failing at start; loading is still retried.
  Object? get initError => _initError;
  int get layoutVersion => _layoutVersion;

  @override
  void notifyListeners() {
    _layoutVersion++;
    super.notifyListeners();
  }

  String? _pendingReorderFocusPackage;
  int? _pendingReorderFocusCategoryId;
  String? get pendingReorderFocusPackage => _pendingReorderFocusPackage;
  int? get pendingReorderFocusCategoryId => _pendingReorderFocusCategoryId;
  void clearPendingReorderFocusPackage() {
    _pendingReorderFocusPackage = null;
    _pendingReorderFocusCategoryId = null;
  }
  void setPendingReorderFocus(String packageName, int categoryId) {
    _pendingReorderFocusPackage = packageName;
    _pendingReorderFocusCategoryId = categoryId;
  }

  final Set<String> _dirtyImagePackages = {};
  bool consumeDirtyImage(String packageName) => _dirtyImagePackages.remove(packageName);

  List<App> get applications => UnmodifiableListView(_applications.values.sortedBy((application) => application.name));

  App? getApplication(String? packageName) => packageName != null ? _applications[packageName] : null;

  List<LauncherSection> get launcherSections => List.unmodifiable(_launcherSections);
  List<Category> get categories => _categoriesById.values
      .map((category) => category.unmodifiable())
      .toList(growable: false);
  List<Category> get categoriesWithApps => categories;

  AppsService(this._fLauncherChannel, this._database) {
    _init();
  }

  Future<void> _init() async {
    for (int attempt = 1; ; attempt++) {
      try {
        await _refreshState(shouldNotifyListeners: false);
        break;
      } catch (e, stack) {
        debugPrint('AppsService: loading apps failed (attempt $attempt): $e\n$stack');
        if (attempt >= 3 && _initError == null) {
          _initError = e;
          notifyListeners();
        }
        await Future.delayed(Duration(seconds: attempt < 15 ? attempt * 2 : 30));
      }
    }
    _initError = null;

    if (_database.wasCreated) {
      try {
        await _initDefaultCategories();
      } catch (e, stack) {
        debugPrint('AppsService: creating default categories failed: $e\n$stack');
      }
    }

    _fLauncherChannel.addAppsChangedListener(
        (event) => _serialized(() => _onAppsChanged(event)));

    _initialized = true;
    notifyListeners();

    // Pre-cache icons for visible apps
    _preCacheIcons();
  }

  /// Runs [task] after every earlier queued task, so package events and
  /// [_refreshState] never interleave at an await.
  Future<T> _serialized<T>(Future<T> Function() task) {
    final result = _taskQueue.then((_) => task());
    _taskQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _onAppsChanged(Map<dynamic, dynamic> event) async {
    try {
      await _handleAppsChanged(event);
    } catch (e, stack) {
      debugPrint('AppsService: handling ${event["action"]} failed: $e\n$stack');
    } finally {
      notifyListeners();
    }
  }

  Future<void> _handleAppsChanged(Map<dynamic, dynamic> event) async {
    String? changedPackageName;
    if (event.containsKey('packageName')) {
      changedPackageName = event['packageName'];
    } else if (event.containsKey('activityInfo')) {
      changedPackageName = event['activityInfo']['packageName'];
    }

    if (changedPackageName != null) {
      _iconCache.remove(changedPackageName);
      _bannerCache.remove(changedPackageName);
      _dirtyImagePackages.add(changedPackageName);
    }

    switch (event["action"]) {
      case "PACKAGE_ADDED":
      case "PACKAGE_CHANGED":
        Map<dynamic, dynamic> applicationInfo = event['activityInfo'];
        await _database.persistApps([_buildAppCompanion(applicationInfo)]);

        App newApp = App.fromSystem(applicationInfo);
        App? existingApp = _applications[newApp.packageName];

        if (existingApp != null) {
          _replaceApp(existingApp, newApp);
        } else {
          _applications[newApp.packageName] = newApp;
          final targetCategory = _findTargetCategoryForNewApp();
          if (targetCategory != null) {
            await addToCategory(newApp, targetCategory, shouldNotifyListeners: false);
            sortCategory(targetCategory);
          }
        }
        break;
      case "PACKAGES_AVAILABLE":
        List<dynamic> applicationsInfo = event["activitiesInfo"];
        await _database.persistApps((applicationsInfo).map(_buildAppCompanion));

        for (Map<dynamic, dynamic> applicationInfo in applicationsInfo) {
          App newApp = App.fromSystem(applicationInfo);
          App? existingApp = _applications[newApp.packageName];

          if (existingApp != null) {
            _replaceApp(existingApp, newApp);
          } else {
            _applications[newApp.packageName] = newApp;
          }
          _iconCache.remove(newApp.packageName);
          _bannerCache.remove(newApp.packageName);
        }
        break;
      case "PACKAGE_REMOVED":
        String packageName = event['packageName'];
        await _database.deleteApps([packageName]);

        // Clear icon cache for removed app
        _iconCache.remove(packageName);
        _bannerCache.remove(packageName);

        App? application = _applications.remove(packageName);

        if (application != null) {
          for (int categoryId in application.categoryOrders.keys) {
            if (_categoriesById.containsKey(categoryId)) {
              Category category = _categoriesById[categoryId]!;
              category.applications.remove(application);
            }
          }
        }
        await _deleteCustomAppBanner(packageName);
        break;
    }
  }

  /// Swaps [existing] for [fresh] (same package, new system info) and keeps
  /// the launcher-side state: hidden flag, categories and last launch.
  void _replaceApp(App existing, App fresh) {
    fresh.hidden = existing.hidden;
    fresh.categoryOrders = Map.from(existing.categoryOrders);
    fresh.lastLaunchedAt = existing.lastLaunchedAt;
    _applications[fresh.packageName] = fresh;

    for (int categoryId in fresh.categoryOrders.keys) {
      final category = _categoriesById[categoryId];
      if (category == null) continue;
      final apps = category.applications;
      final index = apps.indexWhere((app) => app.packageName == fresh.packageName);
      apps.removeWhere((app) => app.packageName == fresh.packageName);
      if (!fresh.hidden) {
        apps.insert(index == -1 ? apps.length : index.clamp(0, apps.length), fresh);
        sortCategory(category);
      }
    }
  }

  Future<void> _preCacheIcons() async {
    // Only cache apps that are not hidden
    final visibleApps = _applications.values.where((app) => !app.hidden).toList();
    for (var app in visibleApps) {
      // Don't await, let it run in background
      getAppIcon(app.packageName);
      // Also cache banner if it's likely to be needed soon
      getAppBanner(app.packageName);
    }
  }

  AppsCompanion _buildAppCompanion(dynamic data) {
    String? version = data["version"];
    if (version == null) {
      version = "";
    }

    return AppsCompanion(
        packageName: Value(data["packageName"]),
        name: Value(data["name"]),
        version: Value(version),
        hidden: const Value.absent()
      );
  }

  Future<void> _initDefaultCategories() {
    final allApps = _applications.values.where((application) => !application.hidden);
    final defaultFavoriteLauncherPackageNames = [
      'com.jryolsn.tazama',
    ];

    return _database.transaction(() async {
      if (allApps.isNotEmpty) {
        int categoryId = await addCategory("All Apps",
            type: CategoryType.grid, shouldNotifyListeners: false
        );

        Category allAppsCategory = _categoriesById[categoryId]!;
        for (final app in allApps) {
          await addToCategory(app, allAppsCategory, shouldNotifyListeners: false);
        }
      }

      final int favoritesId = await addCategory("Favorites", shouldNotifyListeners: false);
      final Category favoritesCategory = _categoriesById[favoritesId]!;
      final Category? allAppsCategory = _getAppsCategory();
      for (final packageName in defaultFavoriteLauncherPackageNames) {
        final app = _applications[packageName];
        if (app != null && !app.hidden) {
          await addToCategory(app, favoritesCategory, shouldNotifyListeners: false);
          if (allAppsCategory != null) {
            await removeFromCategory(app, allAppsCategory);
          }
        }
      }
    });
  }

  Future<void> _refreshState({bool shouldNotifyListeners = true}) =>
      _serialized(() => _refreshStateNow(shouldNotifyListeners: shouldNotifyListeners));

  Future<void> _refreshStateNow({required bool shouldNotifyListeners}) async {
    Future<List<App>> appsFromDatabaseFuture = _database.getApplications();
    Future<List<AppCategory>> appsCategoriesFuture = _database.getAppsCategories();
    Future<List<Category>> categoriesFuture = _database.getCategories();
    Future<List<LauncherSpacer>> spacersFuture = _database.getLauncherSpacers();
    await _loadWebShortcuts();
    List<Map<dynamic, dynamic>> appsFromSystem = [
      ...await _fLauncherChannel.getApplications(),
      ..._webShortcuts.map((shortcut) => shortcut.toSystemMap()),
    ];
    Iterable<MapEntry<String, (Map, AppsCompanion)>> appEntries = appsFromSystem.map(
            (appFromSystem) => new MapEntry(appFromSystem['packageName'], (appFromSystem, _buildAppCompanion(appFromSystem))));
    Map<String, (Map, AppsCompanion)> appsFromSystemByPackageName = Map.fromEntries(appEntries);

    List<App> appsFromDatabase = await appsFromDatabaseFuture;
    final Iterable<App> appsRemovedFromSystem = appsFromDatabase
        .where((app) => !appsFromSystemByPackageName.containsKey(app.packageName));

    final List<String> uninstalledApplications = [];
    for (App app in appsRemovedFromSystem) {
      String packageName = app.packageName;
      if (WebShortcut.isWebPackage(packageName)) {
        uninstalledApplications.add(packageName);
        continue;
      }

      // TODO: Is this really necessary? Can't we get this information from the getApplications method?
      bool appExists = await _fLauncherChannel.applicationExists(packageName);
      if (!appExists) {
        uninstalledApplications.add(packageName);
      }
    }

    await _database.transaction(() async {
      await _database.persistApps(appsFromSystemByPackageName.values.map((record) => record.$2));
      await _database.deleteApps(uninstalledApplications);
    });

    appsFromDatabaseFuture = _database.getApplications();

    await Future.wait([appsFromDatabaseFuture, appsCategoriesFuture, categoriesFuture, spacersFuture]);

    appsFromDatabase = await appsFromDatabaseFuture;
    List<AppCategory> appsCategories = await appsCategoriesFuture;
    List<Category> categories = await categoriesFuture;
    List<LauncherSpacer> spacers = await spacersFuture;

    _categoriesById = Map.fromEntries(categories.map((category) => MapEntry(category.id, category)));
    _applications = Map.fromEntries(appsFromDatabase.map((application) => MapEntry(application.packageName, application)));

    _launcherSections.clear();
    _launcherSections.addAll(categories);
    _launcherSections.addAll(spacers);
    _launcherSections.sort((ls0, ls1) => ls0.order.compareTo(ls1.order));

    final appsCategoriesByPackage = appsCategories.groupListsBy((appCategory) => appCategory.appPackageName);
    for (App application in _applications.values) {
      Map? applicationFromSystem = appsFromSystemByPackageName[application.packageName]?.$1;

      if (applicationFromSystem != null) {
        if (applicationFromSystem.containsKey('action')) {
          application.action = applicationFromSystem['action'];
        }
        if (applicationFromSystem.containsKey('sideloaded')) {
          application.sideloaded = applicationFromSystem['sideloaded'];
        }
      }

      // Hidden apps keep their categoryOrders so showApplication knows where they go back.
      for (AppCategory appCategory in appsCategoriesByPackage[application.packageName] ?? const []) {
        final category = _categoriesById[appCategory.categoryId];
        if (category != null) {
          application.categoryOrders[category.id] = appCategory.order;
          if (!application.hidden) {
            category.applications.add(application);
          }
        }
      }
    }

    for (Category category in _categoriesById.values) {
      sortCategory(category);
    }

    if (shouldNotifyListeners) {
      notifyListeners();
    }
  }

  void sortCategory(Category category) {
    if (category.sort == CategorySort.alphabetical) {
      category.applications.sortBy(
              (application) => application.name);
    }
    else if (category.sort == CategorySort.lastUsed) {
      category.applications.sort((a, b) {
        final aTime = a.lastLaunchedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.lastLaunchedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime); // Descending (newest first)
      });
    }
    else {
      category.applications.sortBy<num>(
              (application) => application.categoryOrders[category.id] ?? 0);
    }
  }

  /// Finds the appropriate category for a newly installed app.
  /// Returns "All Apps" category, or falls back to first non-Favorites category.
  Category? _findTargetCategoryForNewApp() {
    final categories = _categoriesById.values;
    return categories.firstWhereOrNull((c) => c.name.toLowerCase() == 'all apps') ??
        categories.firstWhereOrNull((c) => c.name.toLowerCase() != 'favorites') ??
        categories.firstOrNull;
  }

  Future<Uint8List> getAppBanner(String packageName) async {
    if (_bannerCache.containsKey(packageName)) {
      return _bannerCache[packageName]!;
    }

    try {
      final prefs = await _prefsAsync;
      final customBannerPath = prefs.getString('custom_banner_$packageName');
      if (customBannerPath != null) {
        final file = File(customBannerPath);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          _bannerCache[packageName] = bytes;
          return bytes;
        }
      }
    } on FileSystemException {
      // File was deleted between check and read - clear stale reference
      final prefs = await _prefsAsync;
      await prefs.remove('custom_banner_$packageName');
    } catch (_) {
      // Ignore other errors reading custom banner
    }

    if (WebShortcut.isWebPackage(packageName)) return Uint8List(0);

    final bytes = await _fLauncherChannel.getApplicationBanner(packageName);
    if (bytes.isNotEmpty) {
      _bannerCache[packageName] = bytes;
    }
    return bytes;
  }

  Future<void> setCustomAppBanner(String packageName, String imagePath) async {
    final prefs = await _prefsAsync;
    await prefs.setString('custom_banner_$packageName', imagePath);
    _bannerCache.remove(packageName);
    _dirtyImagePackages.add(packageName);
    notifyListeners();
  }

  Future<void> removeCustomAppBanner(String packageName) async {
    await _deleteCustomAppBanner(packageName);
    notifyListeners();
  }

  Future<void> _deleteCustomAppBanner(String packageName) async {
    final prefs = await _prefsAsync;
    final customBannerPath = prefs.getString('custom_banner_$packageName');
    if (customBannerPath != null) {
      try {
        await File(customBannerPath).delete();
      } catch (_) {
        // Ignore file deletion errors
      }
    }
    await prefs.remove('custom_banner_$packageName');
    _bannerCache.remove(packageName);
    _dirtyImagePackages.add(packageName);
  }

  Future<bool> hasCustomBanner(String packageName) async {
    final prefs = await _prefsAsync;
    return prefs.containsKey('custom_banner_$packageName');
  }

  Future<Uint8List> getAppIcon(String packageName) async {
    if (_iconCache.containsKey(packageName)) {
      return _iconCache[packageName]!;
    }
    final bytes = WebShortcut.isWebPackage(packageName)
        ? await _readWebIcon(WebShortcut.idOf(packageName)!)
        : await _fLauncherChannel.getApplicationIcon(packageName);
    if (bytes.isNotEmpty) {
      _iconCache[packageName] = bytes;
    }
    return bytes;
  }

  Future<void> launchApp(App app) async {
    app.lastLaunchedAt = DateTime.now();
    await _database.updateApp(app.packageName, AppsCompanion(lastLaunchedAt: Value(app.lastLaunchedAt)));
    notifyListeners();

    final web = webShortcutOf(app);
    if (web != null) {
      await _fLauncherChannel.openWebShortcut(web.packageName, web.url, web.name, keepData: _webKeepData, desktop: web.desktop);
      return;
    }

    Future<void> future;
    if (app.action == null) {
      future = _fLauncherChannel.launchApp(app.packageName);
    }
    else {
      future = _fLauncherChannel.launchActivityFromAction(app.action!);
    }

    return future;
  }

  Future<void> openAppInfo(App app) async {
    if (!WebShortcut.isWebPackage(app.packageName)) await _fLauncherChannel.openAppInfo(app.packageName);
  }

  Future<void> uninstallApp(App app) async {
    if (WebShortcut.isWebPackage(app.packageName)) {
      await removeWebShortcut(WebShortcut.idOf(app.packageName)!);
    } else {
      await _fLauncherChannel.uninstallApp(app.packageName);
    }
  }

  // Web shortcuts: websites shown as apps, opened in Tazama's own WebView.

  List<WebShortcut> get webShortcuts => List.unmodifiable(_webShortcuts);

  /// Keep cookies and site storage between visits (stay signed in). Off = nothing survives closing.
  bool get webKeepData => _webKeepData;

  WebShortcut? webShortcutOf(App app) {
    final id = WebShortcut.idOf(app.packageName);
    return id == null ? null : _webShortcuts.firstWhereOrNull((s) => s.id == id);
  }

  Future<void> _loadWebShortcuts() async {
    final SharedPreferences prefs;
    try {
      prefs = await _prefsAsync;
    } catch (_) {
      return;
    }
    _webKeepData = prefs.getBool(_webKeepDataKey) ?? false;
    final raw = prefs.getString(_webShortcutsKey);
    if (raw == null) {
      _webShortcuts = [];
      return;
    }
    try {
      _webShortcuts = (jsonDecode(raw) as List)
          .map((e) => WebShortcut.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      _webShortcuts = [];
    }
  }

  Future<void> _saveWebShortcuts() async {
    final prefs = await _prefsAsync;
    await prefs.setString(_webShortcutsKey, jsonEncode(_webShortcuts.map((s) => s.toJson()).toList()));
  }

  Future<void> setWebKeepData(bool value) async {
    _webKeepData = value;
    final prefs = await _prefsAsync;
    await prefs.setBool(_webKeepDataKey, value);
    notifyListeners();
  }

  /// Adds a shortcut and puts it in the same category new apps go to. [url] must already be normalized.
  Future<WebShortcut> addWebShortcut(String name, String url) async {
    final shortcut = WebShortcut(id: DateTime.now().microsecondsSinceEpoch.toRadixString(36), name: name, url: url);
    _webShortcuts.add(shortcut);
    await _saveWebShortcuts();
    await _refreshState(shouldNotifyListeners: false);
    final app = _applications[shortcut.packageName];
    final target = _findTargetCategoryForNewApp();
    if (app != null && target != null) {
      await addToCategory(app, target, shouldNotifyListeners: false);
    }
    notifyListeners();
    unawaited(_fetchWebIcon(shortcut));
    return shortcut;
  }

  Future<void> updateWebShortcut(String id, {String? name, String? url, bool? desktop}) async {
    final shortcut = _webShortcuts.firstWhereOrNull((s) => s.id == id);
    if (shortcut == null) return;
    final urlChanged = url != null && url != shortcut.url;
    if (name != null) shortcut.name = name;
    if (url != null) shortcut.url = url;
    if (desktop != null) shortcut.desktop = desktop;
    await _saveWebShortcuts();
    await _refreshState();
    if (urlChanged) unawaited(_fetchWebIcon(shortcut));
  }

  Future<void> removeWebShortcut(String id) async {
    final shortcut = _webShortcuts.firstWhereOrNull((s) => s.id == id);
    if (shortcut == null) return;
    _webShortcuts.remove(shortcut);
    await _saveWebShortcuts();
    try {
      await (await _webIconFile(id)).delete();
    } catch (_) {}
    _iconCache.remove(shortcut.packageName);
    await removeCustomAppBanner(shortcut.packageName);
    await _database.deleteApps([shortcut.packageName]);
    await _refreshState();
  }

  /// Re-reads the site icon, e.g. after it failed while offline.
  Future<bool> refreshWebIcon(String id) async {
    final shortcut = _webShortcuts.firstWhereOrNull((s) => s.id == id);
    return shortcut != null && await _fetchWebIcon(shortcut);
  }

  Future<File> _webIconFile(String id) async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/web_icons/$id');
  }

  Future<Uint8List> _readWebIcon(String id) async {
    try {
      final file = await _webIconFile(id);
      if (await file.exists()) return await file.readAsBytes();
    } catch (_) {}
    return Uint8List(0);
  }

  /// Looks for the site's best icon (apple-touch-icon, declared icons, then /favicon.ico) and saves it.
  /// Only the page itself and the icon are fetched, without cookies.
  Future<bool> _fetchWebIcon(WebShortcut shortcut) async {
    final page = Uri.parse(shortcut.url);
    final candidates = <Uri>[];
    try {
      final response = await http.get(page).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        candidates.addAll(webIconCandidates(response.body, response.request?.url ?? page));
      }
    } catch (_) {}
    candidates.add(page.resolve('/apple-touch-icon.png'));
    candidates.add(page.resolve('/favicon.ico'));

    for (final uri in candidates.toSet()) {
      try {
        final response = await http.get(uri).timeout(const Duration(seconds: 8));
        if (response.statusCode != 200 || response.bodyBytes.length < 64) continue;
        final codec = await ui.instantiateImageCodec(response.bodyBytes);
        codec.dispose();
        final file = await _webIconFile(shortcut.id);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(response.bodyBytes, flush: true);
        _iconCache.remove(shortcut.packageName);
        _dirtyImagePackages.add(shortcut.packageName);
        notifyListeners();
        return true;
      } catch (_) {
        // not an image we can show, try the next one
      }
    }
    return false;
  }

  Future<void> openSettings() => _fLauncherChannel.openSettings();

  Future<bool> isDefaultLauncher() => _fLauncherChannel.isDefaultLauncher();

  Future<void> startAmbientMode() => _fLauncherChannel.startAmbientMode();

  Future<void> addToCategory(App app, Category category, {bool shouldNotifyListeners = true}) async {
    int index = await _database.nextAppCategoryOrder(category.id) ?? 0;
    await _database.insertAppsCategories([
      AppsCategoriesCompanion.insert(
        categoryId: category.id,
        appPackageName: app.packageName,
        order: index,
      )
    ]);

    if (_categoriesById.containsKey(category.id)) {
      Category categoryFound = _categoriesById[category.id]!;
      app.categoryOrders[categoryFound.id] = index;
      categoryFound.applications.add(app);

      if (shouldNotifyListeners) {
        sortCategory(categoryFound);
        notifyListeners();
      }
    }
  }

  Future<void> removeFromCategory(App application, Category category) async {
    await _database.deleteAppCategory(category.id, application.packageName);
    if (_categoriesById.containsKey(category.id)) {
      Category categoryFound = _categoriesById[category.id]!;
      application.categoryOrders.remove(categoryFound.id);
      categoryFound.applications.remove(application);

      notifyListeners();
    }
  }

  /// Auto-populates a category based on its special name.
  /// For "All Apps": adds all non-hidden apps regardless of sideloaded status.
  Future<void> autoPopulateCategory(Category category) async {
    if (!_categoriesById.containsKey(category.id)) {
      return;
    }
    Category actualCategory = _categoriesById[category.id]!;
    
    Iterable<App> appsToAdd;
    
    switch (actualCategory.name) {
      case 'All Apps':
        appsToAdd = _applications.values.where((app) => !app.hidden);
        break;
      default:
        return;
    }
    
    for (final app in appsToAdd) {
      await addToCategory(app, actualCategory, shouldNotifyListeners: false);
    }
    
    notifyListeners();
  }

  Category? _getAppsCategory() {
    return _categoriesById.values.firstWhereOrNull(
          (category) => category.name == 'All Apps',
    );
  }

  /// Gets the Favorites category, creating it if it doesn't exist
  Future<Category> getOrCreateFavoritesCategory() async {
    Category? favorites = _categoriesById.values.firstWhereOrNull(
      (category) => category.name == 'Favorites'
    );
    
    if (favorites != null) {
      return favorites;
    }
    
    int categoryId = await addCategory('Favorites', shouldNotifyListeners: false);
    return _categoriesById[categoryId]!;
  }
  
  /// Checks if an app is in the Favorites category
  bool isAppInFavorites(App app) {
    Category? favorites = _categoriesById.values.firstWhereOrNull(
      (category) => category.name == 'Favorites'
    );
    
    if (favorites == null) {
      return false;
    }
    
    return favorites.applications.any((a) => a.packageName == app.packageName);
  }
  
  /// Adds an app to Favorites and removes it from the Apps category
  Future<void> addToFavorites(App app) async {
    Category favorites = await getOrCreateFavoritesCategory();
    
    if (!favorites.applications.any((a) => a.packageName == app.packageName)) {
      await addToCategory(app, favorites, shouldNotifyListeners: false);
    }

    final appsCategory = _getAppsCategory();
    if (appsCategory != null &&
        appsCategory.applications.any((a) => a.packageName == app.packageName)) {
      await removeFromCategory(app, appsCategory);
    } else {
      notifyListeners();
    }
  }
  
  /// Removes an app from Favorites and puts it back in the Apps category
  Future<void> removeFromFavorites(App app) async {
    Category? favorites = _categoriesById.values.firstWhereOrNull(
      (category) => category.name == 'Favorites'
    );
    
    if (favorites != null) {
      await removeFromCategory(app, favorites);
    }

    final appsCategory = _getAppsCategory();
    if (appsCategory != null &&
        !appsCategory.applications.any((a) => a.packageName == app.packageName)) {
      await addToCategory(app, appsCategory);
    }
  }
  
  /// Toggles an app in/out of Favorites
  Future<void> toggleFavorite(App app) async {
    if (isAppInFavorites(app)) {
      await removeFromFavorites(app);
    } else {
      await addToFavorites(app);
    }
  }

  Future<void> saveApplicationOrderInCategory(Category category) async {
    if (!_categoriesById.containsKey(category.id)) {
      return;
    }
    
    Category categoryFound = _categoriesById[category.id]!;
    List<App> applications = categoryFound.applications;
    List<AppsCategoriesCompanion> orderedAppCategories = [];

    for (int i = 0; i < applications.length; ++i) {
      orderedAppCategories.add(AppsCategoriesCompanion(
        categoryId: Value(categoryFound.id),
        appPackageName: Value(applications[i].packageName),
        order: Value(i),
      ));
    }
    await _database.replaceAppsCategories(orderedAppCategories);
    notifyListeners();
  }

  Future<void> moveAppToAdjacentCategory(App app, Category currentCategory, AxisDirection direction) async {
    int currentSectionIndex = _launcherSections.indexOf(currentCategory);
    if (currentSectionIndex == -1) {
       return;
    }

    int targetSectionIndex = -1;
    Category? targetCategory;

    // Find next valid category (skip spacers)
    if (direction == AxisDirection.down) {
      for (int i = currentSectionIndex + 1; i < _launcherSections.length; i++) {
        if (_launcherSections[i] is Category) {
          targetSectionIndex = i;
          targetCategory = _launcherSections[i] as Category;
          break;
        }
      }
    } else if (direction == AxisDirection.up) {
      for (int i = currentSectionIndex - 1; i >= 0; i--) {
        if (_launcherSections[i] is Category) {
          targetSectionIndex = i;
          targetCategory = _launcherSections[i] as Category;
          break;
        }
      }
    }

    if (targetCategory == null) {
      return;
    }

    // Remove from current
    await removeFromCategory(app, currentCategory);
    
    // Set pending focus package so AppCard can reclaim focus and reorder mode
    _pendingReorderFocusPackage = app.packageName;
    
    // Add to target
    int newIndex = 0;
    if (direction == AxisDirection.up) {
      // If moving UP (to previous section), append to BOTTOM
       newIndex = await _database.nextAppCategoryOrder(targetCategory.id) ?? 0;
    } else {
      // If moving DOWN (to next section), insert at TOP (index 0)
      newIndex = 0;
    }

    // DB Insert Logic
    // 1. Get current items in target
    List<App> targetApps = targetCategory.applications;
    
    // 2. Adjust local list
    if (direction == AxisDirection.down) {
       targetApps.insert(0, app); // Insert at top
    } else {
       targetApps.add(app); // Insert at bottom
    }
    
    // 3. Update orders for all items in target category
    List<AppsCategoriesCompanion> orderedAppCategories = [];
    for (int i = 0; i < targetApps.length; ++i) {
       App a = targetApps[i];
       a.categoryOrders[targetCategory.id] = i; // Update local map
       orderedAppCategories.add(AppsCategoriesCompanion(
        categoryId: Value(targetCategory.id),
        appPackageName: Value(a.packageName),
        order: Value(i),
      ));
    }
    
    // 4. Batch DB update
    await _database.replaceAppsCategories(orderedAppCategories);
    
    notifyListeners();
  }

  void reorderApplication(Category category, int oldIndex, int newIndex) {
    if (!_categoriesById.containsKey(category.id)) {
      return;
    }
    Category categoryFound = _categoriesById[category.id]!;
    List<App> applications = categoryFound.applications;
    App application = applications.removeAt(oldIndex);
    applications.insert(newIndex, application);

    notifyListeners();
  }

  Future<int> addCategory(String categoryName, {
    CategorySort sort = Category.Sort,
    CategoryType type = Category.Type,
    int columnsCount = Category.ColumnsCount,
    int rowHeight = Category.RowHeight,
    bool shouldNotifyListeners = true
  }) async {
    // The new category goes first; every other section (categories and spacers) moves down one.
    final int newCategoryId = await _database.transaction(() async {
      final id = await _database.insertCategory(CategoriesCompanion.insert(name: categoryName, order: 0));
      final orderedCategories = <CategoriesCompanion>[];
      final orderedSpacers = <LauncherSpacersCompanion>[];
      for (int i = 0; i < _launcherSections.length; i++) {
        final section = _launcherSections[i];
        if (section is Category) {
          orderedCategories.add(CategoriesCompanion(id: Value(section.id), order: Value(i + 1)));
        } else {
          orderedSpacers.add(LauncherSpacersCompanion(id: Value(section.id), order: Value(i + 1)));
        }
      }
      await _database.updateCategories(orderedCategories);
      if (orderedSpacers.isNotEmpty) {
        await _database.updateSpacers(orderedSpacers);
      }
      return id;
    });

    final newCategory = Category(
        id: newCategoryId,
        name: categoryName,
        sort: sort,
        type: type,
        columnsCount: columnsCount,
        rowHeight: rowHeight,
        order: 0
    );
    _categoriesById = {newCategoryId: newCategory, ..._categoriesById};
    _launcherSections.insert(0, newCategory);
    for (int i = 0; i < _launcherSections.length; i++) {
      final section = _launcherSections[i];
      if (section is Category) section.order = i;
      else if (section is LauncherSpacer) section.order = i;
    }

    if (shouldNotifyListeners) {
      notifyListeners();
    }
    return newCategoryId;
  }

  Future<void> updateCategory(
    int categoryId,
    String name,
    CategorySort sort,
    CategoryType type,
    int columnsCount,
    int rowHeight, {
    bool shouldNotifyListeners = true
    }) async
  {
    Category? category = _categoriesById[categoryId];
    assert(category != null);

    await _database.updateCategory(categoryId, CategoriesCompanion(
      name: Value(name),
      sort: Value(sort),
      type: Value(type),
      columnsCount: Value(columnsCount),
      rowHeight: Value(rowHeight)
    ));

    CategorySort oldSort = category!.sort;

    category.name = name;
    category.sort = sort;
    category.type = type;
    category.columnsCount = columnsCount;
    category.rowHeight = rowHeight;

    if (oldSort != sort) {
      sortCategory(category);
    }

    if (shouldNotifyListeners) {
      notifyListeners();
    }
  }

  Future<void> addSpacer(int height) async
  {
    int order = launcherSections.length;
    int spacerId = await _database.insertSpacer(
        LauncherSpacersCompanion.insert(height: height, order: order)
    );

    _launcherSections.add(LauncherSpacer(
      id: spacerId,
      height: height,
      order: order
    ));

    notifyListeners();
  }

  Future<void> updateSpacerHeight(LauncherSpacer spacer, int height) async
  {
    await _database.updateSpacer(spacer.id, LauncherSpacersCompanion(
      height: Value(height)
    ));

    spacer.height = height;
    notifyListeners();
  }

  Future<void> renameCategory(Category category, String categoryName) async {
    await _database.updateCategory(category.id, CategoriesCompanion(name: Value(categoryName)));

    if (_categoriesById.containsKey(category.id)) {
      Category categoryFound = _categoriesById[category.id]!;
      categoryFound.name = categoryName;
      notifyListeners();
    }
  }

  Future<void> deleteSection(int index) async
  {
    assert(index < _launcherSections.length);

    LauncherSection section = _launcherSections[index];
    if (section is Category) {
      await _database.deleteCategory(section.id);
      _categoriesById.remove(section.id);
    }
    else {
      await _database.deleteSpacer(section.id);
    }
    
    _launcherSections.removeAt(index);

    notifyListeners();
  }

  Future<void> deleteCategory(Category category) async {
    int index = _launcherSections.indexWhere((s) => s is Category && s.id == category.id);
    if (index != -1) {
      await deleteSection(index);
    }
  }

  void moveSectionInMemory(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _launcherSections.length ||
        newIndex < 0 || newIndex >= _launcherSections.length) return;
        
    final section = _launcherSections.removeAt(oldIndex);
    _launcherSections.insert(newIndex, section);
    notifyListeners();
  }

  Future<void> persistSectionsOrder() async {
    List<CategoriesCompanion> orderedCategories = [];
    List<LauncherSpacersCompanion> orderedSpacers = [];
    
    for (int i = 0; i < _launcherSections.length; ++i) {
      LauncherSection section = _launcherSections[i];
      // Update the order property on the object itself
      if (section is Category) section.order = i;
      else if (section is LauncherSpacer) section.order = i;

      if (section is Category) {
        orderedCategories.add(CategoriesCompanion(id: Value(section.id), order: Value(i)));
      }
      else {
        orderedSpacers.add(LauncherSpacersCompanion(id: Value(section.id), order: Value(i)));
      }
    }

    await Future.wait([
      _database.updateCategories(orderedCategories),
      _database.updateSpacers(orderedSpacers)
    ]);
  }

  Future<void> moveSection(int oldIndex, int newIndex) async {
    moveSectionInMemory(oldIndex, newIndex);
    await persistSectionsOrder();
  }

  Future<void> moveCategory(int oldIndex, int newIndex) => moveSection(oldIndex, newIndex);

  Future<void> hideApplication(App application) async {
    await _database.updateApp(application.packageName, const AppsCompanion(hidden: Value(true)));

    if (_applications.containsKey(application.packageName)) {
      App applicationFound = _applications[application.packageName]!;
      applicationFound.hidden = true;

      for (int categoryId in applicationFound.categoryOrders.keys) {
        if (_categoriesById.containsKey(categoryId)) {
          Category category = _categoriesById[categoryId]!;
          category.applications.removeWhere((application0) => application0.packageName == application.packageName);
        }
      }

      notifyListeners();
    }
  }

  Future<void> showApplication(App application) async {
    await _database.updateApp(application.packageName, const AppsCompanion(hidden: Value(false)));

    final App? applicationFound = _applications[application.packageName];
    if (applicationFound == null) return;
    applicationFound.hidden = false;

    if (applicationFound.categoryOrders.isEmpty) {
      // Older state may lack the orders in memory; the rows are still in the database.
      for (final appCategory in await _database.getAppsCategories()) {
        if (appCategory.appPackageName == applicationFound.packageName &&
            _categoriesById.containsKey(appCategory.categoryId)) {
          applicationFound.categoryOrders[appCategory.categoryId] = appCategory.order;
        }
      }
    }

    if (applicationFound.categoryOrders.isEmpty) {
      final target = _findTargetCategoryForNewApp();
      if (target != null) {
        await addToCategory(applicationFound, target, shouldNotifyListeners: false);
        sortCategory(target);
      }
    } else {
      for (int categoryId in applicationFound.categoryOrders.keys) {
        final category = _categoriesById[categoryId];
        if (category == null ||
            category.applications.any((app) => app.packageName == applicationFound.packageName)) {
          continue;
        }
        category.applications.add(applicationFound);
        sortCategory(category);
      }
    }

    notifyListeners();
  }

  Future<void> unHideApplication(App application) => showApplication(application);

  Future<void> setCategoryType(Category category, CategoryType type, {bool shouldNotifyListeners = true}) async {
    await _database.updateCategory(category.id, CategoriesCompanion(type: Value(type)));

    if (_categoriesById.containsKey(category.id)) {
      Category categoryFound = _categoriesById[category.id]!;
      categoryFound.type = type;

      if (shouldNotifyListeners) {
        notifyListeners();
      }
    }
  }

  Future<void> setCategorySort(Category category, CategorySort sort) async {
    await _database.updateCategory(category.id, CategoriesCompanion(sort: Value(sort)));
    if (_categoriesById.containsKey(category.id)) {
      Category categoryFound = _categoriesById[category.id]!;
      categoryFound.sort = sort;
      sortCategory(categoryFound);

      notifyListeners();
    }

  }

  Future<void> setCategoryColumnsCount(Category category, int columnsCount) async {
    await _database.updateCategory(category.id, CategoriesCompanion(columnsCount: Value(columnsCount)));

    if (_categoriesById.containsKey(category.id)) {
      Category categoryFound = _categoriesById[category.id]!;
      categoryFound.columnsCount = columnsCount;

      notifyListeners();
    }
  }

  Future<void> setCategoryRowHeight(Category category, int rowHeight) async {
    await _database.updateCategory(category.id, CategoriesCompanion(rowHeight: Value(rowHeight)));

    if (_categoriesById.containsKey(category.id)) {
      Category categoryFound = _categoriesById[category.id]!;
      categoryFound.rowHeight = rowHeight;
      notifyListeners();
    }
  }
}
