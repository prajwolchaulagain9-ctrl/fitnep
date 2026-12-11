import { FieldValue, Firestore, Transaction } from "firebase-admin/firestore";

export function advanceMealReminderRevision(db: Firestore, transaction: Transaction, clientId: string) {
  transaction.set(db.doc(`users/${clientId}/preferences/notifications`), {
    meal_reminder_revision: FieldValue.increment(1),
  }, { merge: true });
}
