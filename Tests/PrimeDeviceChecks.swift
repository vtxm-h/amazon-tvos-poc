import Foundation

@main
struct PrimeDeviceChecks {
    static func main() async {
        let timeout = Task.detached {
            do { try await Task.sleep(nanoseconds: 60_000_000_000) }
            catch { return }
            progress("FAIL native Prime device checks: timed out after 60 seconds")
            exit(1)
        }
        defer { timeout.cancel() }
        do {
            progress("RUN native Prime authentication fixtures")
            try await PrimeDeviceAuthenticationChecks.run()
            progress("RUN native Prime library fixtures")
            try await PrimeDeviceLibraryChecks.run()
            progress("RUN native Prime client lifecycle fixtures")
            try await PrimeDeviceClientChecks.run()
            progress("RUN native Prime detail fixtures")
            try await PrimeDeviceDetailsChecks.run()
            progress("RUN native Prime playback resource fixtures")
            try await PrimeDevicePlaybackChecks.run()
            progress("RUN local synopsis language checks")
            try LibrarySynopsisChecks.run()
        } catch {
            // These checks use synthetic fixtures exclusively, never live account data.
            print("FAIL native Prime device checks: \(error)")
            exit(1)
        }
    }

    private static func progress(_ line: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
    }
}
