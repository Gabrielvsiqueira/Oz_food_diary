import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../models/enums/activity_level.dart';
import '../models/enums/food_source.dart';
import '../models/enums/gender.dart';
import '../models/enums/goal_type.dart';
import '../models/enums/meal_type.dart';
import '../models/enums/portion_unit.dart';
import '../models/food.dart';
import '../services/text_utils.dart';
import 'date_only_converter.dart';
import 'tables.dart';

part 'app_database.g.dart';

/// Texto usado na busca: o nome e as palavras-chave, normalizados.
String searchNameOf(Food food) =>
    normalizeForSearch([food.name, ...food.keywords].join(' '));

@DriftDatabase(
  tables: [
    Profiles,
    NutritionGoals,
    WeightEntries,
    Meals,
    MealItems,
    Foods,
    FoodPortions,
    SyncState,
    MealPhotos,
    ReminderSettings,
    PrivacyConsents,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor, {this.foodSeed, this.clearUserFiles});

  AppDatabase.open({
    Future<List<Food>> Function()? foodSeed,
    Future<void> Function()? clearUserFiles,
  }) : this(
         driftDatabase(name: 'oz'),
         foodSeed: foodSeed,
         clearUserFiles: clearUserFiles,
       );

  /// Catálogo inicial, inserido só quando o banco é criado.
  final Future<List<Food>> Function()? foodSeed;

  /// Apaga os arquivos do usuário (fotos das refeições) junto com os dados.
  final Future<void> Function()? clearUserFiles;

  @override
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.createTable(syncState);
      if (from < 3) await m.createTable(mealPhotos);
      if (from < 4) await m.createTable(reminderSettings);
      if (from < 5) {
        // Recria as tabelas sem a coluna `emoji` dos alimentos.
        await m.alterTable(TableMigration(foods));
        await _replaceTacoCatalog();
      }
      if (from < 6) await m.createTable(privacyConsents);
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      if (details.wasCreated && foodSeed != null) {
        await insertFoods(await foodSeed!());
      }
    },
  );

  /// Troca o catálogo da TACO pelo do IBGE. As refeições guardam uma cópia
  /// de cada alimento, então o histórico não muda. SQL puro porque a origem
  /// 'taco' não existe mais no enum.
  Future<void> _replaceTacoCatalog() async {
    await customStatement(
      "DELETE FROM food_portions WHERE food_id IN "
      "(SELECT id FROM foods WHERE source = 'taco')",
    );
    await customStatement("DELETE FROM foods WHERE source = 'taco'");
    if (foodSeed != null) await insertFoods(await foodSeed!());
  }

  Future<void> insertFoods(
    List<Food> catalog, {
    FoodSource source = FoodSource.ibge,
  }) => batch((batch) {
    batch.insertAllOnConflictUpdate(foods, [
      for (final food in catalog)
        FoodsCompanion.insert(
          id: food.id,
          source: source,
          name: food.name,
          searchName: searchNameOf(food),
          kcal100g: food.kcalPer100g,
          carbs100g: food.carbsPer100g,
          protein100g: food.proteinPer100g,
          fat100g: food.fatPer100g,
        ),
    ]);
    batch.insertAllOnConflictUpdate(foodPortions, [
      for (final food in catalog)
        for (final (index, portion) in food.householdPortions.indexed)
          FoodPortionsCompanion.insert(
            foodId: food.id,
            unit: portion.unit,
            grams: portion.grams,
            position: index,
          ),
    ]);
  });

  /// Tabelas com dados do usuário, na ordem em que são sincronizadas
  /// (a refeição antes dos itens).
  List<TableInfo<Table, Object?>> get userTables => [
    profiles,
    nutritionGoals,
    weightEntries,
    meals,
    mealItems,
    privacyConsents,
  ];

  /// Quantos registros ainda não foram enviados ao servidor.
  Stream<int> watchPendingCount() => _pendingCount().watchSingle();

  Future<int> pendingCount() => _pendingCount().getSingle();

  Selectable<int> _pendingCount() {
    final counts = [
      for (final table in userTables)
        '(SELECT count(*) FROM ${table.actualTableName} WHERE is_dirty = 1)',
    ];
    return customSelect(
      'SELECT ${counts.join(' + ')} AS n',
      readsFrom: userTables.toSet(),
    ).map((row) => row.read<int>('n'));
  }

  /// Apaga os dados do usuário deste aparelho (logout). O catálogo de
  /// alimentos fica, pois é igual para todos.
  Future<void> clearUserData() async {
    await transaction(() async {
      await delete(syncState).go();
      await delete(privacyConsents).go();
      await delete(mealPhotos).go();
      await delete(reminderSettings).go();
      await delete(mealItems).go();
      await delete(meals).go();
      await delete(weightEntries).go();
      await delete(nutritionGoals).go();
      await delete(profiles).go();
    });
    await clearUserFiles?.call();
  }
}
