import Foundation
import Darwin

struct ExtractionResult: Sendable {
    let folder: URL
    let fileCount: Int
}

enum ExtractionError: LocalizedError {
    case invalidArchive, encrypted, splitArchive, unsafeEntry, tooLarge, emptyArchive
    case archive(String), destinationUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidArchive: "Choose a valid standalone .rar file."
        case .encrypted: "This archive is password-protected. This version opens archives without passwords."
        case .splitArchive: "This archive is split across several volumes. This version opens single-volume archives."
        case .unsafeEntry: "The archive contains a link, an unsafe path, or a conflicting file name."
        case .tooLarge: "The archive exceeds the extraction limit of 20 GiB or 100,000 entries."
        case .emptyArchive: "The archive contains no files or folders."
        case .archive(let detail): "The archive could not be extracted. \(detail)"
        case .destinationUnavailable: "The chosen folder is unavailable. Choose another save location."
        }
    }
}

enum Extractor {
    private static let byteLimit: Int64 = 20 * 1_024 * 1_024 * 1_024
    private static let entryLimit = 100_000

    static func extract(archive source: URL, into destination: URL) throws -> ExtractionResult {
        let accessSource = source.startAccessingSecurityScopedResource()
        defer { if accessSource { source.stopAccessingSecurityScopedResource() } }
        let accessDestination = destination.startAccessingSecurityScopedResource()
        defer { if accessDestination { destination.stopAccessingSecurityScopedResource() } }

        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: scratch) }
        try Task.checkCancellation()

        let count = try coordinate(source, writing: false, scoped: accessSource) {
            try unpack($0, into: scratch)
        }
        let baseName = source.deletingPathExtension().lastPathComponent
        let name = baseName.isEmpty || baseName.hasPrefix(".") ? "Extracted files" : baseName

        try Task.checkCancellation()
        let folder = try coordinate(destination, writing: true, scoped: accessDestination) {
            try publish(scratch, name: name, in: $0)
        }
        return ExtractionResult(folder: folder, fileCount: count)
    }

    private static func coordinate<T>(_ url: URL, writing: Bool, scoped: Bool,
                                      operation: (URL) throws -> T) throws -> T {
        // Provider URLs from the picker carry a scope. App-local paths can be opened directly.
        guard scoped else { return try operation(url) }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        if writing {
            coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) {
                coordinatedURL in result = Result { try operation(coordinatedURL) }
            }
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) {
                coordinatedURL in result = Result { try operation(coordinatedURL) }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else {
            throw writing ? ExtractionError.destinationUnavailable : ExtractionError.invalidArchive
        }
        return try result.get()
    }

    static func unpack(_ source: URL, into root: URL) throws -> Int {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try checkArchiveHeader(Array(try input.read(upToCount: 128) ?? Data()))
        try input.seek(toOffset: 0)

        guard let archive = archive_read_new() else { throw ExtractionError.invalidArchive }
        defer { archive_read_free(archive) }
        try check(archive_read_support_format_rar(archive), on: archive)
        try check(archive_read_support_format_rar5(archive), on: archive)
        try check(archive_read_open_fd(archive, input.fileDescriptor, 64 * 1_024), on: archive)

        let files = FileManager.default
        var entryCount = 0
        var fileCount = 0
        var totalBytes: Int64 = 0
        var buffer = Data(count: 256 * 1_024)

        while true {
            try Task.checkCancellation()
            var entry: OpaquePointer?
            let status = archive_read_next_header(archive, &entry)
            if status == ARCHIVE_EOF { break }
            try check(status, on: archive)
            guard let entry else { throw ExtractionError.invalidArchive }

            entryCount += 1
            guard entryCount <= entryLimit else { throw ExtractionError.tooLarge }
            guard archive_entry_is_encrypted(entry) == 0 else { throw ExtractionError.encrypted }
            guard archive_entry_hardlink(entry) == nil, archive_entry_symlink(entry) == nil,
                  let pathname = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
                  let path = String(validatingCString: pathname)
            else { throw ExtractionError.unsafeEntry }

            let components = try pathComponents(path)
            let type = UInt32(archive_entry_filetype(entry))
            if components.isEmpty {
                guard type == UInt32(S_IFDIR) else { throw ExtractionError.unsafeEntry }
                continue
            }
            let output = components.reduce(root) { $0.appendingPathComponent(String($1)) }
            switch type {
            case UInt32(S_IFDIR):
                try files.createDirectory(at: output, withIntermediateDirectories: true)
            case UInt32(S_IFREG):
                let declaredSize = archive_entry_size(entry)
                guard declaredSize >= 0, declaredSize <= byteLimit - totalBytes else {
                    throw ExtractionError.tooLarge
                }
                try files.createDirectory(at: output.deletingLastPathComponent(),
                                          withIntermediateDirectories: true)
                let written = try writeFile(output, from: archive, buffer: &buffer, limit: byteLimit - totalBytes)
                guard written == declaredSize else { throw ExtractionError.invalidArchive }
                totalBytes += written
                fileCount += 1
            default:
                throw ExtractionError.unsafeEntry
            }
        }
        try check(archive_read_close(archive), on: archive)
        guard entryCount > 0, !(try files.contentsOfDirectory(atPath: root.path)).isEmpty else {
            throw ExtractionError.emptyArchive
        }
        return fileCount
    }

    private static func writeFile(_ url: URL, from archive: OpaquePointer,
                                  buffer: inout Data, limit: Int64) throws -> Int64 {
        let descriptor = url.withUnsafeFileSystemRepresentation {
            guard let path = $0 else { return Int32(-1) }
            return Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        }
        guard descriptor >= 0 else {
            if errno == EEXIST { throw ExtractionError.unsafeEntry }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var written: Int64 = 0
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes {
                archive_read_data(archive, $0.baseAddress, $0.count)
            }
            if count == 0 { break }
            if count < 0 { throw archiveError(archive) }
            guard Int64(count) <= limit - written else { throw ExtractionError.tooLarge }
            try output.write(contentsOf: buffer.prefix(count))
            written += Int64(count)
        }
        try output.close()
        return written
    }

    private static func pathComponents(_ path: String) throws -> [Substring] {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let parts = normalized.split(separator: "/").filter { $0 != "." }
        guard !normalized.hasPrefix("/"), !parts.contains(".."), parts.count <= 64,
              parts.first.map({ !$0.contains(":") }) ?? true
        else { throw ExtractionError.unsafeEntry }
        return parts
    }

    private static func publish(_ source: URL, name: String, in folder: URL) throws -> URL {
        let files = FileManager.default
        let staging = folder.appendingPathComponent(".rar-unpack-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: staging) }
        try Task.checkCancellation()
        try files.copyItem(at: source, to: staging)
        try Task.checkCancellation()

        // Stay within common file-system limits after adding a collision suffix.
        var shortName = ""
        for character in name {
            guard shortName.utf8.count + String(character).utf8.count <= 220 else { break }
            shortName.append(character)
        }
        if shortName.isEmpty { shortName = "Extracted files" }
        for index in 1...10_000 {
            let candidate = index == 1 ? shortName : "\(shortName) (\(index))"
            let target = folder.appendingPathComponent(candidate, isDirectory: true)
            if files.fileExists(atPath: target.path) { continue }
            do {
                try files.moveItem(at: staging, to: target)
                return target
            } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                error.code == NSFileWriteFileExistsError {
                continue
            }
        }
        throw ExtractionError.destinationUnavailable
    }

    private static func check(_ status: Int32, on archive: OpaquePointer) throws {
        if status != ARCHIVE_OK { throw archiveError(archive) }
    }

    private static func archiveError(_ archive: OpaquePointer) -> ExtractionError {
        let detail = archive_error_string(archive).map { String(cString: $0) } ?? "The file is invalid or unsupported."
        if detail.localizedCaseInsensitiveContains("encrypted") { return .encrypted }
        return .archive(detail)
    }

    private static func checkArchiveHeader(_ bytes: [UInt8]) throws {
        let legacy: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00]
        let modern: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00]
        if bytes.starts(with: legacy), bytes.count >= 14, bytes[9] == 0x73 {
            if bytes[10] & 0x01 != 0 { throw ExtractionError.splitArchive }
            if bytes[10] & 0x80 != 0 { throw ExtractionError.encrypted }
            return
        }
        guard bytes.starts(with: modern) else { throw ExtractionError.invalidArchive }
        var index = modern.count + 4  // Skip the first header's CRC32.
        _ = try readVariableInteger(bytes, at: &index)  // Header size.
        let type = try readVariableInteger(bytes, at: &index)
        if type == 4 { throw ExtractionError.encrypted }
        guard type == 1 else { throw ExtractionError.invalidArchive }
        let flags = try readVariableInteger(bytes, at: &index)
        if flags & 1 != 0 { _ = try readVariableInteger(bytes, at: &index) }
        if flags & 2 != 0 { _ = try readVariableInteger(bytes, at: &index) }
        let archiveFlags = try readVariableInteger(bytes, at: &index)
        if archiveFlags & 1 != 0 { throw ExtractionError.splitArchive }
    }

    private static func readVariableInteger(_ bytes: [UInt8], at index: inout Int) throws -> UInt64 {
        var result: UInt64 = 0
        for shift in stride(from: 0, to: 64, by: 7) {
            guard index < bytes.count else { break }
            let byte = bytes[index]
            index += 1
            guard shift != 63 || byte <= 1 else { break }
            result |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return result }
        }
        throw ExtractionError.invalidArchive
    }
}
