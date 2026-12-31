import Engine
import Foundation

/// Installs the virtual audio device the engine streams from: "Encore" in Sound settings.
enum DriverInstaller {
    private static let installed = "/Library/Audio/Plug-Ins/HAL/Encore.driver"
    /// Early builds shared this one with Blue Bloom, which left a second device in Sound settings
    private static let replaced = "/Library/Audio/Plug-Ins/HAL/BlueBloom.driver"
    private static var bundled: String { (Bundle.main.resourcePath ?? "") + "/Encore.driver" }

    /// There, and not older than the one in this app
    static var isInstalled: Bool { version(installed) >= max(1, version(bundled)) }

    private static func version(_ path: String) -> Int {
        // Read from the file: Bundle would keep answering with the version it saw first
        let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
        return (info?["CFBundleVersion"] as? String).flatMap(Int.init) ?? 0
    }

    enum Failure: Error { case cancelled, failed }

    /// Asks for an administrator password. Restarts the system's audio service, so sound drops out for a second.
    /// The copy is checked against the signature sealed into this app before it replaces anything, because the
    /// bundled file could have been swapped while the password was being typed
    static func install() async throws {
        guard let requirement = Bundle.main.object(forInfoDictionaryKey: "EncoreDriverRequirement") as? String,
              FileManager.default.fileExists(atPath: bundled) else { throw Failure.failed }
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        set -e
        src=\(quoted(bundled)); dst=\(quoted(installed)); dir=$(/usr/bin/dirname "$dst"); tmp="$dir/.encore-install.$$"
        trap '/bin/rm -rf "$tmp"' EXIT
        [ -d "$src" ] && [ ! -L "$src" ]
        [ -z "$(/usr/bin/find "$src" -type l)" ]
        /bin/mkdir -p "$dir"; /bin/mkdir "$tmp"; /bin/cp -R -X "$src" "$tmp/"
        /usr/bin/codesign --verify --strict -R \(quoted("=" + requirement)) "$tmp/Encore.driver"
        /usr/sbin/chown -R root:wheel "$tmp/Encore.driver"
        /bin/rm -rf "$dst"; /bin/mv "$tmp/Encore.driver" "$dst"
        /bin/rm -rf \(quoted(replaced))
        /usr/bin/killall coreaudiod 2>/dev/null || true
        """
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with prompt \"Encore needs to install its audio device once.\" with administrator privileges"
        let (status, message): (Int32, String) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", source]
                let errors = Pipe()
                process.standardError = errors
                process.standardOutput = FileHandle.nullDevice
                do { try process.run() } catch { return continuation.resume(returning: (-1, "\(error)")) }
                let data = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
        guard status != 0 else { return BBLogLine("Audio device installed") }
        BBLogLine("Audio device install failed: \(message)")
        throw message.contains("-128") ? Failure.cancelled : Failure.failed
    }
}
