import Foundation
import Testing
@testable import DavesFeedbackShared

struct AppRowRuleTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let future = Date(timeIntervalSince1970: 2_000_000)
    let past = Date(timeIntervalSince1970: 500_000)

    func record(_ build: String) -> InstalledRecord { InstalledRecord(appBuild: build, launchedAt: now) }

    @Test func noRecordMeansGet() {
        #expect(appRowState(installed: nil, latestAppBuild: "10", latestExpiresAt: future, now: now) == .get)
    }
    @Test func sameBuildMeansOpen() {
        #expect(appRowState(installed: record("10"), latestAppBuild: "10", latestExpiresAt: future, now: now) == .open)
    }
    @Test func olderBuildMeansUpdate() {
        #expect(appRowState(installed: record("8"), latestAppBuild: "10", latestExpiresAt: future, now: now) == .update)
    }
    @Test func buildsCompareAsNumbers() {
        #expect(appRowState(installed: record("9"), latestAppBuild: "10", latestExpiresAt: future, now: now) == .update)
        #expect(appRowState(installed: record("1.10"), latestAppBuild: "1.9", latestExpiresAt: future, now: now) == .open)
        #expect(appRowState(installed: record("2"), latestAppBuild: "2.0", latestExpiresAt: future, now: now) == .open)
    }
    @Test func expiredWithSameBuildIsResting() {
        #expect(appRowState(installed: record("10"), latestAppBuild: "10", latestExpiresAt: past, now: now) == .resting)
    }
    @Test func expiredWithNoRecordIsResting() {
        #expect(appRowState(installed: nil, latestAppBuild: "10", latestExpiresAt: past, now: now) == .resting)
    }
    @Test func expiredExactlyNowIsResting() {
        #expect(appRowState(installed: nil, latestAppBuild: "10", latestExpiresAt: now, now: now) == .resting)
    }
    @Test func expiredButOlderInstalledCanStillUpdate() {
        #expect(appRowState(installed: record("8"), latestAppBuild: "10", latestExpiresAt: past, now: now) == .update)
    }
    @Test func noLatestMeansOpenWhenInstalled() {
        #expect(appRowState(installed: record("3"), latestAppBuild: nil, latestExpiresAt: nil, now: now) == .open)
    }
}
