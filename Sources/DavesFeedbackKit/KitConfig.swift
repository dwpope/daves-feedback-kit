import Foundation

public enum KitConfig {
    /// Where Dave's Feedback lives. A debug build can point elsewhere with the launch argument `-dfService <url>`.
    public static var serviceURL: URL {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let at = arguments.firstIndex(of: "-dfService"), arguments.indices.contains(at + 1),
           let url = URL(string: arguments[at + 1]), url.scheme != nil {
            return url
        }
        #endif
        return URL(string: "https://daves-feedback.quantaware.workers.dev")!
    }

    /// Where the guest gets the test builds (the public TestFlight link). Filled in by the app that uses the kit.
    nonisolated(unsafe) public static var davesFeedbackTestFlight: URL? = nil
}
