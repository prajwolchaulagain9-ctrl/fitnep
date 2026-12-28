import { SIGNUP_EMAIL_CODE_TTL_MINUTES } from "./signup_email_code_service";

const font = "-apple-system,BlinkMacSystemFont,'Segoe UI',Arial,sans-serif";
const palette = {
  ivory: "#F5F3EA",
  paper: "#FFFEFA",
  olive: "#52613B",
  ink: "#22291B",
  muted: "#4B5544",
  border: "#DFE3D5",
  code: "#E9EDDF",
};

function logoSrc(value?: string): string | undefined {
  const url = URL.parse(value?.trim() ?? "");
  if (!url || url.protocol !== "https:" || url.username || url.password || url.search || url.hash) return;
  if (!url.pathname.endsWith("/")) url.pathname += "/";
  return new URL("fitnep-logo.png", url).href
    .replaceAll("&", "&amp;").replaceAll('"', "&quot;")
    .replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}

function layout(subject: string, heading: string, content: string, note: string, assetBaseUrl?: string): string {
  const { ivory, paper, olive, ink, muted, border } = palette;
  const source = logoSrc(assetBaseUrl);
  const logo = source
    ? `<img src="${source}" width="64" height="79" alt="FitNep"
              style="display:block;margin:0 auto;border:0;color:inherit;font:700 19px ${font};">`
    : "FitNep";

  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="color-scheme" content="light dark">
  <meta name="supported-color-schemes" content="light dark">
  <title>${subject}</title>
  <style>
    :root { color-scheme:light dark; supported-color-schemes:light dark; }
    @media (prefers-color-scheme: dark) {
      .page { background-color:#1D211A !important; }
      .card { background-color:#272D23 !important; border-color:#495442 !important; }
      .ink, .brand { color:#F4F2E7 !important; }
      .muted { color:#CDD4C6 !important; }
      .divider { border-color:#495442 !important; }
      .code { background-color:#394733 !important; border-color:#57664E !important; color:#F4F2E7 !important; }
    }
    [data-ogsc] .page { background-color:#1D211A !important; }
    [data-ogsc] .card { background-color:#272D23 !important; border-color:#495442 !important; }
    [data-ogsc] .ink, [data-ogsc] .brand { color:#F4F2E7 !important; }
    [data-ogsc] .muted { color:#CDD4C6 !important; }
    [data-ogsc] .divider { border-color:#495442 !important; }
    [data-ogsc] .code { background-color:#394733 !important; border-color:#57664E !important; color:#F4F2E7 !important; }
  </style>
</head>
<body class="page" bgcolor="${ivory}" style="margin:0;padding:0;background-color:${ivory};font-family:${font};-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" class="page" bgcolor="${ivory}" style="background-color:${ivory};">
    <tr><td align="center" style="padding:24px 14px;">
      <!--[if mso]><table role="presentation" align="center" width="580" cellspacing="0" cellpadding="0" border="0"><tr><td><![endif]-->
      <table role="presentation" align="center" width="100%" cellspacing="0" cellpadding="0" border="0" class="card" bgcolor="${paper}"
        style="width:100%;max-width:580px;table-layout:fixed;background-color:${paper};border:1px solid ${border};border-radius:16px;">
        <tr><td align="center" class="brand" style="padding:24px 24px 0;color:${olive};font:700 22px/30px ${font};">${logo}</td></tr>
        <tr><td align="center" class="ink" style="padding:16px 24px 28px;color:${ink};font:16px/24px ${font};">
          <h1 style="margin:0 0 16px;font:700 28px/34px ${font};">${heading}</h1>
          ${content}
          <div class="muted divider" style="margin:24px 0 0;padding-top:18px;border-top:1px solid ${border};color:${muted};font:14px/21px ${font};">
            <p style="margin:0 0 12px;">${note}</p>
            <p class="brand" style="margin:0;color:${olive};font-weight:700;">FitNep Team</p>
          </div>
        </td></tr>
      </table>
      <!--[if mso]></td></tr></table><![endif]-->
    </td></tr>
  </table>
</body>
</html>`;
}

export function signupVerificationEmail(code: string, assetBaseUrl?: string) {
  if (typeof code !== "string" || code.length !== 6 || /[^0-9]/.test(code)) {
    throw new Error("A six-digit verification code is required.");
  }
  const subject = "Verify your FitNep email address";
  const heading = "Verify your email address";
  const welcome = "Welcome to FitNep!";
  const instructions = "Enter the following verification code in your FitNep app to complete your registration.";
  const expiry = `This code expires in ${SIGNUP_EMAIL_CODE_TTL_MINUTES} minutes.`;
  const security = "For your security, never share this code with anyone.";
  const note = "If you didn't request this verification code, you can safely ignore this email.";
  const { code: tint, olive, border } = palette;
  const content = `<p style="margin:0 0 6px;font-weight:700;">${welcome}</p>
          <p style="margin:0 0 20px;">${instructions}</p>
          <table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0">
            <tr><td align="center" class="code" bgcolor="${tint}" style="padding:12px 18px;background-color:${tint};border:1px solid ${border};border-radius:10px;color:${olive};">
              <span id="verification-code" dir="ltr" style="display:inline-block;white-space:nowrap;font:700 38px/48px SFMono-Regular,Consolas,'Liberation Mono',monospace;letter-spacing:5px;">${code}</span>
            </td></tr>
          </table>
          <p class="muted" style="margin:14px 0 4px;color:${palette.muted};font-size:14px;line-height:21px;">${expiry}</p>
          <p class="muted" style="margin:0;color:${palette.muted};font-size:14px;line-height:21px;">${security}</p>`;
  return {
    subject,
    textContent: [heading, welcome, instructions, code, expiry, security, note, "FitNep Team"].join("\n\n"),
    htmlContent: layout(subject, heading, content, note, assetBaseUrl),
  };
}

// Firebase replaces the action placeholder with its existing link at send time.
export function firebaseAuthEmail(action: "verify" | "reset", assetBaseUrl?: string) {
  const verify = action === "verify";
  const subject = verify ? "Verify your FitNep email address" : "Reset your FitNep password";
  const heading = verify ? "Verify your email address" : "Reset your password";
  const instructions = verify
    ? "Open the verification link to confirm your email address. Then return to the FitNep app to finish registration."
    : "Open the reset link to choose a new password for your FitNep account. You can also copy the link into FitNep.";
  const label = verify ? "Verify email address" : "Reset password";
  const note = verify
    ? "If you didn't request this verification email, you can safely ignore it."
    : "If you didn't request a password reset, you can safely ignore this email.";
  const content = `<p style="margin:0 0 22px;">${instructions}</p>
          <table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0">
            <tr><td align="center" bgcolor="${palette.olive}" style="background-color:${palette.olive};border-radius:8px;mso-padding-alt:12px 22px;">
              <a href="%LINK%" style="display:inline-block;padding:12px 22px;color:#FFFFFF;text-decoration:none;font:700 16px/24px ${font};mso-padding-alt:0;">${label}</a>
            </td></tr>
          </table>`;
  return {
    subject,
    textContent: [heading, instructions, `${label}: %LINK%`, note, "FitNep Team"].join("\n\n"),
    htmlContent: layout(subject, heading, content, note, assetBaseUrl),
  };
}
