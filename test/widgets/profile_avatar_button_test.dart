import 'package:fitnep/view/account/widgets/profile_avatar_button.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      'opens Profile on the first tap in ${theme.brightness.name} mode',
      (tester) async {
        var opened = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  ProfileAvatarButton(name: 'Test', onPressed: () => opened++),
                ],
              ),
            ),
          ),
        );

        expect(find.text('T'), findsOneWidget);
        await tester.tap(find.byTooltip('Profile'));
        expect(opened, 1);
      },
    );
  }

  testWidgets('keeps a Profile button while the name is loading', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [ProfileAvatarButton(name: null, onPressed: () {})],
          ),
        ),
      ),
    );

    expect(find.text('?'), findsOneWidget);
    expect(find.byTooltip('Profile'), findsOneWidget);
  });
}
