import Foundation

/// Every failure the core can report, in words a person can act on.
enum ArchiveError: LocalizedError, Equatable {
    case nothingPicked
    case passwordProtected
    case unsupportedZipMethod(Int)
    case unsupportedFormat(String)
    case notAnArchive
    case emptyArchive
    case nothingSafe
    case corrupt(String)
    case truncated
    case notEnoughSpace
    case unavailable(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .nothingPicked:
            return "Nothing was picked."
        case .passwordProtected:
            return "This archive is password protected. Zip It cannot open protected archives yet."
        case .unsupportedZipMethod(let method):
            return "This zip uses a compression method (number \(method)) that Zip It cannot read."
        case .unsupportedFormat(let name):
            return "\(name) archives are not supported."
        case .notAnArchive:
            return "This file is not an archive Zip It recognizes."
        case .emptyArchive:
            return "This archive is empty."
        case .nothingSafe:
            return "This archive holds nothing that is safe to extract."
        case .corrupt(let detail):
            return "This archive is damaged (\(detail))."
        case .truncated:
            return "This archive is incomplete. It may not have finished downloading."
        case .notEnoughSpace:
            return "There is not enough free space on this device."
        case .unavailable(let what):
            return "\(what) is not available on this device."
        case .failed(let message):
            return message
        }
    }

    /// Turns low level "disk full" errors into the friendly one.
    static func wrap(_ error: Error) -> Error {
        if error is ArchiveError || error is CancellationError { return error }
        var current: NSError? = error as NSError
        var depth = 0
        while let ns = current, depth < 4 {
            if (ns.domain == NSCocoaErrorDomain && ns.code == 640) // fileWriteOutOfSpace
                || (ns.domain == NSPOSIXErrorDomain && ns.code == 28) { // ENOSPC
                return ArchiveError.notEnoughSpace
            }
            current = ns.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return error
    }
}
