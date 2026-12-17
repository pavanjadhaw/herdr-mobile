# Handoff: herdr-mobile, 2026-12-17

## State
- `main` on `pavanjadhaw/herdr-mobile` has PR #16 (status words + quieter session screen) and PR #17 (work block restored). Both merged.
- The S23 runs a debug build of that main (app id `dev.herdrmobile.herdr_mobile`).
- Full suite passed on #16 (8,646 tests). #17 only reverts `app/lib/ui/features/work/work_views.dart` to its pre-#16 version (analyze clean).

## What changed in #16
- Status squares (`StatusGlyph`, `LiveDot`) are gone everywhere. Status is a word now: `StatusWord` in `app/lib/ui/core/glyphs.dart` (`needs you` loud, `failed` red, the rest quiet).
- Session bar second line: `working · agent · machine · folder` (`session_bar.dart` `_StateLine`; pane bar has the same in `pane_bar.dart`).
- Under the bar only a subagent that needs you or failed (`SubagentsChip(attentionOnly: true)`). Running subagents, background work and "Made" are rows in the ⋯ sheet.
- Background strip above the composer is hidden while the turn runs and nothing waits.
- A failed command in the session overview shows `failed · exit N` under the command.
- Markdown task items render as `[ ]` / `[x]` mono text.
- Docs (`docs/DESIGN.md` rule 4, `ENGINEERING.md`, `screens/markdown.md`) and skills (`.agents/skills/herdr-*`) updated to "status is a word".

## Owner feedback this session
- This is a personal experimentation repo: move fast. Make the change, merge, install on the phone, show a screenshot. Don't block on the full suite or doc polish.
- The owner liked the old work block with the progress ruler, count and phase. Don't cut it again.
- PRs go to `pavanjadhaw/herdr-mobile`, never upstream `tuan3w`. Pass `-R pavanjadhaw/herdr-mobile` to `gh`, because the clone has an `upstream` remote.

## How to ship to the phone
```bash
cd app
PATH=~/opt/flutter/bin:~/opt/jdk/bin:$PATH ANDROID_HOME=~/opt/android-sdk JAVA_HOME=~/opt/jdk \
  flutter build apk --debug --target-platform android-arm64
~/opt/android-sdk/platform-tools/adb connect 192.168.1.21:36427
~/opt/android-sdk/platform-tools/adb -s 192.168.1.21:36427 install -r build/app/outputs/flutter-apk/app-debug.apk
```
Never `flutter run`: it can uninstall the app and wipe the saved machines.
`tool/check.sh` needs `HERDR_FLUTTER_BIN=~/opt/flutter/bin` on this machine (its finder doesn't look in `~/opt`).

## Open
- Not screenshotted yet: a busy session screen on the new build (e.g. "Pebble Android parity" on rei), to see the bar and the restored work block together.
- Waiting on the owner: canvas decisions (board grouped by machine, the asked state, a bottom bar).
