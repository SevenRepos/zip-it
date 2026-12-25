# Zip It — Claude audit packet

You are auditing and improving **Zip It**, Kai's one-button iPhone zipper.
Kai's order (2026-12-24): audit it and make changes as you please.
Astro referees and merges; Kai's phone is the final gate.

## What it is

Native SwiftUI iOS app (iOS 26+, runs on Kai's iOS 27.3 beta). One button:
pick files/folders/photos/videos, it zips automatically, native share sheet
pops, or Save to Files. v1.1 adds a share extension (zip from any app's
share sheet), rename-before-share, zip history, a flex main button, and a
generated app icon.

Personal utility now, App Store product eventually. **Hacky is allowed now,
but every hack must live behind a removable seam** — isolated, flagged in
code, deletable on App Store day without archaeology. That is Kai's law
for this app; hold it in everything you add.

## Design sourcing (house law, do not break)

1. **Apple iOS/iPadOS 27 UI kit is the default base**
   (Sketch: https://www.sketch.com/s/04c24d8b-38fb-4afb-8836-36617e022f02).
   The kit is mockups, not code: native build = SwiftUI system components
   only. Never hand-draw a fake Apple component when a system one exists.
2. **Kai's asset bank supplies accents and personality** (266 components,
   orbs, shaders, buttons). Current accent: the bank's EncryptButton
   pattern (scramble label + gradient glow + traveling border) rebuilt
   native in `ZipIt/FlexButton.swift`. New accents should name their bank
   source in a code comment.
3. **Icons: SF Symbols first**, banked packs for brand marks. No emoji in
   the app face. No em dashes in the app face.
4. One primary action per view; main brand color on the single next
   action only; no duplicate elements in one view.

## Architecture map

- `Shared/` core, compiled into app and extension, no UI (also built and
  tested on Linux):
  - `ArchiveFormat.swift` zip, tar.gz, tar.xz, tar, aar (no tar.xz in the
    extension: xz encoder memory)
  - `Zipper.swift` staging + pack. zip = `NSFileCoordinator` `.forUploading`
  - `Unzipper.swift` detect by magic bytes, extract, result layout
  - `ZipReader.swift`, `Tar.swift`, `Codecs.swift` (zlib gzip/deflate,
    Compression xz), `AppleArchiveCodec.swift`
  - `Extraction.swift` the only path from archive entries to disk (safety)
  - `Naming.swift` names, collisions, rename; `FileSupport.swift` streaming
    I/O, free space, temp sweep; `ArchiveError.swift` user messages
- `SharedUI/` `FlexButton.swift` (bank accent), `SystemSheets.swift`
- `ZipIt/` `ContentView.swift`, `AppModel.swift` (all main screen logic),
  `History.swift` (`Documents/Zips`, `Documents/Unzipped`),
  `PickedMedia.swift` (file based photo loading), `QuickActions.swift`,
  `FilePicker.swift` (copy-mode picker seam)
- `ZipItShare/` `ShareViewController.swift` (host, App Group hack seam),
  `ShareModel.swift`, `ShareRootView.swift`, `AttachmentLoader.swift`
- Unzip layout (owner's rule): the result folder always carries the
  archive's base name; only a single top folder of that same name is used
  directly. Collisions get -2.
- `Tests/CoreTests/` Swift package for `Shared/` only, ignored by the iOS
  build: `swift test --package-path Tests/CoreTests` (Linux needs
  zlib1g-dev, liblzma-dev, zip, python3)
- `project.yml` XcodeGen spec (project is generated, never committed)
- `codemagic.yaml` workflow `ios-ipa`, manual only: unsigned IPA for
  Feather signing. Icon is generated in CI by `Tools/make-icon.swift`
  (no binary in repo; sizes fixed with `sips`, NSImage renders at 2x,
  that bit us once, do not regress it)

## Tickets (live, in-repo)

`tickets/TICKETS.md` and `tickets/PIPELINE-LOG.md` are the real-time
ticket board — Kai's order (2026-12-24) so you see work as it lands.
Read them first, update them as you work, secrets never go in tickets.

## Known seams and soft spots

Open:

1. **Share extension has no App Group** (removable hack): extension results
   live in temp, never reach main-app history. App Store version needs the
   group + shared container.
   `ZipIt/FilePicker.swift` (removable hack): copy-mode document picker,
   because open in place likely fails in a Feather re-signed app (cause not
   proven). App Store day: back to `.fileImporter`, no temp copy. Copies are
   deleted after each job and swept after a day.
2. `AttachmentLoader` is untested against real source apps (Photos, Files,
   Safari, voice memos). Needs the phone.
3. ZIP creation and Apple Archive (both directions) use Apple APIs that do
   not exist off device: untested. tar, tar.gz, tar.xz and all zip reading
   are tested on Linux (tar.xz through a liblzma stand-in).
4. App icon unchanged and not yet judged.
5. Accessibility is implemented (labels, 44pt, Reduce Motion, announcements)
   but not checked with VoiceOver or large Dynamic Type on a phone.
6. No password protected archives (needs real AES crypto) and no
   compression level control.
7. Apple Archive extraction checks free space only up front.
8. App Store day: privacy manifest for the disk space and file timestamp
   "required reason" APIs.
9. Apple Archive's extractor can create symlinks while extracting; they are
   removed only afterwards. A hostile .aar that writes through such a link is
   contained only by the app sandbox. Unverified.
10. Codemagic icon steps still have `|| true`: a failed icon render would not
   fail the build. Not removed without a CI log to prove it is safe.

Closed in 1.2: folder double nesting, staging cleanup, photo memory spikes,
silent photo load failures, unzip, one-alert error paths.

## Rules of engagement

- Change what you please: refactor, harden, add features, restyle within
  the design sourcing law above. Small, reviewable commits or one PR.
- Do not change the bundle ID (`com.sevenlabs.zipit`) or deployment
  target without flagging it loudly — Feather signing and Kai's install
  depend on continuity.
- Do not submit anything to App Store Connect. Do not add analytics,
  accounts, or network calls. The app is offline by design.
- No third-party dependencies without a named reason Kai would accept;
  native-first is the whole point.
- Build proof: Codemagic `ios-ipa` must go green, or say plainly what
  you could not verify. Never claim phone-verified; Kai's hands are
  the gate.
- Report format: what you changed, what you deliberately did not,
  known risks left, and the exact build/commit to test.

## Build

```
brew install xcodegen
swift Tools/make-icon.swift /tmp/AppIcon-raw.png
ICONDIR=ZipIt/Assets.xcassets/AppIcon.appiconset
sips -z 1024 1024 /tmp/AppIcon-raw.png --out $ICONDIR/AppIcon-1024.png
sips -z 180 180 /tmp/AppIcon-raw.png --out $ICONDIR/AppIcon-180.png
sips -z 120 120 /tmp/AppIcon-raw.png --out $ICONDIR/AppIcon-120.png
xcodegen generate
xcodebuild -project ZipIt.xcodeproj -scheme ZipIt -sdk iphoneos \
  -configuration Release CODE_SIGNING_ALLOWED=NO build
```

Repo: https://github.com/SevenRepos/zip-it
