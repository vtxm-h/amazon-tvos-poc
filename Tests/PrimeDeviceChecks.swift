import Foundation

@main
struct PrimeDeviceChecks {
    static func main() async {
        do {
            try await PrimeDeviceAuthenticationChecks.run()
            try await PrimeDeviceLibraryChecks.run()
            try await PrimeDeviceClientChecks.run()
        } catch {
            // These checks use synthetic fixtures exclusively, never live account data.
            print("FAIL native Prime device checks: \(error)")
            exit(1)
        }
    }
}
