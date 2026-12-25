# Zip It

One-button iPhone zipper. Native SwiftUI system components only, so on
iOS 26/27 it wears the real Apple Liquid Glass UI from the iOS 27 UI kit
(Sketch: https://www.sketch.com/s/04c24d8b-38fb-4afb-8836-36617e022f02).

Pick files, folders, photos or videos, it zips them with iOS's own
NSFileCoordinator zip, then opens the native share sheet. Save to Files
uses the native document picker.

Build: Codemagic workflow `ios-ipa` produces an unsigned `ZipIt.ipa`
for Feather signing.
