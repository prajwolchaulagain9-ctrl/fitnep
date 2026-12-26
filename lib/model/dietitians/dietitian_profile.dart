/// A FitNep dietitian shown on the public "Our dietitians" page and on their
/// own profile page.
///
/// The content comes from the supplied CVs, the owner's brief (2026-12-26) and
/// Dt. Pratik Ojha's official hospital profile.
/// Never add contact details, referees, registration numbers or anything
/// those sources do not state.
class DietitianProfile {
  const DietitianProfile({
    required this.id,
    required this.name,
    required this.designation,
    required this.photo,
    required this.introduction,
    required this.biography,
    required this.expertise,
    required this.qualifications,
    required this.experience,
    this.currentRole,
    this.training = const [],
  });

  /// The last part of the profile page's address.
  final String id;

  /// Display name including the "Dt." title.
  final String name;

  final String designation;

  /// A current position outside FitNep.
  final String? currentRole;

  final DietitianPhoto photo;

  /// One or two sentences for the listing.
  final String introduction;
  final String biography;
  final List<String> expertise;

  /// Highest first.
  final List<DietitianProfileEntry> qualifications;

  /// Current positions first, internships last.
  final List<DietitianProfileEntry> experience;

  /// Training and achievements.
  final List<DietitianProfileEntry> training;

  String get highestQualification => qualifications.first.title;

  /// Up to two initials from the name, ignoring the "Dt." title.
  String get initials {
    final words = name
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty && word.toLowerCase() != 'dt.')
        .toList();
    return words.take(2).map((word) => word[0].toUpperCase()).join();
  }
}

/// One qualification, position or course.
class DietitianProfileEntry {
  const DietitianProfileEntry({
    required this.title,
    this.organisation,
    this.period,
    this.detail,
  });

  final String title;
  final String? organisation;
  final String? period;
  final String? detail;
}

/// A bundled photograph and the square part of it to show, so that a wide or
/// distant picture still becomes a head-and-shoulders portrait.
class DietitianPhoto {
  const DietitianPhoto({
    required this.asset,
    required this.zoom,
    required this.focusX,
    required this.focusY,
  });

  final String asset;

  /// 1 shows the largest square that fits in the picture.
  final double zoom;

  /// Where the square lies, from -1 (left, top) to 1 (right, bottom).
  final double focusX;
  final double focusY;
}

/// The profile with this [id], or null when there is none.
DietitianProfile? dietitianProfileById(String? id) =>
    fitnepDietitians.where((dietitian) => dietitian.id == id).firstOrNull;

const fitnepDietitians = [
  DietitianProfile(
    id: 'pratik-ojha',
    name: 'Dt. Pratik Ojha',
    designation: 'Dietitian at FitNep',
    currentRole:
        'Head of Nutrition & Diet Department, '
        'Healthy Choice Aesthetic Hospital',
    photo: DietitianPhoto(
      asset: 'assets/images/dietitians/pratik_ojha.jpg',
      zoom: 1.72,
      focusX: .09,
      focusY: -.2,
    ),
    introduction:
        'Works in clinical nutrition, weight management and sports nutrition.',
    biography:
        'Dt. Pratik Ojha is a dietitian at FitNep and heads the Nutrition & '
        'Diet Department at Healthy Choice Aesthetic Hospital, with expertise '
        'in clinical nutrition, weight management, sports nutrition and '
        'therapeutic diet planning. Earlier work includes sports nutrition '
        'with football clubs, and research on the diet, nutrition knowledge '
        'and body composition of football players in Dharan.',
    expertise: [
      'Clinical nutrition',
      'Weight management',
      'Sports nutrition',
      'Therapeutic diet planning',
    ],
    qualifications: [
      DietitianProfileEntry(
        title: 'Bachelor of Nutrition and Dietetics',
        organisation:
            'Central Campus of Technology, Dharan, Tribhuvan University',
        period: '2018–2023',
      ),
    ],
    experience: [
      DietitianProfileEntry(
        title: 'Head of Nutrition & Diet Department',
        organisation: 'Healthy Choice Aesthetic Hospital',
        period: '2026–present',
      ),
      DietitianProfileEntry(
        title: 'Dietitian',
        organisation: 'FitNep',
        period: '2025–present',
        detail: 'Personalised nutrition counselling and diet plans.',
      ),
      DietitianProfileEntry(
        title: 'Sports nutrition',
        organisation: 'Nutrition Counselling and Research Centre, Dharan',
        period: '2022–2024',
        detail: 'Worked with football clubs.',
      ),
      DietitianProfileEntry(
        title: 'Clinical internship',
        organisation: 'BPKIHS, Dharan',
      ),
      DietitianProfileEntry(
        title: 'Community internship',
        organisation: 'Dharan Sub-Metropolitan City',
      ),
    ],
    training: [
      DietitianProfileEntry(
        title: 'Medical Nutrition Therapy (ICU and critical care)',
      ),
      DietitianProfileEntry(
        title: 'Adolescent Nutrition and Anaemia',
        organisation: 'Nutrition International',
        period: '2020',
      ),
      DietitianProfileEntry(
        title: 'Antimicrobial resistance and infection prevention courses',
        organisation: 'World Health Organization',
        period: '2024',
      ),
    ],
  ),
  DietitianProfile(
    id: 'anjana-gautam',
    name: 'Dt. Anjana Gautam',
    designation: 'Dietitian at FitNep',
    currentRole: 'Clinical Dietitian, HAMS Hospital',
    photo: DietitianPhoto(
      asset: 'assets/images/dietitians/anjana_gautam.jpg',
      zoom: 2.14,
      focusX: -1,
      focusY: -.75,
    ),
    introduction:
        'Experienced in both clinical and community nutrition, with a '
        'background in microbiology.',
    biography:
        'Dt. Anjana Gautam is a nutrition professional with experience in '
        'clinical and community settings. The current role at HAMS Hospital '
        'focuses on disease management through evidence-based nutrition '
        'therapy. Community work includes assessing the nutrition of '
        'schoolchildren and teaching healthy eating habits.',
    expertise: [
      'Therapeutic diet planning',
      'Personalised diet planning',
      'Nutrition therapy for disease management',
      'Nutrition research',
    ],
    qualifications: [
      DietitianProfileEntry(
        title: "Master's in Food and Nutrition",
        organisation: 'Tribhuvan University, Central Department',
        period: '2026',
      ),
      DietitianProfileEntry(
        title: "Bachelor's in Science, Microbiology",
        organisation: 'Padma Kanya Multiple Campus, Tribhuvan University',
        period: '2018',
      ),
    ],
    experience: [
      DietitianProfileEntry(
        title: 'Clinical Dietitian',
        organisation: 'HAMS Hospital',
        period: 'March 2026–present',
        detail: 'Disease management through evidence-based nutrition therapy.',
      ),
      DietitianProfileEntry(
        title: 'Nutrition Consultant',
        organisation: 'JOY Foundation Nepal',
        period: 'September 2026',
        detail: 'Body measurements and nutrition reports for schoolchildren.',
      ),
      DietitianProfileEntry(
        title: 'Nutrition Field Associate',
        organisation: 'JAFS Nepal',
        period: 'April 2023–March 2026',
      ),
      DietitianProfileEntry(
        title: 'Hospital internship',
        organisation: 'Nepal National Hospital',
        period: 'May–June 2025',
        detail:
            'Burn care, diets for chronic disease and supervised patient '
            'counselling.',
      ),
      DietitianProfileEntry(
        title: 'Community nutrition internship',
        organisation: 'Sunsar Maya',
        period: 'May–June 2025',
        detail:
            'Nutrition assessment and education for schoolchildren and their '
            'parents.',
      ),
    ],
    training: [
      DietitianProfileEntry(
        title: 'Padmakanya Padak',
        period: '2018',
        detail: "Awarded for the top position in the Bachelor's degree.",
      ),
    ],
  ),
  DietitianProfile(
    id: 'karuna-baruwal',
    name: 'Dt. Karuna Baruwal',
    designation: 'Dietitian at FitNep',
    photo: DietitianPhoto(
      asset: 'assets/images/dietitians/karuna_baruwal.jpg',
      zoom: 1.24,
      focusX: -.23,
      focusY: -.83,
    ),
    introduction:
        'Combines hospital experience with practical, culturally appropriate '
        'meal plans.',
    biography:
        'Dt. Karuna Baruwal provides individual nutrition counselling and '
        'personalised meal plans at FitNep, using practical and culturally '
        'appropriate foods. Earlier work as a clinical dietitian at a '
        'hospital in Biratnagar included planning diets for outpatients and '
        'inpatients together with doctors and nurses.',
    expertise: [
      'Individual nutrition counselling',
      'Personalised meal planning',
      'Clinical nutrition assessment',
      'Tube feeding support in hospital care',
    ],
    qualifications: [
      DietitianProfileEntry(
        title: 'Bachelor in Nutrition and Dietetics',
        organisation: 'Central Campus of Technology, Dharan',
        period: '2019–2024',
        detail: 'Distinction',
      ),
    ],
    experience: [
      DietitianProfileEntry(
        title: 'Dietitian',
        organisation: 'FitNep',
        period: 'April 2026–present',
        detail: 'Nutrition counselling, meal plans and regular follow-up.',
      ),
      DietitianProfileEntry(
        title: 'Clinical Dietitian',
        organisation: 'Neuro Cardio and Multispecialty Hospital, Biratnagar',
        period: 'April 2025–April 2026',
        detail:
            'Nutrition assessment, diet plans and counselling for patients '
            'and caregivers.',
      ),
      DietitianProfileEntry(
        title: 'Field Researcher, UNICEF-funded nutrition project',
        organisation: 'Mangalayan Foundation',
        period: 'November–December 2024',
      ),
      DietitianProfileEntry(
        title: 'Lower Secondary School Teacher',
        organisation: 'Navodaya Madhyamik Vidya Mandir, Jhapa',
        period: 'December 2023–September 2024',
      ),
      DietitianProfileEntry(
        title: 'Internship',
        organisation: 'Tribhuvan University Teaching Hospital',
        period: 'July–October 2023',
      ),
      DietitianProfileEntry(
        title: 'Internship',
        organisation: 'Nepali Technical Assistance Group',
        period: 'May–July 2023',
      ),
    ],
    training: [
      DietitianProfileEntry(
        title: 'Comprehensive Nutrition Screening Intervention (CNSI)',
      ),
      DietitianProfileEntry(
        title:
            'Master Training of Trainers (MToT) in School Health and Nutrition',
      ),
    ],
  ),
];
