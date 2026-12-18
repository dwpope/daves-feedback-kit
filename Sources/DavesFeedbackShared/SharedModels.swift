import Foundation

/// What Dave's Feedback last said about an app: his note, his questions and the latest build.
public struct SharedCard: Codable, Equatable, Sendable {
    public var note: String
    public var asks: [String]
    public var updatedAt: String
    public var latestAppBuild: String?
    /// Callers fill this as `latest?.buildId ?? currentBuildId`, so comments have a build even with no releases.
    public var latestBuildId: String?
    public var siteId: String

    public init(note: String, asks: [String], updatedAt: String, latestAppBuild: String?, latestBuildId: String?, siteId: String) {
        self.note = note
        self.asks = asks
        self.updatedAt = updatedAt
        self.latestAppBuild = latestAppBuild
        self.latestBuildId = latestBuildId
        self.siteId = siteId
    }
}

/// The build of an app that was last opened on this phone.
public struct InstalledRecord: Codable, Equatable, Sendable {
    public var appBuild: String
    public var launchedAt: Date

    public init(appBuild: String, launchedAt: Date) {
        self.appBuild = appBuild
        self.launchedAt = launchedAt
    }
}
