import AppKit
import CryptoKit
import Foundation

/// In-app updates from GitHub Releases.
///
/// Each release carries `VoxelPulse.zip` and `VoxelPulse.zip.sig` (an Ed25519
/// signature of the zip). The app only installs a zip whose signature matches
/// the public key built into it (`VPUpdatePublicKey` in Info.plist), so nobody
/// but the holder of the private key can push code to it.
@MainActor
final class Updater {
    struct Release {
        let version: String
        let notes: String
        let zipURL: URL
        let signatureURL: URL
        let page: URL?
    }

    static let shared = Updater()

    private(set) var available: Release?
    private(set) var status = ""
    private(set) var busy = false
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: ["autoUpdateCheck": true])
    }

    // MARK: Configuration (filled in by build.sh)

    var repo: String {
        (Bundle.main.object(forInfoDictionaryKey: "VPUpdateRepo") as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
    }
    private var publicKey: String {
        (Bundle.main.object(forInfoDictionaryKey: "VPUpdatePublicKey") as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
    }
    var isConfigured: Bool { repo.contains("/") && !publicKey.isEmpty }
    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var autoCheck: Bool {
        get { defaults.bool(forKey: "autoUpdateCheck") }
        set { defaults.set(newValue, forKey: "autoUpdateCheck"); scheduleChecks() }
    }

    // MARK: Checking

    /// Checks shortly after launch, then every 6 hours.
    func scheduleChecks() {
        timer?.invalidate()
        timer = nil
        guard autoCheck, isConfigured else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.autoCheck else { return }
            Task { await self.check(userInitiated: false) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.check(userInitiated: false) }
            }
        }
    }

    func check(userInitiated: Bool) async {
        guard isConfigured else {
            if userInitiated {
                alert("Updates aren't set up in this build",
                      "Add your GitHub repository and update key to release.config, then rebuild. See the README.")
            }
            return
        }
        guard !busy else { return }
        busy = true
        status = "Checking for updates…"
        defer { busy = false }

        do {
            let release = try await fetchLatest()
            if Self.isNewer(release.version, than: currentVersion) {
                available = release
                status = "Version \(release.version) is available"
                // Ask once per version for automatic checks; always when asked.
                let key = "notifiedVersion"
                if userInitiated || defaults.string(forKey: key) != release.version {
                    defaults.set(release.version, forKey: key)
                    offer(release)
                }
            } else {
                available = nil
                status = "VoxelPulse is up to date (\(currentVersion))"
                if userInitiated { alert("You're up to date", "VoxelPulse \(currentVersion) is the latest version.") }
            }
        } catch {
            status = "Couldn't check for updates"
            if userInitiated { alert("Couldn't check for updates", error.localizedDescription) }
        }
    }

    private func fetchLatest() async throws -> Release {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("VoxelPulse-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw CaptureError(code == 404 ? "No release has been published yet." : "GitHub answered with status \(code).")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let assets = obj["assets"] as? [[String: Any]] else {
            throw CaptureError("The release information couldn't be read.")
        }
        func asset(_ name: String) -> URL? {
            assets.first { ($0["name"] as? String) == name }
                .flatMap { $0["browser_download_url"] as? String }
                .flatMap(URL.init(string:))
        }
        guard let zip = asset("VoxelPulse.zip"), let sig = asset("VoxelPulse.zip.sig") else {
            throw CaptureError("The latest release is missing VoxelPulse.zip or its signature.")
        }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: version, notes: obj["body"] as? String ?? "",
                       zipURL: zip, signatureURL: sig,
                       page: (obj["html_url"] as? String).flatMap(URL.init(string:)))
    }

    /// "1.10.0" > "1.9.2"
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: Installing

    func offer(_ r: Release) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "VoxelPulse \(r.version) is available"
        var notes = r.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes.count > 700 { notes = String(notes.prefix(700)) + "…" }
        a.informativeText = "You have \(currentVersion).\n\n" + (notes.isEmpty ? "" : notes)
        a.addButton(withTitle: "Install and Relaunch")
        a.addButton(withTitle: "Later")
        if r.page != nil { a.addButton(withTitle: "Release Notes") }
        switch a.runModal() {
        case .alertFirstButtonReturn:
            Task { await install(r) }
        case .alertThirdButtonReturn:
            if let page = r.page { NSWorkspace.shared.open(page) }
        default:
            break
        }
    }

    func install(_ r: Release) async {
        guard !busy else { return }
        busy = true
        status = "Downloading \(r.version)…"
        defer { busy = false }
        do {
            let (zipData, _) = try await URLSession.shared.data(from: r.zipURL)
            let (sigData, _) = try await URLSession.shared.data(from: r.signatureURL)

            // 1. Signature check.
            guard let keyData = Data(base64Encoded: publicKey),
                  let sigText = String(data: sigData, encoding: .utf8),
                  let signature = Data(base64Encoded: sigText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw CaptureError("The update's signature is malformed.")
            }
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
            guard key.isValidSignature(signature, for: zipData) else {
                throw CaptureError("The update's signature doesn't match. It was not installed.")
            }

            // 2. Unpack next to the running app (same volume, so the swap is atomic).
            status = "Installing \(r.version)…"
            let current = Bundle.main.bundleURL
            let fm = FileManager.default
            let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                  appropriateFor: current, create: true)
            let zipFile = work.appendingPathComponent("VoxelPulse.zip")
            try zipData.write(to: zipFile)
            let unpacked = work.appendingPathComponent("unpacked")
            try run("/usr/bin/ditto", ["-x", "-k", zipFile.path, unpacked.path])
            guard let newApp = try fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else {
                throw CaptureError("The download didn't contain the app.")
            }
            guard Bundle(url: newApp)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw CaptureError("The download is a different app. It was not installed.")
            }
            try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

            // 3. Swap the bundles, then relaunch once this process has quit.
            _ = try fm.replaceItemAt(current, withItemAt: newApp)
            try? fm.removeItem(at: work)
            let pid = ProcessInfo.processInfo.processIdentifier
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$1\"",
                                  "sh", current.path]
            try relaunch.run()
            NSApp.terminate(nil)
        } catch {
            status = "Update failed"
            alert("Couldn't install the update", error.localizedDescription)
        }
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw CaptureError("\(URL(fileURLWithPath: tool).lastPathComponent) failed (\(p.terminationStatus))")
        }
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
