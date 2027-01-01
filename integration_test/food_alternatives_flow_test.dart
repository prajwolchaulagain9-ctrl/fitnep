import 'package:integration_test/integration_test.dart';

import '../test/features/client/view/food_swap_test.dart' as swap_flow;
import '../test/features/nutrition/view/food_alternatives_management_test.dart'
    as approval_flow;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  approval_flow.registerApprovalCatalogueFlow();
  swap_flow.registerSwapRestrictionFlow(resizeView: false);
}
