# Zip It

One-button iPhone zipper and unzipper. Native SwiftUI system components only,
so on iOS 26/27 it wears the real Apple Liquid Glass UI from the iOS 27 UI kit
(Sketch: https://www.sketch.com/s/04c24d8b-38fb-4afb-8836-36617e022f02).

## What it does (1.2)

- **Zip**: pick files, folders, photos or videos and make a ZIP, TAR.GZ,
  TAR.XZ, TAR or Apple Archive. The share sheet opens when it is done, or
  Save to Files.
- **Unzip**: pick zip, tar, tar.gz, tar.xz, gz, xz or aar archives (detected
  by content, so .ipa, .jar and .docx open too). Password protected, RAR, 7z
  and bzip2 files get a clear message.
- **From other apps**: share anything to Zip It to zip or unzip it, or use
  "Open in Zip It" on an archive.
- Home Screen quick actions, history, rename, results visible in Files.

Offline, no accounts, no third party code.

## Build and test

Codemagic workflow `ios-ipa` (manual start) produces an unsigned `ZipIt.ipa`
for Feather signing.

Core tests (macOS or Linux, not part of the iOS build):

```
swift test --package-path Tests/CoreTests
```
