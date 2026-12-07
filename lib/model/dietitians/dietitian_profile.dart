/// A FitNEP dietitian shown on the public "Our dietitians" page.
///
/// Only names are confirmed. Qualifications, biographies, experience and
/// photographs are intentionally absent until the owner supplies approved
/// profile content.
class DietitianProfile {
  const DietitianProfile({required this.name});

  /// Display name including the "Dt." title.
  final String name;

  /// Up to two initials from the name, ignoring the "Dt." title.
  String get initials {
    final words = name
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty && word.toLowerCase() != 'dt.')
        .toList();
    return words.take(2).map((word) => word[0].toUpperCase()).join();
  }
}

const fitnepDietitians = [
  DietitianProfile(name: 'Dt. Pratik Ojha'),
  DietitianProfile(name: 'Dt. Anjana Gautam'),
  DietitianProfile(name: 'Dt. Karuna Baruwal'),
];
