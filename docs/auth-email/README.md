# FitNep authentication emails

The hosted API and the Firebase callable functions both render the six-digit
signup email in `functions/src/auth_email_templates.ts` and submit its HTML and
plain-text versions through the existing Brevo transactional API. There is no
Brevo template to install. The expiry copy reads the same ten-minute value as
the verification service. [Brevo transactional email API](https://developers.brevo.com/reference/send-transac-email)

## Local preview

```sh
npm --prefix functions run build
node functions/scripts/preview-auth-email.cjs
```

Open `build/auth-email-preview/signup-verification.html` in a browser. The
preview uses dummy code `042731`, a local copy of the optimized logo, and a
visible preview banner. The folder also contains both Firebase message previews,
their plain-text equivalents, and a `firebase/` folder with the installable
markup and literal `%LINK%` placeholders. Preview action buttons stay on the
local page. The script writes files and performs no email or network requests.

## Logo for delivery

Publish [fitnep-logo.png](assets/fitnep-logo.png) in a public HTTPS directory
approved for FitNep artwork. The optimized transparent logo is about 9 KB.

Set `AUTH_EMAIL_ASSET_BASE_URL` to that directory in the environment of each
backend that sends codes. An unset or invalid value uses the text wordmark.
The logo has alt text, and the instructions and code remain readable when
images are blocked. The logo URL contains no recipient or verification data.

No public Privacy Policy or support URL was established in the repository.
The in-app Privacy Policy route is not an external email link.

The authored templates contain no tracking pixels. Brevo can add tracking
after submission and does not document a send-request switch that guarantees
pixel-free delivery. Confirm provider-side tracking can be disabled before
rollout. Anonymized tracking does not disable it.
[Brevo tracking settings](https://help.brevo.com/hc/en-us/articles/11643306229906-Can-I-anonymize-the-tracking-of-opens-and-clicks-for-my-emails)

## Firebase templates

Firebase sends both link flows. In the Firebase console, open
**Authentication → Templates** for the existing project. Leave the current
action URL and sender configuration in place.
[Firebase email template documentation](https://firebase.google.com/docs/auth/customize-auth-emails)

| Template | Subject | Body |
| --- | --- | --- |
| Password reset | Reset your FitNep password | Paste [password-reset.html](password-reset.html) into the message editor. Keep `%LINK%` intact so Firebase inserts the current password reset action link. |
| Email address verification | Verify your FitNep email address | Firebase's built-in service locks this message body. [email-verification-link.html](email-verification-link.html) is a design reference with the existing `%LINK%` placeholder. The subject and sender display name are editable. |

The checked-in drafts use the text wordmark so they render without a hosted
logo. After publishing the logo, run the same preview command with
`AUTH_EMAIL_ASSET_BASE_URL` set and use the matching HTML from
`build/auth-email-preview/firebase/`. Firebase manages the delivery format
for its messages. The generated `.txt` files are reference alternatives.
