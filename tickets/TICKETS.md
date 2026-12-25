# Tickets v2
1. Share extension target (zip from any share sheet, present share sheet with result)
2. Rename + history in main app (Documents/Zips)
3. Flex main button (bank EncryptButton pattern, native)
4. App icon generated in CI (no binary in repo)
5. Push SevenRepos/zip-it, Codemagic build, IPA to Kai

## Ticket: picker must select EVERYTHING (Kai, 2026-12-24, screenshot proof)
- Bug: in Zip It's file picker, .ipa files (ZipIt v1.1 IPA.ipa, ZipIt IPA.ipa),
  .dylib execs, and dump.cs get no selection circle; Ascend-unsigned 2.ipa
  and .zip files select fine. allowedContentTypes [.item, .folder] does not
  cover every UTI iOS assigns.
- Kai's spec: "one setting should cover everything."
- Fix (applied locally, NOT pushed): allowedContentTypes =
  [.data, .item, .folder, .archive] — public.data is the base type every
  file conforms to; folder stays explicit. Verify on next build: ipa,
  dylib, deb, cs, zip, folder, photo, video all selectable.
- Codemagic gate (Kai): build minutes are limited. Do NOT push (push
  triggers a build) or start Codemagic until the fix batch is adequate —
  batch this with Claude's audit changes / next feature set, one build.

## v1.2 (written, Codemagic green, NOT phone verified)
- [x] Shared core: ZIP, TAR.GZ, TAR.XZ, TAR, Apple Archive; unzip with safety checks
- [x] Zip | Unzip switch, format menu, history for both, quick actions, Open in Zip It
- [x] Share extension accepts anything; zip or unzip; loader rewritten
- [x] Picker types fix carried into the single importer
- [x] Core tests on Linux (30 passing)
- [x] Codemagic build green: 6b2dbebf77cce9893910fbf3, commit b2cd87d
- [ ] Version label: that IPA reports 1.0 (1) because XcodeGen defaults won. Fixed in project.yml, shows from the next build.
- Phone gate:
  - [ ] picker selects ipa, dylib, deb, cs, zip, folder, photo, video
  - [ ] each format: make it, unzip it, open the ZIP in Files and on desktop
  - [ ] share to Zip It from Photos, Files, Safari (file and link), Voice Memos, Notes text
  - [ ] Open in Zip It from Files; both quick actions, app closed and open
  - [ ] large video batch from Photos; VoiceOver; Reduce Motion; large text
- Later: password archives, compression level, App Group, privacy manifest, icon review

## Ticket: picker Open does nothing, Zip and Unzip (phone, v1.2)
- Bug: files select fine in the picker, tapping Open does nothing.
- Likely cause (not proven): .fileImporter opens in place, which fails
  silently in a Feather re-signed app.
- Fix (v1.2.1 build 4): copy-mode UIDocumentPickerViewController
  (ZipIt/FilePicker.swift, removable seam). Empty result now shows an alert.
- [ ] NOT built by Xcode, NOT phone verified
  - [ ] Open works in Zip and Unzip mode, one file and several
  - [ ] a folder can still be picked in Zip mode (copy mode may behave differently)
  - [ ] share sheet appears after a very small zip

## Ticket: unzip to a folder with the archive's name (owner, v1.2.1)
- "Ascend-unsigned 2.ipa" gives "Ascend-unsigned 2/Payload/...". A single top
  folder of the same name is used directly. App and share extension, all formats.
- [x] Core tests (Linux)  [ ] phone check
