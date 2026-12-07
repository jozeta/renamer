/// The app's version. `VERSION` in the repo root is the source; a test keeps this in step with it,
/// and `scripts/build-app.sh` writes the same file into the bundle's Info.plist.
enum AppVersion {
    static let current = "0.2.1"
}
