import 'package:integration_test/integration_test.dart';

import '../test/features/staff/client_flags_flow_test.dart' as flow;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  flow.main();
}
