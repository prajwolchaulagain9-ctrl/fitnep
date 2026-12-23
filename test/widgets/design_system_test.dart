import 'dart:io';

import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keeps every screen on the one design system described in
/// `docs/DESIGN_SYSTEM.md`.
///
/// When a check fails, use the shared component it names instead of adding
/// the file to the exceptions. An exception needs a reason that no shared
/// component can meet.
void main() {
  final sources = [
    for (final root in ['lib/view', 'lib/widgets'])
      for (final file in Directory(root).listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart')) _Source(file),
  ];

  test("Given the design system check, when source files are searched, then the source files are found", () {
    expect(sources.length, greaterThan(100));
  });

  for (final rule in _rules) {
    test(
      'Given the rule named ${rule.name}, when the sources are checked, then the rule has no violation',
      () {
      final found = [
        for (final source in sources)
          if (!rule.allowed.any(source.path.endsWith))
            for (final match in rule.pattern.allMatches(source.code))
              if (rule.breaks(match))
                '${source.path}:${source.lineOf(match.start)}  '
                    '${match.group(0)!.replaceAll(RegExp(r'\s+'), ' ')}',
      ];
      expect(found, isEmpty, reason: '${rule.use}\n${found.join('\n')}');
    });

    test("Given the ${rule.name} rule, when its exception is checked, then no exception is out of date", () {
      for (final allowed in rule.allowed) {
        final source = sources
            .where((source) => source.path.endsWith(allowed))
            .firstOrNull;
        expect(source, isNotNull, reason: '$allowed no longer exists.');
        expect(
          rule.pattern.allMatches(source!.code).any(rule.breaks),
          isTrue,
          reason: '$allowed no longer needs this exception. Remove it.',
        );
      }
    });
  }
}

/// Drawn artwork with its own colours: the brand wordmark and the pictures
/// on the welcome and Home pages.
const _artwork = [
  'widgets/fitnep_wordmark.dart',
  'widgets/wellness_illustration.dart',
];

final _rules = [
  _Rule(
    'colours come from the theme',
    RegExp(r'\bColor\(0x|\bColor\.from|\bColors\.(?!transparent\b)\w+'),
    use: 'Use Theme.of(context).colorScheme or fitToneColors.',
    allowed: [
      'theme/app_theme.dart',
      ..._artwork,
      // Shifts a status colour towards white or black until it is readable.
      'ui/fit_tone.dart',
      // A QR code needs a white background to scan, also in dark mode.
      'packages/widgets/payment_widgets.dart',
    ],
  ),
  _Rule(
    'screens do not use the palette directly',
    RegExp(r'\bAppColors\b'),
    use: 'Use Theme.of(context).colorScheme or a FitTone.',
    allowed: [
      'theme/app_theme.dart',
      'ui/fit_tone.dart',
      'widgets/fitnep_wordmark.dart',
    ],
  ),
  _Rule(
    'text sizes come from the theme',
    RegExp(r'\bfontSize:|\bfontFamily:'),
    use: 'Use Theme.of(context).textTheme.',
    allowed: ['theme/app_theme.dart', 'widgets/fitnep_wordmark.dart'],
  ),
  _Rule(
    'corners use the shared radii',
    RegExp(r'\b(?:Border)?Radius\.circular\('),
    use: 'Use AppRadius.',
    allowed: ['theme/app_tokens.dart', ..._artwork],
  ),
  _Rule(
    'gaps and padding are on the spacing scale',
    RegExp(
      r'\bSizedBox\((?:height|width): (?<gap>[\d.]+)\)'
      r'|\bEdgeInsets\.\w+\((?<inset>[^()]*)\)'
      r'|\b(?:spacing|runSpacing|indent|endIndent): (?<space>[\d.]+)',
    ),
    use: 'Use the AppSpacing steps: ${AppSpacing.scale.join(', ')}.',
    breaks: (match) {
      final values =
          match.namedGroup('gap') ??
          match.namedGroup('inset') ??
          match.namedGroup('space')!;
      return RegExp(r'(?<![\w.])\d+(?:\.\d+)?')
          .allMatches(values)
          .map((number) => double.parse(number.group(0)!))
          .any((value) => value != 0 && !AppSpacing.scale.contains(value));
    },
    allowed: const [],
  ),
  _Rule(
    'pages use FitAppBar',
    RegExp(r'\b(?:Sliver)?AppBar\('),
    use: 'Use FitAppBar, or RoleDashboardAppBar on a role Home.',
    allowed: [
      'ui/fit_app_bar.dart',
      'shared/role_dashboard_app_bar.dart',
      // A floating bar with search, filters and a menu over a long list.
      'admin/pages/client_list_page.dart',
    ],
  ),
  _Rule(
    'primary buttons are FilledButtons',
    RegExp(r'\bElevatedButton\b'),
    use: 'Use FilledButton (destructiveButtonStyle for a removal).',
    allowed: const [],
  ),
  _Rule(
    'form fields keep the shared border',
    RegExp(r'\b(?:Outline|Underline)InputBorder\(|\bInputBorder\.none\b'),
    use: 'Leave the border to the input theme.',
    allowed: ['theme/app_theme.dart'],
  ),
  _Rule(
    'cards are FitCards',
    RegExp(r'\bCard\('),
    use: 'Use FitCard.',
    allowed: ['ui/fit_card.dart'],
  ),
  _Rule(
    'loading uses the shared indicators',
    RegExp(r'\bCircularProgressIndicator\('),
    use: 'Use FitLoadingState, or FitSpinner in a button or row.',
    allowed: ['ui/fit_states.dart', 'ui/fit_spinner.dart'],
  ),
  _Rule(
    'messages use showMessage',
    RegExp(r'\bSnackBar\('),
    use: 'Use ScaffoldMessenger.of(context).showMessage.',
    allowed: ['ui/fit_dialogs.dart'],
  ),
  _Rule(
    'bottom sheets use showFitSheet',
    RegExp(r'\bshowModalBottomSheet\b'),
    use: 'Use showFitSheet with FitSheetBody.',
    allowed: ['ui/fit_dialogs.dart'],
  ),
  _Rule(
    'errors are shown in plain words',
    RegExp(r'\b(?:error|failure|exception|e)\.toString\(\)'),
    use: 'Use friendlyErrorMessage.',
    allowed: const [],
  ),
];

class _Rule {
  const _Rule(
    this.name,
    this.pattern, {
    required this.use,
    required this.allowed,
    this.breaks = _always,
  });

  final String name;
  final RegExp pattern;

  /// What to use instead, shown when the check fails.
  final String use;

  /// The files that may break the rule, by the end of their path.
  final List<String> allowed;
  final bool Function(RegExpMatch match) breaks;

  static bool _always(RegExpMatch match) => true;
}

class _Source {
  _Source(File file)
    : path = file.path.replaceAll(r'\', '/'),
      // Comments are blanked so that they can name what they replace.
      code = file.readAsStringSync().replaceAllMapped(
        RegExp(r'^\s*//.*$', multiLine: true),
        (match) => ' ' * match.group(0)!.length,
      );

  final String path;
  final String code;

  int lineOf(int offset) =>
      '\n'.allMatches(code.substring(0, offset)).length + 1;
}
