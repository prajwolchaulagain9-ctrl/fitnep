class AppConstants {
  AppConstants._();

  static const appName = 'FitNep';

  static const notificationsEndpoint = 'notifications';
  static const notificationsReadAllEndpoint = '$notificationsEndpoint/read-all';

  /// Customer-facing packages endpoint (active packages only).
  static const packagesEndpoint = 'packages';

  /// Admin packages endpoint (all packages including inactive).
  static const adminPackagesEndpoint = 'admin/packages';

  /// Admin-only durable package change history.
  static const adminPackageHistoryEndpoint = 'admin/package-history';

  static const purchasesEndpoint = 'purchases';
  static const currentPurchaseEndpoint = '$purchasesEndpoint/current';
  static const foodCatalogueEndpoint = 'food-catalogue';
  static const customFoodEndpoint = '$foodCatalogueEndpoint/custom';

  /// A dietitian's own reusable meals (US21).
  static const mealLibraryEndpoint = 'meal-library';

  static String mealLibraryMealEndpoint(String mealId) =>
      '$mealLibraryEndpoint/${Uri.encodeComponent(mealId)}';

  /// A dietitian's own exchange lists (US21).
  static const exchangeListsEndpoint = 'exchange-lists';
  static const foodAlternativeApprovalsEndpoint = 'food-alternative-approvals';

  static String exchangeListEndpoint(String listId) =>
      '$exchangeListsEndpoint/${Uri.encodeComponent(listId)}';

  /// Diet plan templates shared by all dietitians.
  static const planTemplatesEndpoint = 'plan-templates';

  static String planTemplateEndpoint(String templateId) =>
      '$planTemplatesEndpoint/${Uri.encodeComponent(templateId)}';

  static String notificationReadEndpoint(String notificationId) =>
      '$notificationsEndpoint/${Uri.encodeComponent(notificationId)}/read';

  static String dietPlanEndpoint(String planId) =>
      'diet-plans/${Uri.encodeComponent(planId)}';

  static String conversationEndpoint(String conversationId) =>
      'conversations/${Uri.encodeComponent(conversationId)}';

  static String taskEndpoint(String taskId) =>
      'tasks/${Uri.encodeComponent(taskId)}';

  static String paymentEndpoint(String paymentId) =>
      'payments/${Uri.encodeComponent(paymentId)}';

  /// Admin endpoint to edit a specific package.
  static String packageEndpoint(String packageId) =>
      '$packagesEndpoint/${Uri.encodeComponent(packageId)}';

  /// Admin endpoint to activate/deactivate a specific package.
  static String packageActiveEndpoint(String packageId) =>
      '${packageEndpoint(packageId)}/active';

  /// Dietitian endpoint to view an assigned client's profile.
  static String dietitianAssignedClientEndpoint(String clientId) =>
      'dietitian/assigned-clients/${Uri.encodeComponent(clientId)}';

  static String dietitianClientIntakeEndpoint(String clientId) =>
      '${dietitianAssignedClientEndpoint(clientId)}/intake';

  static String dietitianClientIntakeReviewEndpoint(String clientId) =>
      '${dietitianClientIntakeEndpoint(clientId)}/review';

  /// Dietitian endpoint for a client's daily meal adherence and history.
  static String dietitianClientMealAdherenceEndpoint(String clientId) =>
      '${dietitianAssignedClientEndpoint(clientId)}/meal-adherence';
}
