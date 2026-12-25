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
