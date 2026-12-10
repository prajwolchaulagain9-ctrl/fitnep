# Customer Notification History

Open the dashboard bell or the **Notifications** tab to see the existing inbox.
Tapping a reminder marks it read and opens Meals or the Weight History section
of Records. **Mark All as Read** applies to both reminders and existing inbox
notifications. The inbox refreshes when opened or resumed and on pull to refresh.

Android records a reminder only after it confirms the matching notification is
active. The pending alarm queue is never copied to Firestore. The recorded time
is Android's post time, not the scheduled time or proof the customer saw it.

Reminder receipts are stored at `users/{uid}/notifications/reminder-{sha256}`.
Each contains `type`, `title`, `message`, `created_at`, `is_read`, `recipient_id`,
`reference_id` (meal date or weight period), and `event_key` (the document ID).
Only the active customer can create a receipt. The authenticated notifications
API merges the customer's receipts with their existing workflow notifications
from `notifications/{id}` and handles read-state updates. Receipt retries cannot
overwrite an existing row or reset its read state.

## Test on Android

1. Run against a test Firebase project or the local demo with the updated
   Functions and Firestore rules. Sign in as a customer, grant notification and
   exact alarm access, and set an upcoming meal and a weight reminder due soon.
2. Before the reminders arrive, open the bell and verify neither appears. Put
   FitNep in the background without force-stopping it. Once both appear in the
   Android notification tray, reopen history and check title, text, local time,
   newest-first ordering, and unread state.
3. Tap each reminder and verify its destination and read state. Deliver another,
   use **Mark All as Read**, restart FitNep, and verify the read state persists.
4. Repeat with a meal logged before the alarm and with notifications denied or a
   reminder type disabled. Verify the suppressed reminders never enter history.
5. Sign in as another customer and verify the first customer's rows aren't
   visible. Sign back in and confirm there is still one row per delivered occurrence.
