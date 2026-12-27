import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/pages/client_support_chat_page.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/client_home_app.dart';

void main() {
  testWidgets(
    'Given Home, when the whole page shows, then it ends with Our dietitians and the chat stays in the bottom bar',
    (tester) async {
      await openClientHome(tester, HomeSources(), size: const Size(390, 3000));
      for (final kept in [
        'Health overview',
        'Quick access',
        'Our dietitians',
      ]) {
        expect(find.text(kept), findsOneWidget, reason: kept);
      }
      for (final gone in [
        'Staff Support',
        'Your FitNep updates',
        'Diet plans',
        'Intake requests',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }

      await tester.tap(find.byKey(const Key('client_home_dietitians_link')));
      await tester.pumpAndSettle();
      expect(find.byType(DietitiansPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('client_tab_supportChat')));
      await tester.pumpAndSettle();
      expect(find.byType(ClientSupportChatPage), findsOneWidget);
    },
  );
}
