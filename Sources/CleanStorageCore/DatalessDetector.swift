import Darwin
import Foundation

public protocol DatalessDetecting: Sendable {
    func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool
}

public struct SystemDatalessDetector: DatalessDetecting {
    public init() {}

    public func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool {
        if (bsdFlags & UInt32(SF_DATALESS)) != 0 {
            return true
        }
        if values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus == .notDownloaded {
            return true
        }
        return false
    }
}
