# Isolated QA profile

Use this only for a later real GUI login / persistence / restore test.

- Build: `sh scripts/build-qa-app.sh`
- Default output: `/private/tmp/MedCoreQA/MedCore.app`
- Bundle identifier: `app.medcore.mac.qa` (separate sandbox container)
- Keychain service: `app.medcore.keys.qa`
- Store folder name (also used if the binary is run unsandboxed): `MedCore-QA`
- URL scheme: `medcore-qa` (does not claim `medcore:`)
- Production `container-migration.plist` is not copied into the QA bundle

Launch: `sh scripts/run-qa-app.sh`

This launcher never opens `/Users/dangzihao/Applications/MedCore.app` and never points at the everyday `private-v2.sqlite`. Do not inject tokens or write defaults and then treat that as a real UI login.

The everyday app keeps bundle id `app.medcore.mac`, keychain `app.medcore.keys`, and `Application Support/MedCore`.
