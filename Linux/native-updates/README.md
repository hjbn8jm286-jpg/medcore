# MedCore native Linux updates

This is the native Avalonia application, not the HTML/Linux wrapper. Installation and updates run under the current user without sudo. On startup, the stable launcher uses the last installed version immediately, then silently checks at most hourly on launch. An authenticated newer version becomes active on the next launch. An offline or rejected update never switches the pointer. Existing application config, SQLite, study records and package directories are not moved or written by the updater. The process does not use a cron service or replace the currently running executable; periodic checks require reopening the app.

## Release procedure

1. Produce and contents-audit a normal, self-contained Avalonia Linux publish directory per architecture. No private data, fixture/QA relay, source material, or production secrets.
2. Provision a dedicated Ed25519 release public key from the offline release signer. Never ship the private key. The public key fingerprint and full install-kit checksum must reach users through the authenticated release channel. Existing portable installations and their original shortcuts are unaffected. Users must install once from the trusted kit and switch to the new menu or desktop launcher.
3. Run the below command once per architecture (Python 3.9+ to generate release artifacts). This makes a pinned initial-install archive and a separate compatible native payload. The command emits that architecture's release metadata:
   ```sh
   python3 Linux/native-updates/make-kit.py --publish /path/to/verified/avalonia-publish \
     --version 1.0.0 --build 221 --arch arm64 \
     --key /path/to/release-public.pem --output /path/to/dist
   ```
4. Initial users extract the `-install-kit.tar.gz` after checking its SHA-256 through the normal release channel and run `./install`. Python 3 and OpenSSL 3 are needed for automatic updates. The installer adds an application-menu entry without replacing any existing launcher. Use `~/.local/opt/medcore-native/launch` as the permanent desktop entry Exec target. The original portable `./MedCore` binary is not an automatic-update entry point.
5. Upload/verify native payload(s) first at their exact `/downloads/…` paths. Only then publish `/downloads/linux-native-update.json` on `https://getmedcore.com` atomically, no cross-host or redirect traffic. The envelope contains base64 of the manifest's exact bytes and base64 of the offline Ed25519 signature. Signed manifest schema: `{"schema":1,"channel":"linux-native","architectures":{"arm64":{"build":221,"bytes":123,"sha256":"...","path":"/downloads/MedCore-1.0.0-221-linux-arm64.tar.gz"},"x64":{...}}}`. Keep the release key separate from question bank signing. If it must rotate, distribute a new trusted installer through the authenticated channel.
6. Never publish fixture keys, an incomplete package, or a current-build rollback through the automatic feed. An installation must refresh via a later build to release a repair. Review `last-result` under the application install folder for diagnostic details.

Validation: `cd Linux/native-updates && python3 -m unittest -v` with OpenSSL 3. Tests use a transient local test key and do not access production.
