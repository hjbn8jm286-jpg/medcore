# Mounted edition catalog acceptance (separate isolated build)

Final catalog-difficulty-stage changes copied into a separate disposable source. Full QA-only MedCore compiled (exit 0; 24.31 seconds) and runtime exited 0. Mounted the actual StudyView.questionColumn in a never-visible, nonactivated native window; explicit test bindings exercised the same catalog load and load-more paths. Existing main app, authentication, network tasks, keychain and ordinary settings were not invoked. Used only the separate public fixture with 15 registered packages and zero private data. No changes in the catalog stage or installed app.

- Native mounted state: anatomy sixth edition 1,293 unfiltered → 614 at level 1; single-choice first 50 then 100 unique, in the same prior-prefix order and all level 1.
- Anatomy level 5 gives one, exact public namespace E1CB0001-0000-4000-8000-000000000001 local :98.
- Switching to TCM reset the grade to all, showing 577; level 5 gives two.
- The native in-process accessibility tree showed the actual localized level-1 picker value after changing selected level. Counts and paging are exact bound state, not a visible-raster or actual mouse-input check. Actual desktop interaction, visible count and pagination control and paper UI remain untested.
- Do not package test-only-hooks.patch or harness in a release. The classic practice receipt describes the same scratch-bundle mechanism and isolation safeguards.
