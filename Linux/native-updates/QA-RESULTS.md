# Native Linux updater QA

- Target: Ubuntu Desktop AArch64, active GNOME/Xwayland session; Python 3.14.4, OpenSSL 3.5.5.
- Ran 6 Linux updater tests: ARM64 and x64 fixture install, bad signature/digest/ELF archive and forbidden tar entries, pinned-key integrity, ignored rollback, offline fallback, and recovery after interruption before activation. All 6 passed.
- Actual GUI test: a separate launcher and XDG profile started the real native B220 application through `gio launch`; the app’s X11 window PID matched the B220 install path. The same launcher then staged the B220 binary repackaged as simulated B221 with a transient Ed25519 fixture key. The QA copy substituted local file transport only. On closing and relaunching, X11 window PID matched the new B221 directory, the B220 executable remained available, and the isolated profile sentinel remained intact.
- The QA upload never touched the public site and did not use a production key. It is not evidence of an HTTPS production update, live user's migration, a distinct B221 app build, or native GUI on x64/other distributions.
- For reproduction on Ubuntu ARM64 with an active Xwayland session: run `bash test-ubuntu-desktop.sh /path/to/MedCore-1.0.0-220-linux-arm64.tar.gz` from any directory. It uses a transient profile and does not replace your existing application.
