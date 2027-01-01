abstract final class AppRoutes {
  static const welcome = 'welcome';
  static const about = 'about';
  static const login = 'login';
  static const signup = 'signup';
  static const changeStaffPassword = 'change-staff-password';
  static const changeStaffPasswordPath = '/change-staff-password';
  static const verifyEmail = 'verifyEmail';
  static const forgotPassword = 'forgotPassword';
  static const resetPassword = 'resetPassword';
  static const privacyPolicy = 'privacyPolicy';

  static const welcomePath = '/';
  static const aboutPath = '/about';
  static const loginPath = '/login';
  static const signupPath = '/signup';
  static const verifyEmailPath = '/verify-email';
  static const forgotPasswordPath = '/forgot-password';
  static const resetPasswordPath = '/reset-password';
  static const privacyPolicyPath = '/privacy-policy';
  static const termsPath = '/terms-and-conditions';
  static const dashboard = '/dashboard';
  static const staffHome = '/staff/home';
  static const staffPlans = '/staff/plans';
  static String staffClientPlans(String clientId) =>
      '$staffPlans/${Uri.encodeComponent(clientId)}';
  static const staffChat = '/staff/chat';
  static String staffClientChat(String clientId) =>
      '$staffChat/${Uri.encodeComponent(clientId)}';
  static const staffShifts = '/staff/shifts';
  static const staffAttendance = '/staff/attendance';
  static const staffClientFlags = '/staff/client-flags';
  static const staffMealPhotos = '/staff/meal-photos';
  static String staffClientMealPhotos(String clientId) =>
      '$staffMealPhotos/${Uri.encodeComponent(clientId)}';
  static const dietitianHome = '/dietitian/home';
  static const adminHome = '/admin/home';
  static const ownProfile = '/account/profile';
  static const adminUsers = '/admin/users';
  static const adminStaffAccounts = '/admin/staff-accounts';
  static const adminStaffHistory = '/admin/staff-accounts/history';
  static const adminStaffShifts = '/admin/staff-shifts';
  static const adminStaffAttendance = '/admin/staff-attendance';
  static const assignedClients = '/care/clients';
  static const clientRecords = '/client/records';
  static const assignedClientRecords = '/care/clients/:id/records';
  static const assignedClientRecordsName = 'assigned-client-records';
  static const assignedClientMealPhotoPreviewName =
      'assigned-client-meal-photo-preview';
  static const staffClientWeightRequest = '/care/clients/:id/weight-request';
  static const staffClientWeightRequestName = 'staff-client-weight-request';
  static const staffClientWeightEntry = '/care/clients/:id/weight-entry';
  static const staffClientWeightEntryName = 'staff-client-weight-entry';
  static const planReviews = '/care/plan-reviews';
  static const planReviewsName = 'plan-reviews';
  static const planReviewDetail = '/care/plan-reviews/:id';
  static const planReviewDetailName = 'plan-review-detail';

  /// Opens [assignedClientRecords] on one plan that staff were asked to review.
  static const reviewPlanQuery = 'review_plan';
  static const accessDenied = '/access-denied';

  // Shared
  static const notifications = '/notifications';
  static const consultationDetails = '/consultations/:id';
  static const consultationDetailsName = 'consultation-details';
  static const dietPlanDetails = '/diet-plans/:id';
  static const planComments = '/diet-plans/:id/comments';
  static const planCommentsName = 'plan-comments';
  static const messageThread = '/messages/:id';
  static const taskDetails = '/tasks/:id';
  static const paymentDetails = '/payments/:id';
  static const dietitianAssignedClient = '/dietitian/assigned-clients/:id';
  static const dietitianClientIntake = '/dietitian/assigned-clients/:id/intake';
  static const dietitianConsultations = '/dietitian/consultations';
  static const dietitianConsultationsName = 'dietitian-consultations';
  static const dietitianMealLibrary = '/dietitian/meal-library';
  static const dietitianMealLibraryName = 'dietitian-meal-library';
  static const dietitianExchangeLists = '/dietitian/exchange-lists';
  static const dietitianExchangeListsName = 'dietitian-exchange-lists';
  static const dietitianPlanTemplates = '/dietitian/plan-templates';
  static const dietitianPlanTemplatesName = 'dietitian-plan-templates';
  static const dietitianIntakeReviews = '/dietitian/intake-reviews';
  static const dietitianIntakeReviewsName = 'dietitian-intake-reviews';
  static const dietitianEscalatedRequests = '/dietitian/escalated-requests';
  static const dietitianEscalatedRequestsName = 'dietitian-escalated-requests';
  static const dietitianEscalationAudit = '/dietitian/escalation-audit';
  static const dietitianEscalationAuditName = 'dietitian-escalation-audit';
  static String dietitianEscalationAuditPath(String conversationId) =>
      '$dietitianEscalationAudit/${Uri.encodeComponent(conversationId)}';
  static const dietitianChat = '/dietitian/chat';
  static String dietitianClientChat(String clientId) =>
      '$dietitianChat/${Uri.encodeComponent(clientId)}';
  static const dietitianClientChatName = 'dietitian-client-chat';

  /// The dietitian's Staff Support conversation history list.
  static const dietitianStaffSupport = '/dietitian/staff-support';
  static const dietitianStaffSupportName = 'dietitian-staff-support';

  /// A dietitian client's read-only Staff Support conversation history.
  static const dietitianClientSupport = '/dietitian/client-support';
  static String dietitianClientSupportPath(String clientId) =>
      '$dietitianClientSupport/${Uri.encodeComponent(clientId)}';
  static const dietitianClientSupportName = 'dietitian-client-support';

  // Client
  static const clientHome = '/client/home';
  static const clientMeals = '/client/meals';
  static const clientMealPhotos = '$clientMeals/photos';
  static const fromSupportChatQuery = 'fromChat';
  static String clientMealPhotoPreview(String photoId) =>
      '$clientMealPhotos/${Uri.encodeComponent(photoId)}';
  static const clientNotifications = '/client/notifications';
  static const clientExplore = '/client/explore';
  static const clientWellnessEssentials = '$clientExplore/wellness-essentials';
  static const clientWorkoutRoutine = '$clientExplore/workout-routine';
  static const clientConsultations = '/client/consultations';
  static const clientWaterIntake = '/client/water-intake';
  static const clientWaterIntakeName = 'client-water-intake';

  static const clientHealthData = '/client/health-data';
  static const clientHealthDataName = 'client-health-data';
  static const clientActivity = '/client/activity';
  static const clientActivityName = 'client-activity';
  static const clientStepHistory = '/client/health-data/step-history';
  static const clientStepHistoryName = 'client-step-history';
  static const clientHealthPermissionExplanation =
      '/client/health-data/permission-explanation';
  static const clientHealthPermissionExplanationName =
      'client-health-permission-explanation';
  static const clientHealthPermissionRequest =
      '/client/health-data/permission-request';
  static const clientHealthPermissionRequestName =
      'client-health-permission-request';

  static const clientRecordWeight = '/client/record-weight';
  static const clientRecordWeightName = 'client-record-weight';

  /// The client's Support Chat tab.
  static const clientSupportChat = '/client/support-chat';

  /// Staff Support: the client's one-to-one conversation with FitNep support
  /// staff, reachable from the client dashboard.
  static const clientStaffSupport = '/client/staff-support';
  static const clientStaffSupportName = 'client-staff-support';
  static const clientConsultationsName = 'client-consultations';
  static const clientWellness = '/client/wellness';
  static const clientWellnessName = 'client-wellness';
  static const dietitiansPath = '/dietitians';
  static const dietitians = 'dietitians';

  /// One dietitian's public profile, with the path parameter `id`.
  static const dietitianProfile = 'dietitian-profile';
  static const clientPrivacyPreferences = '/client/privacy-preferences';
  static const clientOnboarding = '/client/onboarding';
  static const clientOnboardingName = 'client-onboarding';
  static const clientPackages = '/client/packages';
  static const packagesFromInitialOnboarding =
      'packages-from-initial-onboarding';
  static const clientCheckout = '/client/checkout/:membershipId';
  static const clientCheckoutName = 'client-checkout';
  static const clientMembership = '/client/membership';
  static const clientIntake = '/client/intake';
  static const clientIntakeName = 'client-intake';
  static const intakeEditor = '/client/intake/edit';
  static const intakeEditorName = 'intake-editor';
  static const returnToProgressQuery = 'returnToProgress';
  static const ownIntakeHistory = '/client/intake/history';
  static const ownIntakeHistoryName = 'own-intake-history';
  static const ownIntakeVersionName = 'own-intake-version';
  static const dietitianIntakeHistory =
      '/dietitian/assigned-clients/:id/intake/history';
  static const dietitianIntakeHistoryName = 'dietitian-intake-history';
  static const dietitianIntakeVersionName = 'dietitian-intake-version';

  static const dietPlanDetailsName = 'diet-plan-details';
  static const messageThreadName = 'message-thread';
  static const taskDetailsName = 'task-details';
  static const paymentDetailsName = 'payment-details';
  static const dietitianAssignedClientName = 'dietitian-assigned-client';
  static const dietitianClientIntakeName = 'dietitian-client-intake';
  static const clientHomeName = 'client-home';
  static const clientNotificationsName = 'client-notifications';
  static const clientPackagesName = 'client-packages';
  static const clientMembershipName = 'client-membership';

  // Admin
  static const adminClients = '/admin/clients';
  static const clientProfile = '/admin/clients/:id';
  static const adminClientPlansName = 'admin-client-plans';
  static const auditLog = '/admin/audit-log';
  static const legacyAuditLog = '/admin/audit-log/legacy';
  static const adminPackageApprovals = '/admin/package-approvals';
  static const adminPackages = '/admin/packages';
  static const adminCreatePackage = '/admin/packages/create';
  static const adminPackageHistory = '/admin/packages/history';

  /// Returns the path for editing a specific package.
  static String adminEditPackage(String packageId) =>
      '/admin/packages/$packageId/edit';
}
