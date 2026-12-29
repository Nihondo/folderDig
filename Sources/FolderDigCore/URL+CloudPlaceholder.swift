// MARK: - URL+CloudPlaceholder.swift

import Darwin
import Foundation

extension URL {
    /// `true` for a cloud file whose contents are not on this Mac. Reading it would download it.
    var isCloudPlaceholder: Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }
}
