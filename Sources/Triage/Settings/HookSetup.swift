import Foundation
import TriageCore

enum HookSetup {
    /// Adds hook events that came with a newer triage (or a newer Claude Code) to an existing connection.
    /// Once per triage version, so an entry you removed by hand isn't put back at every launch.
    static func updateIfNeeded(version: String, defaults: UserDefaults = .standard) {
        guard Bundle.main.bundleURL.pathExtension == "app", HookInstaller.isInstalled(),
              defaults.string(forKey: Pref.hooksCheckedVersion) != version else { return }
        defaults.set(version, forKey: Pref.hooksCheckedVersion)
        guard HookInstaller.needsUpdate() else { return }
        do { try installFromBundle(); TriageLog.write("hooks updated for \(version)") }
        catch { TriageLog.write("hook update failed: \(error.localizedDescription)") }
    }

    /// Copies the `triage-hook` helper next to the app to a stable location and adds triage's
    /// entries to ~/.claude/settings.json (other hooks are left alone; a backup is saved once).
    static func installFromBundle() throws {
        guard let exe = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("triage-hook"),
              FileManager.default.isExecutableFile(atPath: exe.path) else {
            throw NSError(domain: "triage", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "triage-hook helper not found next to the app executable"])
        }
        let helper = try HookInstaller.installHelper(from: exe)
        try HookInstaller.install(helper: helper)
    }
}
