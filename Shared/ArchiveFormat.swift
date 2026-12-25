import Foundation

/// Every format Zip It can create.
enum ArchiveFormat: String, CaseIterable, Identifiable, Sendable {
    case zip, tarGz, tarXz, tar, appleArchive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .zip: return "ZIP"
        case .tarGz: return "TAR.GZ"
        case .tarXz: return "TAR.XZ"
        case .tar: return "TAR"
        case .appleArchive: return "Apple Archive"
        }
    }

    var detail: String {
        switch self {
        case .zip: return "Opens everywhere."
        case .tarGz: return "Common on Linux and servers."
        case .tarXz: return "Smallest files, slower to make."
        case .tar: return "Bundles without compressing."
        case .appleArchive: return "Fast, for Apple devices."
        }
    }

    var fileExtension: String {
        switch self {
        case .zip: return "zip"
        case .tarGz: return "tar.gz"
        case .tarXz: return "tar.xz"
        case .tar: return "tar"
        case .appleArchive: return "aar"
        }
    }

    /// Whether this platform build has the encoder.
    var isSupported: Bool {
        switch self {
        case .zip:
            #if canImport(Darwin)
            return true
            #else
            return false // NSFileCoordinator zipping is Apple only (core tests run on Linux)
            #endif
        case .tarGz, .tar:
            return true
        case .tarXz:
            #if canImport(Compression)
            return true
            #else
            return false
            #endif
        case .appleArchive:
            #if canImport(AppleArchive)
            return true
            #else
            return false
            #endif
        }
    }

    /// The xz encoder needs about 100 MB and iOS kills extensions around
    /// 120 MB, so the share extension does not offer TAR.XZ.
    static func available(inExtension: Bool) -> [ArchiveFormat] {
        allCases.filter { $0.isSupported && !(inExtension && $0 == .tarXz) }
    }
}
