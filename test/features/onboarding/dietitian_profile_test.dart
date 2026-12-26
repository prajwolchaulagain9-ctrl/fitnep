import 'package:fitnep/model/dietitians/dietitian_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DietitianProfile named(String name) => DietitianProfile(
    id: 'test',
    name: name,
    designation: '',
    photo: fitnepDietitians.first.photo,
    introduction: '',
    biography: '',
    expertise: const [],
    qualifications: const [],
    experience: const [],
  );

  test('Given a dietitian name with the Dt. title, when initials are made, then the title is ignored', () {
    expect(fitnepDietitians.map((d) => d.initials), ['PO', 'AG', 'KB']);
    expect(named('Dt.  Single').initials, 'S');
  });

  test('Given the team, when the profiles are read, then each name has its own photo and qualification in the agreed order', () {
    expect(
      [
        for (final d in fitnepDietitians)
          (d.id, d.name, d.photo.asset, d.highestQualification),
      ],
      [
        (
          'pratik-ojha',
          'Dt. Pratik Ojha',
          'assets/images/dietitians/pratik_ojha.jpg',
          'Bachelor of Nutrition and Dietetics',
        ),
        (
          'anjana-gautam',
          'Dt. Anjana Gautam',
          'assets/images/dietitians/anjana_gautam.jpg',
          "Master's in Food and Nutrition",
        ),
        (
          'karuna-baruwal',
          'Dt. Karuna Baruwal',
          'assets/images/dietitians/karuna_baruwal.jpg',
          'Bachelor in Nutrition and Dietetics',
        ),
      ],
    );
  });

  test('Given a profile address, when it is looked up, then only a known one gives a dietitian', () {
    for (final dietitian in fitnepDietitians) {
      expect(dietitianProfileById(dietitian.id), same(dietitian));
    }
    expect(dietitianProfileById('someone-else'), isNull);
    expect(dietitianProfileById(null), isNull);
  });

  test('Given the public profiles, when all their text is read, then it has no phone number or e-mail address', () {
    for (final d in fitnepDietitians) {
      final text = [
        d.name,
        d.designation,
        d.currentRole,
        d.introduction,
        d.biography,
        ...d.expertise,
        for (final e in [
          ...d.qualifications,
          ...d.experience,
          ...d.training,
        ]) ...[e.title, e.organisation, e.period, e.detail],
      ].nonNulls.join('\n');
      expect(text, isNot(contains('@')));
      expect(text, isNot(matches(RegExp(r'\d[\d -]{6,}\d'))));
    }
  });
}
