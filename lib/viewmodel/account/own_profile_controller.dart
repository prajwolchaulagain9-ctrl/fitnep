import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/account.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../authorization/account_session.dart';

/// The signed-in person's own profile, as returned by `GET profile/me`
/// (`{account: {...}, onboarding?: {...}}`).
class OwnProfile {
  OwnProfile(this.data)
    : account = FitNepAccount.fromJson(
        Map<String, dynamic>.from(data['account'] as Map),
      );

  final Map<String, dynamic> data;
  final FitNepAccount account;

  Map<String, dynamic> get fields =>
      Map<String, dynamic>.from(data['account'] as Map);
}

/// Shares the latest own profile between the account hub and the Home
/// greetings, so a saved name change shows everywhere at once.
///
/// It is kept alive for the signed-in account and fetched at most once until
/// the hub refreshes or replaces it; Home visits do not repeat the request.
/// It resets when the signed-in account changes or signs out.
class OwnProfileController extends AsyncNotifier<OwnProfile?> {
  String? _uid;

  @override
  Future<OwnProfile?> build() async {
    _uid = ref.watch(accountSessionProvider.select((value) => value.value?.id));
    if (_uid == null) return null;
    return _fetch();
  }

  Future<OwnProfile> _fetch() async {
    final uid = _uid;
    final profile = OwnProfile(
      await ref.read(authorizationRepositoryProvider).request('profile/me'),
    );
    if (uid != null && profile.account.id != uid) {
      throw StateError('The signed-in account changed.');
    }
    return profile;
  }

  /// Loads the profile again (the hub calls this when it opens). On failure
  /// the previous value is kept and the error is passed to the caller.
  Future<OwnProfile> refresh() async {
    // The first load is already a fresh request; share it instead of
    // sending a second one.
    if (state.isLoading && !state.hasValue) {
      final pending = await future;
      if (pending != null) return pending;
    }
    final profile = await _fetch();
    if (ref.mounted) state = AsyncData(profile);
    return profile;
  }

  /// Stores the profile returned by a successful save.
  OwnProfile replace(Map<String, dynamic> data) {
    final profile = OwnProfile(data);
    if (ref.mounted) state = AsyncData(profile);
    return profile;
  }
}

final ownProfileProvider =
    AsyncNotifierProvider<OwnProfileController, OwnProfile?>(
      OwnProfileController.new,
      retry: (_, _) => null,
    );

/// The name to greet the signed-in person with: the latest saved profile
/// name when known, otherwise the account session's name.
String ownDisplayName(WidgetRef ref) {
  final saved = ref.watch(ownProfileProvider).value?.account.fullName;
  if (saved != null && saved.trim().isNotEmpty) return saved;
  return ref.watch(accountSessionProvider).value?.fullName ?? '';
}

/// Titles people write before their name, with or without the dot.
const _titles = {'dt', 'dt.', 'dr', 'dr.'};

/// The first name for a Home greeting, without a title such as "Dt.", or null
/// when no name is stored.
String? greetingName(String fullName) {
  final words = fullName
      .trim()
      .split(RegExp(r'\s+'))
      .where(
        (word) => word.isNotEmpty && !_titles.contains(word.toLowerCase()),
      );
  return words.isEmpty ? null : words.first;
}
