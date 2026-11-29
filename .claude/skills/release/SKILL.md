---
name: release
description: Cut a grove release with scripts/release.sh - dry run first, show the result, then the real run only on the user's go-ahead.
disable-model-invocation: true
argument-hint: <version, e.g. 0.2.0>
---

# Release grove $ARGUMENTS

`scripts/release.sh` is the only way to release (README "Releasing"). It tests,
writes the version into `wails.json`, builds and checks the DMG, then commits,
tags and pushes `main` with the tag. The tag publishes the GitHub Release and
the Homebrew cask, and a release can't be taken back.

1. **Preflight.** No version given: show the last tag (`git describe --tags
   --abbrev=0`) and the commits since, suggest the next semver (any `feat:` bumps
   the minor), and stop for the user to choose. Then check you're on `main`, it's
   clean, and it matches `origin/main` (`git fetch` first). If any check fails,
   say which and stop. Don't fix it yourself.
2. **Release notes.** Summarise the commits since the last tag as user-facing
   changes, grouped by Features / Fixes. Leave out `chore:`/`ci:`. Show them. They
   are for the user to paste into the GitHub Release.
3. **Dry run.** `scripts/release.sh --dry-run $ARGUMENTS`. Report the result. On
   failure, show the failing output and stop.
4. **Ask.** "Dry run passed for vX. Publish? This pushes main and the tag and
   updates Homebrew." Wait for an explicit yes.
5. **Release.** `scripts/release.sh $ARGUMENTS`. Then watch the Release workflow
   (`gh run list --workflow release.yml -L 1`, `gh run view <id>`) until it
   finishes, and report the Release URL or the failing job. A failed Homebrew job
   can be re-run on its own once the tap token is fixed.

Never edit `wails.json`, create tags or push by hand. If the script tells you to
drop a local commit or tag after a failure, pass that on to the user and don't
run it.
