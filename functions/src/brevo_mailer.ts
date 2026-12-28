import { HttpsError } from "firebase-functions/v2/https";
import { signupVerificationEmail } from "./auth_email_templates";

export class BrevoMailer {
  constructor(private readonly environment: NodeJS.ProcessEnv, private readonly transport: typeof fetch = fetch) {}

  assertConfigured() {
    if (!this.environment.BREVO_API_KEY?.trim() || !this.environment.BREVO_SENDER_EMAIL?.trim() ||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(this.environment.BREVO_SENDER_EMAIL.trim())) {
      throw new HttpsError("failed-precondition", "Email delivery is not configured.", {
        reason: !this.environment.BREVO_API_KEY?.trim() ? "missing-brevo-api-key" : "invalid-brevo-sender",
      });
    }
  }

  sendSignupVerification(email: string, code: string): Promise<string> {
    const { subject, textContent, htmlContent } = signupVerificationEmail(code, this.environment.AUTH_EMAIL_ASSET_BASE_URL);
    return this.send(email, subject, textContent, htmlContent);
  }

  async send(email: string, subject: string, textContent: string, htmlContent?: string): Promise<string> {
    this.assertConfigured();
    const response = await this.transport("https://api.brevo.com/v3/smtp/email", {
      method: "POST",
      headers: { "api-key": this.environment.BREVO_API_KEY!.trim(), "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify({
        sender: { email: this.environment.BREVO_SENDER_EMAIL!.trim(), name: this.environment.BREVO_SENDER_NAME || "FitNep" },
        to: [{ email }], subject, textContent, htmlContent,
      }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!response.ok) {
      throw new HttpsError(response.status === 401 || response.status === 403 ? "failed-precondition" : "unavailable",
        "Email delivery could not be completed.", {
          reason: response.status === 401 ? "email-provider-authentication" : "email-provider-rejection",
          providerStatus: response.status,
        });
    }
    const body = await response.json() as { messageId?: unknown };
    if (typeof body.messageId !== "string" || !body.messageId.trim()) {
      throw new HttpsError("unavailable", "Email delivery was not confirmed.");
    }
    return body.messageId;
  }
}
