import Foundation
import VidindirDomain

enum LocalAssetVerifier {
    static func verify(_ url: URL) throws -> VerifiedLocalAsset {
        guard url.isFileURL,
              NSString(string: url.path).isAbsolutePath,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              let bookmark = DownloadRequestSnapshot.bookmark(for: url),
              !bookmark.isEmpty else {
            throw LocalAssetVerificationError.missingOutputFile
        }
        return try VerifiedLocalAsset(
            fileBookmark: bookmark,
            absolutePath: url.standardizedFileURL.path,
            fileSizeBytes: Int64(size),
            contentType: nil,
            container: url.pathExtension.lowercased(),
            verifiedAt: Date()
        )
    }

    static func existingFileURL(for asset: LocalAsset) -> URL? {
        guard asset.status == .available else { return nil }

        var candidates: [URL] = []
        if let bookmark = asset.fileBookmark {
            var stale = false
            if let scoped = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutMounting, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                candidates.append(scoped)
            } else {
                stale = false
                if let unscoped = try? URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withoutMounting, .withoutUI],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                ) {
                    candidates.append(unscoped)
                }
            }
        }
        if NSString(string: asset.lastKnownPath).isAbsolutePath {
            candidates.append(URL(fileURLWithPath: asset.lastKnownPath))
        }

        return candidates.first { isPresent($0, expectedSize: asset.fileSizeBytes) }?.standardizedFileURL
    }

    static func isPresent(_ url: URL, expectedSize: Int64? = nil) -> Bool {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0 else { return false }
        if let expectedSize, expectedSize > 0, expectedSize != Int64(size) { return false }
        var relationship = FileManager.URLRelationship.other
        try? FileManager.default.getRelationship(&relationship, of: .trashDirectory,
                                                 in: .userDomainMask, toItemAt: url)
        return relationship != .contains
    }
}

enum LocalAssetVerificationError: LocalizedError, Equatable {
    case missingOutputFile

    var errorDescription: String? {
        "The downloaded file could not be verified on this Mac."
    }
}
