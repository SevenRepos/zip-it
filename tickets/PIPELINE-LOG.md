# Zip It v2 pipeline log
- 2026-12-24 Phase 0 GRILL: personal utility now, App Store eventually (Kai). Hacky allowed, every hack behind a removable seam (Kai). Accent level: bank cool shit, make it flex (Kai). Headline feature: share extension (Astro rec, unvetoed).
- Design sourcing: base Apple iOS 27 kit via SwiftUI system components; accents from bank: amazing-button-component (EncryptButton scramble+glow) for main button, animated-file-upload state choreography for result card; icons SF Symbols.
- Phase 1 SPEC: v2 = share extension, rename before share, zip history, real icon, flex button. Unzip/password deferred.
- Phase 3 DESIGN gate: sources named above; one primary action per view; glass surfaces native.
- 2026-12-24 v1.1 IPA delivered; Kai phone test found picker cannot select .ipa/.dylib/.cs. Ticket written, fix applied locally, push/build HELD per Kai: Codemagic minutes limited, batch until adequate.
- 2026-12-25 v1.2 (build 3) written: Shared/ core, unzip, five formats, share extension UI. Core tests pass on Linux (30). Reviewed; Codemagic build 6b2dbebf77cce9893910fbf3 green on b2cd87d (first Xcode compile). Phone gate still open. Codemagic remains manual only.
- 2026-12-25 v1.2.1 (build 4): picker Open did nothing on phone, switched to a copy-mode picker (likely cause, unproven). Unzip folder now always named after the archive. Core tests on Linux only; not built, not phone verified.
- 2026-12-25 v1.2.1 (4) Codemagic build 6b2dc13fd0ec76d4522ef26c green on 7441c12, IPA sent to Kai. Phone gate: does Open work in Zip and Unzip, and can a folder be picked.
