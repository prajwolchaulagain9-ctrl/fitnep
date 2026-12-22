# Local and Render backend selection

Development runs try `http://127.0.0.1:3300/healthz` first (and
`http://10.0.2.2:3300/healthz` on Android). If the local server is ready, the
app uses it. Otherwise it uses `https://fitnep-api.onrender.com/`.
API operations, account checks, OTP requests and hosted session operations all
share the same `BackendResolver`.

Health decisions are cached for 15 seconds. The app checks local availability
again after that interval when the next request arrives. A connection failure
marks that endpoint unavailable for the same interval. Safe GET/HEAD requests
can retry once on the other backend; writes are not automatically replayed.
Authorization failures do not trigger fallback.

Release builds use the configured remote URL and do not automatically probe
localhost. Explicit Firebase emulator mode keeps its existing local-only setup.
Both live backends must use the same Firebase project and Firestore database,
and run the matching authentication/session implementation.

## Team setup

Use Node 22 and sign in with the Firebase CLI for the shared project. Add the
mail settings described in [signup email setup](signup-email-fixes.md) to the
ignored `functions/.secret.local`. Both servers need the same
`SIGNUP_OTP_HASH_SECRET` for password setup and replacement across backends.

For an Android emulator, run one command from the repository root:

```powershell
node scripts/start-local-emulator.cjs
```

This builds the backend, forwards port 3300 with `adb reverse` when a device is
connected, and starts the local API on port 3300. Launch a development app
normally; an `API_BASE_URL` override is no longer required. The emulator reaches
the server through `127.0.0.1:3300` (USB forward) or `10.0.2.2:3300` (direct).

The local server does not call Render. If `functions/.secret.local` has no
Brevo keys, signup verification codes are printed in this terminal.

To start only the server without the build and `adb reverse` step:

```powershell
npm --prefix functions run build
node functions/scripts/start-live-local.cjs
```

For a physical Android device, forward port 3300 over USB (`adb reverse tcp:3300
tcp:3300`) or set `LOCAL_API_BASE_URL` to the laptop's reachable LAN address.
The local server binds all interfaces, so both paths work.

Force remote-only testing:

```powershell
flutter run --dart-define=AUTO_LOCAL_BACKEND=false
```

`API_BASE_URL` can still override the primary backend. Development candidates
are the configured local URL, the primary URL, then the existing Render URL.
The local runner reads `.env.local` followed by the ignored `.secret.local`,
which overrides blank template values.

The current task's testing after the laptop-only request did not use the phone.
See [email delivery evidence](signup-email-fixes.md) for confirmed OTP and
temporary-password delivery, and the environment values to copy to Render.

## Daily meals on the client dashboard

The Meals card uses `GET` and `PUT /clients/:id/daily-meals`. A healthy `/healthz`
does not guarantee those routes are deployed. If the card only shows **Could not
load meals**, check that the Android app is reaching a backend built from a
revision with the daily-meals routes. The Render configuration targets
`development` with automatic deploys disabled; rebuilding Flutter alone does not
update that service.

Compare the `build_sha` from `/healthz` with the revision containing the route.
The debug Meals log distinguishes HTTP failures, connection failures and invalid
responses without logging tokens, session IDs, client IDs or response bodies.

To point an already running Android debug build at the current checkout using
its default local URL, build the API, forward the local port and start the same
API against the shared Firebase project:

```powershell
npm --prefix functions run build
adb -s <device-id> reverse tcp:3300 tcp:3300
node functions/scripts/start-live-local.cjs --skip-workflow-recovery
```

This mode skips background reconciliation and notification delivery. The
server still performs normal session and access checks. After the local backend
is reachable, tap **Try again**; the backend resolver may take up to 15 seconds
to stop using its cached remote selection.

To preview without deploying, use the local server and Android setup above.
Sign in as a client with a published plan whose date range includes today in
Nepal. A date with no assigned meals shows **No meals scheduled**, not a retry
error. Test Log and Skip against the local Firebase emulators rather than
changing a live client's history.
