# Private sync integration review

## Implemented in the merged working copy

- Account-authenticated device registration and opaque push/pull storage.
- Durable revision receipts: retrying revision A after later revision B acknowledges A without resurrecting it; changed bytes/baseline under a receipt are rejected. Versions increase across an account. SQLite write transactions serialize concurrent workers.
- Bounded JSON input, hostile type/depth/number/cursor validation, 10 MB byte-budgeted pull pages, and transactional rejection of oversized conflict responses. The client sends at most five records per push, also respecting its existing 4 MB request budget.
- Endpoint + account ledger partitioning. Runtime snapshots its session token so switching servers cannot inject a new token into an old transport. Per-store OS file lease prevents two windows/processes driving independent engines against the same business database. Cancelling a view task drains its own runner before releasing its lease.
- The engine captures local changes every synchronization turn, not only at startup. Pending edits and tombstones survive retries. New edits refresh conflict dialogs, and an old in-flight ACK rebases but does not acknowledge a newer local revision.
- Actual adapters: attempts, mistakes, annotations (note/favorite/mastered), private questions, existing typed private knowledge, and custom papers/templates. Private question identity is persisted independently of local row numbers and later content-hash changes; identical initial imports converge across devices. Topic links are included.
- Saved papers/templates use the actual ExamRules/FixedExam model. Papers transmit rules and stable question references only, never embedded public Question bodies. Missing questions leave a durable reference-only definition pending until the referenced packages/questions are available. A journal preserves the old file until replacement materializes. A paper with saved local exam responses cannot be cloud-deleted out from under those responses.
- Incoming business changes refresh the study UI. Unsupported legacy public identifiers remain local and produce a visible skipped-count warning.
- Secure SMTP adapter and offline production preflight; Caddy/Compose/persistence/secret-file templates. No production credentials, email sends, certificate issuance or deployment actions.

## Deliberate limits / still required

- `paperGeneration` has no identified persisted generation-history business model in the examined source. `backupMetadata` has no identified local snapshot metadata store/provider. Both remain explicitly unsupported, not dummy-success adapters. ExamAttempt session/answer files are not the same as Store.attempts and are not synchronized as generation history.
- The legacy app has one shared business store, not complete per-account UI profiles. First adoption requires in-app confirmation; another account or endpoint cannot adopt/upload it. This is fail-closed ownership, **not full multi-account profile support**. After restoring a backup, sync is deliberately suspended until an isolated-profile reconciliation workflow is implemented; it must not silently upload a different account's backup or reuse old row mappings. The backup data itself remains available locally.
- Only knowledge supports keep-both conflict copies; other entities support local/cloud choices. The existing conflict panel disables keep-both outside knowledge.
- One window owns a shared-store engine; other windows show that another window is syncing rather than creating a racing engine. Shared conflict-panel sessions across every window are not implemented.
- Production SMTP/provider/domain/hosting/signing values were not present in the examined configuration. Known nonsecret signing reference: `app.medcore.mac`; docs mention MEDCORE_APPLE_PROFILE / MEDCORE_SIGNING_IDENTITY and APNs key-variable names, not real provisioning.
- Linux portable Swift harnesses run real sync/ledger/table SQL and the actual question/exam codecs, with platform crypto/keychain/network and the full Store initializer replaced by explicit test stubs. This is **not a full macOS AppKit/SwiftUI build**, code signing or a production end-to-end test. The modified UI sources were syntax-parsed only.
- The isolated working tree currently contains the fetched integration subset, not a complete downloaded copy of every original app/source/resource. Do not present its archive as the full project or a distributable app. Known remaining source IDs and unresolved folders are recorded in the source inventory. The corrected patch is intended for the complete original project, after hash verification and native build.

## Merge / verification gates

1. Preserve the pristine snapshot and Drive ID/hash manifest. No Drive originals have been changed.
2. Complete the source/resource snapshot or use the coordinator's verified full project target.
3. Verify each edited original hash; apply the patch to that target without overwriting unexpected concurrent edits. Keep a backup.
4. Build with Xcode/Swift 6 on macOS and run the original MedCoreChecks/UI checks. Exercise sign-out, account/server changes, cancellation, two windows, restore blocking and conflict UI.
5. Provision real infrastructure and secrets through an approved operator flow; verify storage encryption, SMTP and real TLS. Never claim the templates themselves created certificates or enabled mail.
