export class WaterIntakeError extends Error {
  constructor(readonly statusCode: 404 | 409 | 500, readonly code: string, message: string) {
    super(message);
    this.name = "WaterIntakeError";
  }
}
