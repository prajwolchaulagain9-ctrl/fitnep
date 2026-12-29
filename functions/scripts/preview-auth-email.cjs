const { mkdirSync, writeFileSync } = require("node:fs");
const { resolve } = require("node:path");
const { firebaseAuthEmail, signupVerificationEmail } = require("../lib/auth_email_templates.js");

const repo = resolve(__dirname, "../..");
const output = resolve(repo, "build/auth-email-preview");
const previewNotice = '<div id="preview-only" style="padding:10px;text-align:center;font:700 12px Arial,sans-serif;background:#52613B;color:#fff;">LOCAL PREVIEW · DUMMY DATA · NO EMAIL SENT</div>';
const installDir = resolve(output, "firebase");
mkdirSync(installDir, { recursive: true });

function writePreview(name, email) {
  const html = email.htmlContent
    .replace(/(<body[^>]*>)/, "$1\n" + previewNotice)
    .replaceAll('href="%LINK%"', 'href="#preview-only"');
  writeFileSync(resolve(output, name + ".html"), html + "\n");
  writeFileSync(resolve(output, name + ".txt"),
    `LOCAL PREVIEW — DUMMY DATA — NO EMAIL SENT\nSubject: ${email.subject}\n\n${email.textContent.replaceAll("%LINK%", "[Firebase action link]")}\n`);
}

writePreview("signup-verification", signupVerificationEmail("042731"));
for (const [action, name] of [["verify", "email-verification-link"], ["reset", "password-reset"]]) {
  const email = firebaseAuthEmail(action);
  writePreview(name, email);
  writeFileSync(resolve(installDir, name + ".html"), email.htmlContent + "\n");
  writeFileSync(resolve(installDir, name + ".txt"), email.textContent + "\n");
}
console.log(output);
