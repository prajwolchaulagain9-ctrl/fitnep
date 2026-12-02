# Default packages

The app reads the managed `packages` collection through the Render API. These
defaults follow the FitNEP enrollment form. Each listed total includes the
NPR 1,000 doctor consultation fee.

| Package | Duration | Total price (NPR) | Included guidance |
| --- | --- | --- | --- |
| One Month Program | 1 calendar month | 7,000 | Personalized diet plan and ongoing guidance |
| 3 Months Program | 3 calendar months | 18,500 | Regular plan updates and support for healthier habits |
| 6 Months Program | 6 calendar months | 31,000 | Ongoing monitoring and personalized nutrition support |
| Transformation Program | Until the client's agreed goal is reached | 51,000 | Personalized support and diet planning |

Goal-based catalog entries store `duration_months: null`. A verified
Transformation membership has a start date. When the client reaches the agreed
goal, an administrator opens the verified payment in **Payment review** and
selects **Mark goal complete**. The API records the end time and an audit event.
New selections are available once the goal-based membership is complete.

The catalog update reuses the Basic, Standard, and Premium document IDs and
creates a separate Transformation entry. Package history records the
administrator and the before/after values. Existing memberships and pending
payments use the package terms captured when each client selected a package.

`functions/scripts/configure-default-packages.cjs` previews changes by default.
An explicit `--apply` enables writes. It uses the operator's existing Firebase
CLI login, requires an active app administrator, refuses emulators and refuses
to overwrite package values that differ from the known previous terms or
these defaults. It runs only when invoked by an operator.

Deploy the updated API and distribute the updated app before publishing the
catalog. From the repository root, build and preview the changes. An active
administrator can apply the catalog after checking the preview.

```bash
npm --prefix functions run build
node functions/scripts/configure-default-packages.cjs
node functions/scripts/configure-default-packages.cjs --apply
```

The pre-change catalogue backup is retained in the ignored
`.dart_tool/default-packages` directory. The script checks the saved catalog
and compares existing membership snapshots after applying it.
