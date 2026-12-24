import Cocoa
import CryptoKit

// MARK: - GitHub Release Updater

final class Updater: NSObject {
    static let repo = "beerza991/NanoStats"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/\(repo)/releases")!
    static let autoCheckInterval: TimeInterval = 24 * 60 * 60

    struct ReleaseAsset: Decodable {
        let name: String
        let browserDownloadURL: String
        let size: Int64?
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
            case digest
        }
    }

    struct ReleaseInfo: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let htmlURL: String
        let draft: Bool?
        let prerelease: Bool?
        let assets: [ReleaseAsset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlURL = "html_url"
            case draft
            case prerelease
            case assets
        }

        var versionString: String {
            let trimmed = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("v") {
                return String(trimmed.dropFirst())
            }
            return trimmed
        }

        var preferredZipAsset: ReleaseAsset? {
            let zips = assets.filter { $0.name.lowercased().hasSuffix(".zip") }
            guard !zips.isEmpty else { return nil }
            #if arch(arm64)
            if let a = zips.first(where: { $0.name.lowercased().contains("arm64") }) { return a }
            #else
            if let a = zips.first(where: { $0.name.lowercased().contains("x86_64") || $0.name.lowercased().contains("intel") }) { return a }
            #endif
            if let u = zips.first(where: { $0.name.lowercased().contains("universal") }) { return u }
            if let n = zips.first(where: { $0.name.lowercased().contains("nanostats") }) { return n }
            return zips.first
        }
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(version: String)
        case updateAvailable(version: String, url: String)
        case downloading(version: String, progress: Double)
        case error(String)

        var statusText: String {
            switch self {
            case .idle:
                return "Ready to check for updates"
            case .checking:
                return "Checking GitHub Releases…"
            case .upToDate(let v):
                return "You're up to date (v\(v))"
            case .updateAvailable(let v, _):
                return "Update available: v\(v)"
            case .downloading(let v, let p):
                if p > 0 {
                    return String(format: "Downloading v%@ (%.0f%%)…", v, p * 100)
                }
                return "Downloading v\(v)…"
            case .error(let msg):
                return msg
            }
        }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    private let settings: Settings
    private let onBeforeRelaunch: () -> Void
    private var activeTask: URLSessionDataTask?
    private var downloadTask: URLSessionDownloadTask?
    private var downloadSession: URLSession?
    private var progressWindow: NSWindow?
    private var progressBar: NSProgressIndicator?
    private var progressLabel: NSTextField?
    private var downloadingRelease: ReleaseInfo?
    private var downloadingAsset: ReleaseAsset?

    var onStateChanged: ((State) -> Void)?
    private(set) var state: State = .idle {
        didSet { onStateChanged?(state) }
    }
    private(set) var latestRelease: ReleaseInfo?

    init(settings: Settings, onBeforeRelaunch: @escaping () -> Void) {
        self.settings = settings
        self.onBeforeRelaunch = onBeforeRelaunch
        super.init()
    }

    // MARK: Public API

    func checkOnLaunchIfNeeded() {
        guard settings.autoCheckUpdates else { return }
        let last = settings.lastUpdateCheck
        if last > 0 && Date().timeIntervalSince1970 - last < Self.autoCheckInterval {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            self?.checkForUpdates(interactive: false)
        }
    }

    func checkForUpdates(interactive: Bool) {
        if case .checking = state { return }
        if case .downloading = state {
            if interactive { progressWindow?.makeKeyAndOrderFront(nil) }
            return
        }

        state = .checking
        var req = URLRequest(url: Self.latestReleaseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("NanoStats/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        activeTask?.cancel()
        activeTask = URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.activeTask = nil

                if let error = error as NSError?, error.code == NSURLErrorCancelled {
                    self.state = .idle
                    return
                }
                if let error = error {
                    self.state = .error("Update check failed: \(error.localizedDescription)")
                    if interactive {
                        self.showInfoAlert(
                            title: "Unable to Check for Updates",
                            message: error.localizedDescription,
                            style: .warning
                        )
                    }
                    return
                }

                guard let http = response as? HTTPURLResponse else {
                    self.state = .error("Invalid server response")
                    if interactive {
                        self.showInfoAlert(title: "Update Check Failed", message: "Invalid response from GitHub.", style: .warning)
                    }
                    return
                }

                if http.statusCode == 404 {
                    self.settings.lastUpdateCheck = Date().timeIntervalSince1970
                    self.state = .upToDate(version: Self.currentVersion)
                    if interactive {
                        self.showInfoAlert(
                            title: "No Releases Published Yet",
                            message: "You're running NanoStats v\(Self.currentVersion) (build \(Self.currentBuild)).\nNo GitHub Releases were found for \(Self.repo).",
                            style: .informational
                        )
                    }
                    return
                }

                guard (200...299).contains(http.statusCode), let data = data else {
                    let msg = "GitHub returned HTTP \(http.statusCode)"
                    self.state = .error(msg)
                    if interactive {
                        self.showInfoAlert(title: "Update Check Failed", message: msg, style: .warning)
                    }
                    return
                }

                do {
                    let release = try JSONDecoder().decode(ReleaseInfo.self, from: data)
                    self.settings.lastUpdateCheck = Date().timeIntervalSince1970
                    self.handleRelease(release, interactive: interactive)
                } catch {
                    self.state = .error("Failed to parse release metadata")
                    if interactive {
                        self.showInfoAlert(
                            title: "Update Check Failed",
                            message: "Could not read release information from GitHub.",
                            style: .warning
                        )
                    }
                }
            }
        }
        activeTask?.resume()
    }

    // MARK: Version Comparison

    static func isVersion(_ remote: String, newerThan local: String) -> Bool {
        func parse(_ v: String) -> [Int] {
            let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            let mainPart = clean.split(separator: "-", maxSplits: 1).first.map(String.init) ?? clean
            return mainPart.split(separator: ".").map { part in
                let digits = part.prefix(while: { $0.isNumber })
                return Int(digits) ?? 0
            }
        }
        let r = parse(remote)
        let l = parse(local)
        let count = max(r.count, l.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let lv = i < l.count ? l[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }

    // MARK: Release Handling

    private func handleRelease(_ release: ReleaseInfo, interactive: Bool) {
        let remoteVer = release.versionString
        if Self.isVersion(remoteVer, newerThan: Self.currentVersion) {
            latestRelease = release
            state = .updateAvailable(version: remoteVer, url: release.htmlURL)
            presentUpdateAlert(release)
        } else {
            latestRelease = nil
            state = .upToDate(version: Self.currentVersion)
            if interactive {
                showInfoAlert(
                    title: "NanoStats is Up to Date",
                    message: "You're running the latest version (v\(Self.currentVersion), build \(Self.currentBuild)).",
                    style: .informational
                )
            }
        }
    }

    private func presentUpdateAlert(_ release: ReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "NanoStats v\(release.versionString) is Available"
        let zipAsset = release.preferredZipAsset
        var info = "Current version: v\(Self.currentVersion) (build \(Self.currentBuild))\n"
        if let size = zipAsset?.size, size > 0 {
            let mb = Double(size) / 1_048_576.0
            info += String(format: "Download size: %.1f MB", mb)
        } else if zipAsset == nil {
            info += "No .zip binary attached — you can view and download it on GitHub."
        }
        alert.informativeText = info

        if let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 340, height: 130))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder

            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 325, height: 130))
            tv.isEditable = false
            tv.font = .systemFont(ofSize: 11.5)
            tv.textContainerInset = NSSize(width: 6, height: 6)
            tv.string = body
            scroll.documentView = tv
            alert.accessoryView = scroll
        }

        if let zip = zipAsset, let zipURL = URL(string: zip.browserDownloadURL) {
            alert.addButton(withTitle: "Download & Install")
            alert.addButton(withTitle: "View on GitHub")
            alert.addButton(withTitle: "Later")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn {
                startDownload(release: release, assetURL: zipURL)
            } else if resp == .alertSecondButtonReturn {
                if let url = URL(string: release.htmlURL) {
                    NSWorkspace.shared.open(url)
                }
            }
        } else {
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Later")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn, let url = URL(string: release.htmlURL) {
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: Download & Install

    private func startDownload(release: ReleaseInfo, assetURL: URL) {
        downloadTask?.cancel()
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadingRelease = release
        downloadingAsset = release.preferredZipAsset
        state = .downloading(version: release.versionString, progress: 0)
        showProgressWindow(version: release.versionString)

        let cfg = URLSessionConfiguration.default
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
        downloadSession = session

        var req = URLRequest(url: assetURL)
        req.setValue("NanoStats/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        downloadTask = task
        task.resume()
    }

    private func showProgressWindow(version: String) {
        if progressWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 340, height: 112),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            win.title = "Updating NanoStats"
            win.isReleasedWhenClosed = false
            win.center()

            let content = win.contentView!
            let lbl = NSTextField(labelWithString: "Downloading NanoStats v\(version)…")
            lbl.font = .systemFont(ofSize: 12.5, weight: .medium)
            lbl.translatesAutoresizingMaskIntoConstraints = false

            let bar = NSProgressIndicator()
            bar.style = .bar
            bar.isIndeterminate = false
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = 0
            bar.translatesAutoresizingMaskIntoConstraints = false

            let cancelBtn = NSButton(title: "Cancel", target: self, action: #selector(cancelDownload))
            cancelBtn.bezelStyle = .rounded
            cancelBtn.controlSize = .small
            cancelBtn.translatesAutoresizingMaskIntoConstraints = false

            content.addSubview(lbl)
            content.addSubview(bar)
            content.addSubview(cancelBtn)

            NSLayoutConstraint.activate([
                lbl.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
                lbl.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                lbl.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

                bar.topAnchor.constraint(equalTo: lbl.bottomAnchor, constant: 12),
                bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

                cancelBtn.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 12),
                cancelBtn.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            ])

            progressWindow = win
            progressLabel = lbl
            progressBar = bar
        } else {
            progressLabel?.stringValue = "Downloading NanoStats v\(version)…"
            progressBar?.isIndeterminate = false
            progressBar?.doubleValue = 0
        }
        NSApp.activate(ignoringOtherApps: true)
        progressWindow?.center()
        progressWindow?.makeKeyAndOrderFront(nil)
    }

    private func hideProgressWindow() {
        progressWindow?.orderOut(nil)
    }

    @objc private func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadingRelease = nil
        downloadingAsset = nil
        hideProgressWindow()
        state = .idle
    }

    private static func verifySHA256(fileURL: URL, expectedDigest: String?) throws {
        guard let raw = expectedDigest?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.lowercased().hasPrefix("sha256:") else { return }
        let expected = String(raw.dropFirst("sha256:".count)).lowercased()
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else {
            throw NSError(domain: "NanoStatsUpdater", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "Downloaded archive SHA-256 checksum mismatch."])
        }
    }

    private func installFromZip(workDir: URL, zipDest: URL, version: String, expectedDigest: String?) {
        progressLabel?.stringValue = "Installing NanoStats v\(version)…"
        progressBar?.isIndeterminate = true
        progressBar?.startAnimation(nil)

        let fm = FileManager.default
        let extractDir = workDir.appendingPathComponent("extracted")
        let targetApp = Bundle.main.bundleURL

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
                try Self.verifySHA256(fileURL: zipDest, expectedDigest: expectedDigest)

                // Extract using ditto (preserves macOS bundle metadata, symlinks, permissions)
                let ditto = Process()
                ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                ditto.arguments = ["-xk", zipDest.path, extractDir.path]
                try ditto.run()
                ditto.waitUntilExit()
                guard ditto.terminationStatus == 0 else {
                    throw NSError(domain: "NanoStatsUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to unzip update archive."])
                }

                // Locate NanoStats.app in extracted directory
                guard let newApp = self?.findAppBundle(in: extractDir) else {
                    throw NSError(domain: "NanoStatsUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "NanoStats.app was not found inside the downloaded archive."])
                }

                // Verify basic bundle structure
                let exeURL = newApp.appendingPathComponent("Contents/MacOS/NanoStats")
                let plistURL = newApp.appendingPathComponent("Contents/Info.plist")
                guard fm.fileExists(atPath: exeURL.path), fm.fileExists(atPath: plistURL.path) else {
                    throw NSError(domain: "NanoStatsUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: "Downloaded app bundle is incomplete."])
                }

                // Verify bundle code signature before stripping quarantine
                let codesign = Process()
                codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                codesign.arguments = ["--verify", "--deep", "--strict", newApp.path]
                codesign.standardOutput = FileHandle.nullDevice
                codesign.standardError = FileHandle.nullDevice
                try codesign.run()
                codesign.waitUntilExit()
                guard codesign.terminationStatus == 0 else {
                    throw NSError(domain: "NanoStatsUpdater", code: 4, userInfo: [NSLocalizedDescriptionKey: "Downloaded app bundle failed code signature verification."])
                }

                // Verify bundle identifier matches current app
                guard let expectedID = Bundle.main.bundleIdentifier,
                      let newID = Bundle(url: newApp)?.bundleIdentifier else {
                    throw NSError(domain: "NanoStatsUpdater", code: 6,
                                  userInfo: [NSLocalizedDescriptionKey: "Could not verify downloaded bundle identifier."])
                }
                guard newID == expectedID else {
                    throw NSError(domain: "NanoStatsUpdater", code: 6,
                                  userInfo: [NSLocalizedDescriptionKey: "Bundle identifier mismatch (\(newID))."])
                }

                // Verify target directory is writable before replacing
                let targetParent = targetApp.deletingLastPathComponent()
                guard fm.isWritableFile(atPath: targetParent.path) else {
                    DispatchQueue.main.async {
                        self?.hideProgressWindow()
                        self?.state = .error("Cannot write to \(targetParent.path)")
                        let alert = NSAlert()
                        alert.alertStyle = .warning
                        alert.messageText = "Cannot Replace App Automatically"
                        alert.informativeText = "NanoStats does not have write permission for:\n\(targetParent.path)\n\nThe extracted update can be revealed in Finder so you can drag it into place."
                        alert.addButton(withTitle: "Reveal in Finder")
                        alert.addButton(withTitle: "Close")
                        if alert.runModal() == .alertFirstButtonReturn {
                            NSWorkspace.shared.activateFileViewerSelecting([newApp])
                        }
                    }
                    return
                }

                // Write detached shell helper script to replace .app after we exit
                let pid = ProcessInfo.processInfo.processIdentifier
                let scriptURL = workDir.appendingPathComponent("install.sh")
                let script = """
                #!/bin/sh
                set -e
                PID="$1"
                NEW_APP="$2"
                TARGET_APP="$3"
                WORK_DIR="$4"
                STAGING="${TARGET_APP}.new"
                BACKUP="${TARGET_APP}.bak"

                while kill -0 "$PID" 2>/dev/null; do
                  sleep 0.2
                done
                sleep 0.3

                cleanup() { rm -rf "$WORK_DIR"; }
                trap cleanup EXIT

                [ -d "$NEW_APP" ] || exit 1
                rm -rf "$STAGING" "$BACKUP"
                /usr/bin/ditto "$NEW_APP" "$STAGING"
                /usr/bin/xattr -dr com.apple.quarantine "$STAGING" 2>/dev/null || true

                if [ -d "$TARGET_APP" ]; then
                  mv "$TARGET_APP" "$BACKUP"
                fi
                if mv "$STAGING" "$TARGET_APP"; then
                  rm -rf "$BACKUP"
                  /usr/bin/open "$TARGET_APP"
                else
                  [ -d "$BACKUP" ] && mv "$BACKUP" "$TARGET_APP"
                  rm -rf "$STAGING"
                  exit 1
                fi
                """
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

                DispatchQueue.main.async {
                    self?.hideProgressWindow()
                    self?.onBeforeRelaunch()

                    let launcher = Process()
                    launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
                    launcher.arguments = [scriptURL.path, String(pid), newApp.path, targetApp.path, workDir.path]
                    launcher.standardOutput = FileHandle.nullDevice
                    launcher.standardError = FileHandle.nullDevice
                    do {
                        try launcher.run()
                        NSApp.terminate(nil)
                    } catch {
                        self?.state = .error("Failed to launch installer: \(error.localizedDescription)")
                        self?.showInfoAlert(title: "Install Failed", message: error.localizedDescription, style: .warning)
                    }
                }
            } catch {
                try? fm.removeItem(at: workDir)
                DispatchQueue.main.async {
                    self?.hideProgressWindow()
                    self?.state = .error(error.localizedDescription)
                    self?.showInfoAlert(title: "Update Failed", message: error.localizedDescription, style: .warning)
                }
            }
        }
    }

    private func findAppBundle(in dir: URL) -> URL? {
        let fm = FileManager.default
        let direct = dir.appendingPathComponent("NanoStats.app")
        if fm.fileExists(atPath: direct.path) { return direct }
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        for case let url as URL in enumerator {
            if url.lastPathComponent == "NanoStats.app" {
                return url
            }
        }
        return nil
    }

    private func showInfoAlert(title: String, message: String, style: NSAlert.Style) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

// MARK: - URLSessionDownloadDelegate

extension Updater: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        progressBar?.isIndeterminate = false
        progressBar?.doubleValue = p
        if let ver = downloadingRelease?.versionString {
            state = .downloading(version: ver, progress: p)
            progressLabel?.stringValue = String(format: "Downloading NanoStats v%@ (%.0f%%)…", ver, p * 100)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let version = downloadingRelease?.versionString ?? ""
        self.downloadTask = nil
        downloadSession?.finishTasksAndInvalidate()
        downloadSession = nil

        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            hideProgressWindow()
            let msg = "Download failed (HTTP \(http.statusCode))"
            state = .error(msg)
            showInfoAlert(title: "Download Failed", message: msg, style: .warning)
            return
        }

        // Move the temp file synchronously BEFORE returning, because URLSession deletes `location` immediately on return.
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("NanoStatsUpdate-\(UUID().uuidString)")
        let zipDest = workDir.appendingPathComponent("NanoStats.zip")
        do {
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            try fm.moveItem(at: location, to: zipDest)
        } catch {
            try? fm.removeItem(at: workDir)
            hideProgressWindow()
            state = .error(error.localizedDescription)
            showInfoAlert(title: "Update Failed", message: error.localizedDescription, style: .warning)
            return
        }

        installFromZip(workDir: workDir, zipDest: zipDest, version: version, expectedDigest: downloadingAsset?.digest)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError?, error.code != NSURLErrorCancelled else { return }
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadingRelease = nil
        hideProgressWindow()
        state = .error("Download failed: \(error.localizedDescription)")
        showInfoAlert(title: "Download Failed", message: error.localizedDescription, style: .warning)
    }
}
