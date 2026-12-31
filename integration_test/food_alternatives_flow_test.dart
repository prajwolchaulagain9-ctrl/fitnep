import 'package:integration_test/integration_test.dart';

import '../test/features/nutrition/view/food_alternatives_management_test.dart'
    as approval_flow;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  approval_flow.registerApprovalCatalogueFlow();
}
