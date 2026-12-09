import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../repo/notifications/android_meal_reminders.dart';
import '../../../repo/notifications/reminder_preferences_repository.dart';
import '../../../viewmodel/notifications/meal_reminder_sync.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class NotificationSettings extends ConsumerWidget {
  const NotificationSettings({
    required this.uid,
    required this.preferences,
    super.key,
  });

  final String uid;
  final AsyncValue<ReminderPreferences> preferences;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = preferences.value;
    final canEdit =
        settings != null && !preferences.isLoading && !preferences.hasError;
    final sync = AndroidMealReminders.supported && settings?.mealEnabled == true
        ? ref.watch(mealReminderSyncProvider)
        : null;
    return FitSettingsGroup(
      title: 'Notification Settings',
      children: [
        SwitchListTile.adaptive(
          secondary: const IconBadge(icon: Icons.restaurant_outlined, size: 36),
          title: const Text('Meal Reminders'),
          value: settings?.mealEnabled ?? false,
          onChanged: canEdit
              ? (enabled) => _save(context, ref, mealEnabled: enabled)
              : null,
        ),
        SwitchListTile.adaptive(
          secondary: const IconBadge(
            icon: Icons.monitor_weight_outlined,
            size: 36,
          ),
          title: const Text('Weight Update Reminders'),
          value: settings?.weightEnabled ?? false,
          onChanged: canEdit
              ? (enabled) => _save(context, ref, weightEnabled: enabled)
              : null,
        ),
        FitSettingsTile(
          icon: Icons.schedule_rounded,
          title: 'Meal reminder time',
          subtitle: settings == null
              ? null
              : '${settings.mealMinutesBefore} minutes before',
          onTap: canEdit
              ? () => _chooseMealTime(context, ref, settings.mealMinutesBefore)
              : null,
        ),
        if (sync?.value case final access?
            when access != MealReminderAccess.ready)
          FitSettingsTile(
            icon: Icons.notifications_active_outlined,
            title: access == MealReminderAccess.notifications
                ? 'Allow notifications'
                : 'Allow exact alarms',
            subtitle: access == MealReminderAccess.notifications
                ? 'Enable Android notifications for meal reminders.'
                : 'Enable Alarms & reminders to use your chosen reminder time.',
            onTap: () => _requestAndroidAccess(context, ref),
          )
        else if (sync?.hasError == true)
          FitSettingsTile(
            icon: Icons.refresh_rounded,
            title: 'Could not sync meal reminders',
            subtitle: 'Tap to try again.',
            onTap: () => ref.invalidate(mealReminderSyncProvider),
          ),
        if (preferences.isLoading)
          const FitLoadingState(label: 'Loading reminder settings')
        else if (preferences.hasError)
          FitErrorState(
            title: 'Reminder settings unavailable',
            message: switch (preferences.error) {
              FirebaseException(code: 'permission-denied') =>
                'Firebase denied access to your reminder settings.',
              _ => 'Could not load your reminder settings.',
            },
            onRetry: () => ref.invalidate(reminderPreferencesProvider(uid)),
          )
        else if (settings?.isSaving ?? false)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Semantics(
              liveRegion: true,
              child: const Text('Saving reminder settings...'),
            ),
          ),
      ],
    );
  }

  Future<void> _requestAndroidAccess(
    BuildContext context,
    WidgetRef ref,
  ) async {
    try {
      await ref.read(androidMealRemindersProvider).requestAccess();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open Android reminder settings.'),
          ),
        );
      }
    } finally {
      if (context.mounted) ref.invalidate(mealReminderSyncProvider);
    }
  }

  Future<void> _chooseMealTime(
    BuildContext context,
    WidgetRef ref,
    int currentMinutes,
  ) async {
    final selected = await showDialog<int>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Meal reminder time'),
        children: [
          RadioGroup<int>(
            groupValue: currentMinutes,
            onChanged: (minutes) => Navigator.of(dialogContext).pop(minutes),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final minutes in mealReminderLeadTimes)
                  RadioListTile<int>(
                    value: minutes,
                    title: Text('$minutes minutes before'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (selected != null && context.mounted) {
      await _save(context, ref, mealMinutesBefore: selected);
    }
  }

  Future<void> _save(
    BuildContext context,
    WidgetRef ref, {
    bool? mealEnabled,
    bool? weightEnabled,
    int? mealMinutesBefore,
  }) async {
    try {
      await ref
          .read(reminderPreferencesRepositoryProvider)
          .save(
            uid,
            mealEnabled: mealEnabled,
            weightEnabled: weightEnabled,
            mealMinutesBefore: mealMinutesBefore,
          );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save reminder settings. Please try again.',
            ),
          ),
        );
      }
    }
  }
}
