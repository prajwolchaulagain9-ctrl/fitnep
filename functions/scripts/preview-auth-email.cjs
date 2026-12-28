const { copyFileSync, mkdirSync, writeFileSync } = require("node:fs");
const { resolve } = require("node:path");
const { firebaseAuthEmail, signupVerificationEmail } = require("../lib/auth_email_templates.js");

const repo = resolve(__dirname, "../..");
const templateDir = resolve(repo, "docs/auth-email");
const output = resolve(repo, "build/auth-email-preview");
const previewAssets = "https://fitnep-preview.invalid/assets/";
const previewNotice = '<div id="preview-only" style="padding:10px;text-align:center;font:700 12px Arial,sans-serif;background:#52613B;color:#fff;">LOCAL PREVIEW · DUMMY DATA · NO EMAIL SENT</div>';
const installDir = resolve(output, "firebase");
mkdirSync(installDir, { recursive: true });
mkdirSync(resolve(output, "assets"), { recursive: true });
copyFileSync(resolve(templateDir, "assets/fitnep-logo.png"), resolve(output, "assets/fitnep-logo.png"));

function writePreview(name, email) {
  const html = email.htmlContent
    .replace(/(<body[^>]*>)/, "$1\n" + previewNotice)
    .replaceAll(previewAssets, "assets/")
    .replaceAll('href="%LINK%"', 'href="#preview-only"');
  writeFileSync(resolve(output, name + ".html"), html + "\n");
  writeFileSync(resolve(output, name + ".txt"),
    `LOCAL PREVIEW — DUMMY DATA — NO EMAIL SENT\nSubject: ${email.subject}\n\n${email.textContent.replaceAll("%LINK%", "[Firebase action link]")}\n`);
}

writePreview("signup-verification", signupVerificationEmail("042731", previewAssets));
for (const [action, name] of [["verify", "email-verification-link"], ["reset", "password-reset"]]) {
  writePreview(name, firebaseAuthEmail(action, previewAssets));
  const email = firebaseAuthEmail(action, process.env.AUTH_EMAIL_ASSET_BASE_URL);
  writeFileSync(resolve(installDir, name + ".html"), email.htmlContent + "\n");
  writeFileSync(resolve(installDir, name + ".txt"), email.textContent + "\n");
}
console.log(output);
