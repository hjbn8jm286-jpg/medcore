# Google 登录（macOS 原生版）

## Status / scope

Implemented in the isolated Google-login candidate, not deployed and not merged
into the Mac. It deliberately stays disabled without a real client ID in both
the app bundle and account server. No real Google account sign-in has been
performed. Email/Apple auth, the current opaque MedCore session response, Keychain
storage names, and private-sync ownership/device-consent rules are retained.

## Exact Google Cloud setup

1. In the intended Google Cloud project, configure Google Auth Platform branding,
   audience and consent screen. Choose External unless the app is intentionally
   Workspace-internal. While Testing, add the actual Google test accounts to the
   audience. Supply your real support/privacy/homepage details; do not invent
   legal URLs or treat the pending domain registration as a deployed service.
2. Create **one OAuth client, application type `Desktop app`**, for this macOS
   implementation. Copy its real public `client_id` (ends in
   `.apps.googleusercontent.com`). **Do not use an iOS client or a Web application
   client.** Google explicitly continues to support Desktop loopback redirects;
   iOS/Android/Chrome loopback deprecation is not applicable to Desktop clients.
3. Runtime Google redirect is exactly `http://127.0.0.1:<ephemeral-port>/` with a
   trailing slash; the app binds IPv4 loopback on an OS-assigned port before
   authorization. The same exact URI is saved by the server at start and used at
   token exchange. Desktop clients do not require enumerating random-port URLs
   in a Web client's Authorized redirect URIs list. Do not register a public API
   callback, a `medcore:` callback, `localhost`, OOB, or a fixed example port for
   this implementation. There is no OAuth web callback route on Flask.
4. On the account server, set `MEDCORE_GOOGLE_DESKTOP_CLIENT_ID` to that real
   Desktop client ID. `Server/deploy/production.env.example` leaves it empty.
   Existing compose `env_file` passes it through; Docker now includes the module.
   Preflight validates a nonempty ID's shape, NOT actual ownership/client type.
5. Build the app using the **same** environment variable and the existing
   `scripts/build-app.sh`; it writes `MedCoreGoogleClientID` into Info.plist before
   signing. For another build pipeline, add that string key to the signed app's
   Info.plist. Do not edit a signed installed bundle afterward. The client rejects
   server authorization URLs whose client ID differs from the bundled ID.
6. No Web/server client ID, client secret, API key, service account, Google SDK,
   custom URL scheme, Apple-associated domain, or refresh-token storage is needed
   for this flow. Google's current Desktop token-exchange docs mark client secret
   optional. No secret is embedded. Only `openid` is requested, not Google Drive,
   Gmail, profile or email scopes. Existing app-sandbox network client/server
   entitlements already permit outbound HTTPS and the loopback listener.
7. Keep the account API behind the existing valid HTTPS reverse proxy. The API
   host need not equal the Google redirect host: the code returns to the Mac, then
   travels over HTTPS to the API. Google token/JWKS endpoints must be reachable
   from the server, and Google authorization must be reachable in the Mac's system
   browser. Network restrictions in mainland China may prevent either leg; this
   implementation does not add a proxy or bypass. App branding/domain verification
   and publishing requirements depend on the project's console status.

A domain purchase alone is not OAuth setup. Actual Cloud project/client setup,
consent publication as appropriate, production HTTPS configuration/deployment and
native end-to-end verification remain blockers. No credentials or cloud changes
were created by this patch.

## Flow and threat boundaries

- External system browser via `NSWorkspace.open`, **not an embedded webview**.
  `ASWebAuthenticationSession` is not used: this is Google's Desktop native
  loopback method rather than the platform-specific iOS/custom-scheme flow.
- App generates a CSPRNG 32-byte PKCE verifier, keeps it in memory, and sends only
  its S256 challenge to `/v1/auth/google/start`. No plaintext-PKCE fallback.
- Server fixes the client ID/endpoints, allows only `http://127.0.0.1:1024–65535/`,
  generates independent random state + OIDC nonce + flow ID and persists a
  five-minute flow in SQLite. Flow ID, state, and nonce are stored as keyed hashes.
- App validates Google's exact HTTPS authorization endpoint, expected client,
  redirect, state, S256 challenge, scope and response type before opening it.
  Loopback binds only 127.0.0.1, caps connections/header bytes/lifetimes, checks
  method/Host/path/port, rejects duplicate parameters and incorrect state, and
  supports cancel/timeout. Unsolicited bad callbacks do not finish the flow.
- `/complete` receives code + verifier, never trusts a client-provided email,
  subject or ID token, consumes the flow atomically **before** Google I/O,
  verifies state/PKCE/client/link mode/session and exchanges the code at Google's
  fixed HTTPS endpoint. Redirects are not followed; certificate validation is
  enabled. Failure requires starting a new flow. There are no automatic retries.
- Backend validates RS256 signature using Google's fixed JWKS endpoint, accepted
  Google issuer (`https://accounts.google.com` or `accounts.google.com`), exact
  configured Desktop audience, `azp` when present, required expiry/issued-at,
  nonempty subject and matching server nonce. A short-lived code replay ledger
  adds defense in depth; consumed flows block concurrent/replayed completions.
- Auth responses use no-store. Google access/ID/refresh tokens are not persisted
  or returned to the app. Codes/verifiers/tokens are not logged by this module.
  Keep reverse-proxy/APM request-body capture disabled for auth routes.
- Success returns the existing `{userID, accessToken}` with an opaque 30-day
  MedCore session, hashed in the existing sessions table. App stores the token
  under `sync-token:<MedCore userID>` in Keychain. Historical `account.apple.*`
  preferences remain the shared MedCore account/origin keys, not Google subjects.
  PrivateSyncBootstrap already watches these keys and uses its existing device
  registration, local-data consent and account/endpoint ownership gates.
- App cancels if account/server/method changes while signing in; it refuses to
  install a different account ID from an explicit link response.

## Account semantics (important)

First Google login creates a Google-only MedCore account keyed by **verified
Google subject**, not email. No Google email is saved in the accounts.email
column and matching an existing email does **not** link or merge anything.

To retain an existing email/Apple account and its synced data, first sign into
that account, then deliberately click **绑定 Google 账号**. Both start and complete
require the same still-valid MedCore bearer session; it is rechecked after Google
I/O. The new Google identity is attached to that exact account ID. A Google
identity already attached elsewhere, or an account already attached to a different
Google identity, returns 409 with no merge or reassignment. One Google identity
per MedCore account is supported. If the user created two accounts independently,
this patch does not merge them. No unlink/account-deletion feature is introduced.

Google authorization expiry/revocation does not immediately revoke an existing
MedCore session: it has the same independent 30-day lifetime/logout behavior as
current account sessions. Cross-Account Protection/RISC is not implemented. Do
not claim that Google logout automatically logs out MedCore.

## Verification

Offline server suite:

```sh
python3 -m venv /tmp/medcore-google-venv
/tmp/medcore-google-venv/bin/pip install -r Server/requirements.lock
/tmp/medcore-google-venv/bin/python -m unittest discover -s Server -p 'test_*.py' -v
```

Tests use generated RSA keys and verify real signed JWTs; only Google network
transport/key acquisition are mocked. Include wrong issuer/audience/azp,
expired/future/missing claims, bad signature/algorithm, nonce/state/PKCE mismatch,
unsafe redirects, disabled configuration, flow/code replay, concurrent completion,
rate limiting, provider failure, explicit-link conflicts, session revocation,
email non-linking, Apple-account linking, and current private sync/logout.

On a Mac with the actual SDK and signing material:

```sh
swift run MedCoreChecks --google-oauth-only
# Set the real public Desktop ID in this command's environment, never a fake ID.
scripts/build-app.sh
```

Then test browser success/cancel, timeout, app closing/settings changes, wrong
client configuration, first sign-in/relogin, email-account and Apple-account
linking, conflict rejection, same-account sync on two devices, account isolation
and logout. The new CoreChecks flag runs deterministic authorization URL/callback
checks only, not a live Google login. The source candidate has been Swift syntax
parsed on Linux, and the exact Foundation-only validator/check code has also
been compiled and executed with portable Swift 6.0.3. **That is not a full macOS
app build, Network.framework/Keychain runtime test, codesign or live OAuth test.**

## Official references opened for this implementation

- [Google OAuth 2.0 for Desktop Apps](https://developers.google.com/identity/protocols/oauth2/native-app)
  — Desktop client type, system browser, loopback random port, S256 PKCE and
  optional client secret at token exchange (page updated 2026-11-16 UTC).
- [Google loopback migration guide](https://developers.google.com/identity/protocols/oauth2/resources/loopback-migration)
  — explicit continued Desktop support vs mobile client deprecation.
- [Google OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect)
  — code flow, nonce, Google JWKS, issuer/audience/expiry and subject validation.

Opened 2026-11-19 (Asia/Shanghai). Console/API and publishing constraints should
be rechecked when real credentials are provisioned, not assumed from this patch.
