import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/nutrition/library_meal.dart';
import '../../repo/nutrition/meal_library_repository.dart';

/// Which part of the library is shown: active or archived meals, optionally
/// of one meal type.
typedef MealLibraryFilter = ({LibraryMealStatus status, LibraryMealType? type});

/// The dietitian's own saved meals for one filter. Released when the library
/// screen closes; screens invalidate it after every change.
final mealLibraryProvider = FutureProvider.autoDispose
    .family<LibraryMealList, MealLibraryFilter>(
      (ref, filter) => ref
          .watch(mealLibraryRepositoryProvider)
          .list(status: filter.status, mealType: filter.type),
    );
