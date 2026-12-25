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

- `ZipIt/ContentView.swift` — main screen, pickers, result card, history
- `ZipIt/Zipper.swift` — zip engine: staging folder +
  `NSFileCoordinator` `.forUploading` (iOS zips it; no third-party code).
  Shared by app and extension.
- `ZipIt/History.swift` — finished zips in `Documents/Zips`, rename/delete
- `ZipIt/FlexButton.swift` — bank accent (scramble label, glow border)
- `ZipItShare/ShareViewController.swift` — share extension
- `project.yml` — XcodeGen spec (project is generated, never committed)
- `codemagic.yaml` — Codemagic workflow `ios-ipa`: unsigned IPA for
  Feather signing. Icon is generated in CI by `Tools/make-icon.swift`
  (no binary in repo; sizes fixed with `sips` — NSImage renders at 2x,
  that bit us once, do not regress it)

## Tickets (live, in-repo)

`tickets/TICKETS.md` and `tickets/PIPELINE-LOG.md` are the real-time
ticket board — Kai's order (2026-12-24) so you see work as it lands.
Read them first, update them as you work, secrets never go in tickets.

## Known seams and soft spots (audit these first)

1. **Share extension has no App Group** (removable hack): extension zips
   live in temp, never reach main-app history. App Store version needs
   the group + shared container.
2. Extension attachment loading takes `registeredTypeIdentifiers.first`
   and `loadFileRepresentation` — untested against every source app
   (Photos, Files, Safari downloads, voice memos). Harden it.
3. Zip of a folder: staging copy + coordinator zip — verify the archive
   structure opens clean in Files and on desktop, nested folders included.
4. Large files: everything is copied to staging before zipping (2x disk).
   Memory/disk behavior on a multi-GB video is unproven.
5. Photos picker loads full `Data` into memory per item (50 max).
   A 4K video batch could spike. Consider file-representation loading.
6. No unzip, no password zips, no compression-level control — deferred
   on purpose, but your call if you want them; password zip needs real
   crypto (AES zip), not a toy.
7. Error paths are one alert. Extension failure just cancels after 1.2s.
8. Accessibility: Dynamic Type, VoiceOver labels on icon-only history
   buttons, reduced-motion for the scramble/glow. Unaudited.
9. App icon is generated gradient + zipper teeth. Judge it; replace if
   it reads cheap on a home screen.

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
