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

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift_dev/api/migrations.dart';
import 'package:flauncher/database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated_migrations/schema.dart';
import 'generated_migrations/schema_v1.dart' as v1;
import 'generated_migrations/schema_v5.dart' as v5;
import 'generated_migrations/schema_v8.dart' as v8;
import 'generated_migrations/schema_v10.dart' as v10;

const _latest = 10;

/// Databases created before v10 keep `categories.type DEFAULT 0` (row): SQLite cannot change a
/// column default without rebuilding the table. AppsService always writes the type explicitly, so
/// this one difference is accepted; anything else fails the test.
Future<void> _migrateAndValidate(SchemaVerifier verifier, FLauncherDatabase db) async {
  try {
    await verifier.migrateAndValidate(db, _latest);
  } on SchemaMismatch catch (e) {
    final lines = e.explanation.split("\n").map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    expect(lines, ["categories:", "columns:", "type:", "Not equal: `NOT NULL DEFAULT 1` (expected) and `NOT NULL DEFAULT 0` (actual)"],
        reason: e.toString());
  }
}

void main() {
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  test("schemaVersion matches the newest dumped schema", () {
    final db = FLauncherDatabase.inMemory();
    expect(db.schemaVersion, _latest, reason: "Dump the new schema into drift_schemas/ (see docs/database.md)");
    db.close();
  });

  for (final from in const [1, 2, 3, 4, 5, 6, 7, 8, 9].where((v) => v < _latest)) {
    test("empty database upgrades from v$from to v$_latest", () async {
      final schema = await verifier.schemaAt(from);
      final db = FLauncherDatabase(schema.newConnection());
      await _migrateAndValidate(verifier, db);
      await db.close();
    });
  }

  test("upgrade from v1 keeps apps and categories", () async {
    final schema = await verifier.schemaAt(1);

    final oldDb = v1.DatabaseAtV1(schema.newConnection().executor);
    await oldDb.into(oldDb.apps).insert(
          v1.AppsCompanion.insert(
            packageName: "me.efesser.flauncher",
            name: "FLauncher",
            className: ".MainActivity",
            version: "0.0.1",
          ),
        );
    final categoryId = await oldDb.into(oldDb.categories).insert(
          v1.CategoriesCompanion.insert(name: "Applications", order: 0),
        );
    await oldDb.into(oldDb.appsCategories).insert(
          v1.AppsCategoriesCompanion.insert(categoryId: categoryId, appPackageName: "me.efesser.flauncher", order: 0),
        );
    await oldDb.close();

    final db = FLauncherDatabase(schema.newConnection());
    await _migrateAndValidate(verifier, db);
    await db.close();

    final migratedDb = v10.DatabaseAtV10(schema.newConnection().executor);
    final app = await migratedDb.select(migratedDb.apps).getSingle();
    final category = await migratedDb.select(migratedDb.categories).getSingle();
    final appsCategory = await migratedDb.select(migratedDb.appsCategories).getSingle();
    expect(app.packageName, "me.efesser.flauncher");
    expect(app.hidden, false);
    expect(app.lastLaunchedAt, isNull);
    expect(category.name, "Applications");
    expect(category.type, 1);
    expect(appsCategory.categoryId, category.id);
    await migratedDb.close();
  });

  test("upgrade from v5 keeps hidden apps, category settings and order", () async {
    final schema = await verifier.schemaAt(5);

    final oldDb = v5.DatabaseAtV5(schema.newConnection().executor);
    await oldDb.into(oldDb.apps).insert(v5.AppsCompanion.insert(
        packageName: "a.visible", name: "Visible", version: "1", hidden: const Value(false), sideloaded: const Value(true)));
    await oldDb.into(oldDb.apps).insert(v5.AppsCompanion.insert(
        packageName: "b.hidden", name: "Hidden", version: "1", hidden: const Value(true)));
    final rowId = await oldDb.into(oldDb.categories).insert(v5.CategoriesCompanion.insert(
        name: "Streaming", order: 0, sort: const Value(1), type: const Value(0), rowHeight: const Value(150)));
    final gridId = await oldDb.into(oldDb.categories).insert(v5.CategoriesCompanion.insert(
        name: "Applications", order: 1, type: const Value(1), columnsCount: const Value(8)));
    await oldDb.into(oldDb.appsCategories).insert(
        v5.AppsCategoriesCompanion.insert(categoryId: rowId, appPackageName: "a.visible", order: 3));
    await oldDb.into(oldDb.appsCategories).insert(
        v5.AppsCategoriesCompanion.insert(categoryId: gridId, appPackageName: "b.hidden", order: 0));
    await oldDb.close();

    final db = FLauncherDatabase(schema.newConnection());
    await _migrateAndValidate(verifier, db);
    await db.close();

    final migratedDb = v10.DatabaseAtV10(schema.newConnection().executor);
    final apps = await (migratedDb.select(migratedDb.apps)..orderBy([(t) => OrderingTerm.asc(t.packageName)])).get();
    expect(apps.map((a) => (a.packageName, a.hidden)), [("a.visible", false), ("b.hidden", true)]);
    final categories =
        await (migratedDb.select(migratedDb.categories)..orderBy([(t) => OrderingTerm.asc(t.order)])).get();
    expect(categories.map((c) => (c.name, c.sort, c.type, c.rowHeight, c.columnsCount)), [
      ("Streaming", 1, 0, 150, 6),
      ("Applications", 0, 1, 110, 8),
    ]);
    final links = await migratedDb.select(migratedDb.appsCategories).get();
    expect(links.map((l) => (l.categoryId, l.appPackageName, l.order)),
        unorderedEquals([(rowId, "a.visible", 3), (gridId, "b.hidden", 0)]));
    await migratedDb.close();
  });

  test("upgrade from v8 merges TV and non-TV apps and strips favorites from All Apps", () async {
    final schema = await verifier.schemaAt(8);

    final oldDb = v8.DatabaseAtV8(schema.newConnection().executor);
    for (final p in ["tv.one", "tv.two", "phone.one"]) {
      await oldDb.into(oldDb.apps).insert(v8.AppsCompanion.insert(packageName: p, name: p, version: "1"));
    }
    final favId = await oldDb.into(oldDb.categories).insert(v8.CategoriesCompanion.insert(name: "Favorites", order: 0));
    final tvId = await oldDb.into(oldDb.categories).insert(v8.CategoriesCompanion.insert(name: "TV Apps", order: 1));
    final nonTvId =
        await oldDb.into(oldDb.categories).insert(v8.CategoriesCompanion.insert(name: "Non-TV Apps", order: 2));
    await oldDb.into(oldDb.launcherSpacers).insert(v8.LauncherSpacersCompanion.insert(height: 40, order: 3));
    Future<void> link(int c, String p, int o) => oldDb
        .into(oldDb.appsCategories)
        .insert(v8.AppsCategoriesCompanion.insert(categoryId: c, appPackageName: p, order: o));
    await link(favId, "tv.two", 0);
    await link(tvId, "tv.one", 0);
    await link(tvId, "tv.two", 1);
    await link(nonTvId, "phone.one", 0);
    await oldDb.close();

    final db = FLauncherDatabase(schema.newConnection());
    await _migrateAndValidate(verifier, db);
    await db.close();

    final migratedDb = v10.DatabaseAtV10(schema.newConnection().executor);
    final categories =
        await (migratedDb.select(migratedDb.categories)..orderBy([(t) => OrderingTerm.asc(t.order)])).get();
    expect(categories.map((c) => (c.id, c.name)), [(favId, "Favorites"), (tvId, "All Apps")]);
    final links = await (migratedDb.select(migratedDb.appsCategories)
          ..orderBy([(t) => OrderingTerm.asc(t.categoryId), (t) => OrderingTerm.asc(t.order)]))
        .get();
    expect(links.map((l) => (l.categoryId, l.appPackageName)), [
      (favId, "tv.two"),
      (tvId, "tv.one"),
      (tvId, "phone.one"),
    ]);
    expect(await migratedDb.select(migratedDb.launcherSpacers).get(), hasLength(1));
    await migratedDb.close();
  });
}
