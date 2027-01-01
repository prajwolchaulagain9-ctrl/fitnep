import { Timestamp, type Firestore, type Transaction } from "firebase-admin/firestore";
import { bmiCheckIns } from "./client_bmi_check_ins";
import { isIntakeMeasurement } from "./client_intake_answers";
import { PrivateRecordsError } from "./private_records";

const pageSize = 50;
const bmiPrefix = "bmi-";

export async function readMeasurementHistory(db: Firestore, transaction: Transaction, clientId: string, after?: string) {
  const versions = db.collection(`client_intakes/${clientId}/versions`);
  const checkIns = bmiCheckIns(db, clientId);
  let intakeQuery = versions.orderBy("submitted_at", "desc");
  // Only standalone check-ins have measured_at. Other readings already appear as intake versions.
  let checkInQuery = checkIns.orderBy("measured_at", "desc");
  if (after) {
    const fromCheckIn = /^bmi-\d{4}-\d{2}-\d{2}$/.test(after);
    const previous = await transaction.get(fromCheckIn ? checkIns.doc(after.slice(bmiPrefix.length)) : versions.doc(after));
    const timestamp = previous.get(fromCheckIn ? "measured_at" : "submitted_at");
    if (previous.get("client_id") !== clientId || !(timestamp instanceof Timestamp)) {
      throw new PrivateRecordsError(400, "Invalid weight history cursor.");
    }
    // At equal timestamps, intake versions come before check-ins.
    intakeQuery = fromCheckIn ? intakeQuery.startAfter(timestamp) : intakeQuery.startAfter(previous);
    checkInQuery = fromCheckIn ? checkInQuery.startAfter(previous) : checkInQuery.startAt(timestamp);
  }

  const [intakes, readings] = await Promise.all([
    transaction.get(intakeQuery.limit(pageSize)), transaction.get(checkInQuery.limit(pageSize)),
  ]);
  const page = [
    ...intakes.docs.map(doc => ({ doc, id: doc.id, time: doc.get("submitted_at"), fieldPrefix: "health_information." })),
    ...readings.docs.map(doc => ({ doc, id: bmiPrefix + doc.id, time: doc.get("measured_at"), fieldPrefix: "" })),
  ].filter(entry => entry.time instanceof Timestamp).sort((a, b) =>
    b.time.seconds - a.time.seconds || b.time.nanoseconds - a.time.nanoseconds,
  ).slice(0, pageSize);
  const records = page.flatMap(({ doc, id, time, fieldPrefix }) => {
    const weight = doc.get(`${fieldPrefix}weight_kg`);
    const height = doc.get(`${fieldPrefix}height_cm`);
    const validWeight = isIntakeMeasurement("weight_kg", weight);
    const validHeight = isIntakeMeasurement("height_cm", height);
    if (doc.get("client_id") !== clientId || (!validWeight && !validHeight)) return [];
    return [{
      id,
      details: {
        ...(validWeight ? { weight_kg: weight } : {}),
        ...(validHeight ? { height_cm: height } : {}),
      },
      recorded_at: time.toDate().toISOString(),
    }];
  });
  return { data: { records, next_cursor: page.length === pageSize ? page.at(-1)!.id : null },
    recordIds: records.map(record => record.id) };
}
