import { Timestamp } from "firebase-admin/firestore";

/** Nepal Standard Time is UTC+05:45 and has no daylight-saving changes. */
export const nepalOffsetMinutes = 5 * 60 + 45;
export const nepalTimeZone = "Asia/Kathmandu";

/** The Nepal calendar date for an instant, in YYYY-MM-DD format. */
export function nepalCalendarDate(instant: number | Date): string {
  const millis = instant instanceof Date ? instant.getTime() : instant;
  return new Date(millis + nepalOffsetMinutes * 60_000).toISOString().slice(0, 10);
}

const nepalFormatter = new Intl.DateTimeFormat("en-US", {
  timeZone: nepalTimeZone,
  year: "numeric",
  month: "short",
  day: "numeric",
  hour: "numeric",
  minute: "2-digit",
});

/** True when an ISO date-time string carries an explicit UTC or numeric offset. */
export function hasExplicitUtcOffset(value: string): boolean {
  return /(?:Z|[+-]\d{2}:?\d{2})$/i.test(value.trim());
}

/** Formats an instant in Nepal Standard Time, labelled with its zone. */
export function formatNepalDateTime(value: string | Date): string {
  const date = typeof value === "string" ? new Date(value) : value;
  if (Number.isNaN(date.getTime())) return "";
  return `${nepalFormatter.format(date)} NPT`;
}
export function storedTimeMillis(value: unknown): number {
  if (value instanceof Timestamp) return value.toMillis();
  if (value instanceof Date) return value.getTime();
  return typeof value === "string" ? Date.parse(value) : NaN;
}
