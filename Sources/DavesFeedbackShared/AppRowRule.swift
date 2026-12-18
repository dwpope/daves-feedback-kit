import Foundation

public enum AppRowState: Equatable, Sendable { case get, open, update, resting }

/// What the button on an app's row should say.
public func appRowState(installed: InstalledRecord?, latestAppBuild: String?, latestExpiresAt: Date?, now: Date) -> AppRowState {
    let expired = latestExpiresAt.map { $0 <= now } ?? false
    if expired {
        guard let installed else { return .resting }
        if let latestAppBuild {
            if compareBuilds(installed.appBuild, latestAppBuild) == .orderedSame { return .resting }
        } else {
            return .resting
        }
    }
    guard let installed else { return .get }
    guard let latestAppBuild else { return .open }
    return compareBuilds(installed.appBuild, latestAppBuild) == .orderedAscending ? .update : .open
}

/// Compares dotted builds part by part. Missing parts count as 0; parts that are not numbers compare as text.
func compareBuilds(_ a: String, _ b: String) -> ComparisonResult {
    let left = a.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    let right = b.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    for i in 0..<max(left.count, right.count) {
        let l = i < left.count ? left[i] : "0"
        let r = i < right.count ? right[i] : "0"
        if let x = Int(l), let y = Int(r) {
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        } else if l != r {
            return l < r ? .orderedAscending : .orderedDescending
        }
    }
    return .orderedSame
}
