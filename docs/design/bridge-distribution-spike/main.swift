// Spike shell: a menu-bar app that runs the bridge with a bundled Node runtime.
// Build with build.sh in this folder. Results are in ../bridge-distribution-plan.md.
//
// It runs sood-probe.js until local network access works, which is what raises
// the macOS Local Network prompt, then starts the bridge with no ROON_CORE_HOST
// so the bridge has to discover Roon Server by itself.
//
//   open -n "House Remote Spike.app" --args -coreHost 192.168.0.14
//
// -coreHost is optional. With it, the probe also requires a connection to Roon
// Server, because Roon's announcements still arrive while access is blocked.
import AppKit

final class Shell: NSObject, NSApplicationDelegate {
  private var item: NSStatusItem!
  private let status = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
  private var child: Process?
  private var sigterm: DispatchSourceSignal?

  /// Logs, the bridge's data and its TLS certificate. Cleared by the system, not by this app.
  private let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("HouseRemoteSpike").path
  private var node: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/node").path }
  private var bridgeDir: String { Bundle.main.resourcePath! + "/bridge" }
  private var coreHost: String { UserDefaults.standard.string(forKey: "coreHost") ?? "" }

  func applicationDidFinishLaunching(_ note: Notification) {
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.title = "HR"
    let menu = NSMenu()
    menu.addItem(status)
    menu.addItem(.separator())
    let logs = NSMenuItem(title: "Open Log Folder", action: #selector(openLogs), keyEquivalent: "")
    logs.target = self
    menu.addItem(logs)
    menu.addItem(NSMenuItem(title: "Quit House Remote Spike", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    item.menu = menu

    // `pkill` and logout send SIGTERM; take the bridge down with us.
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    source.setEventHandler { NSApp.terminate(nil) }
    source.resume()
    sigterm = source

    try? FileManager.default.createDirectory(atPath: workDir, withIntermediateDirectories: true)
    makeCertificateIfNeeded()

    status.title = "Looking for Roon Server…"
    launch([bridgeDir + "/sood-probe.js", "app-bundle", workDir + "/probe.log", "120", coreHost], log: "probe.out") { code in
      self.status.title = code == 0 ? "Roon Server found, bridge running" : "Local network blocked"
      self.launch([self.bridgeDir + "/app.js"], log: "bridge.log") { _ in self.status.title = "Bridge stopped" }
    }
  }

  /// The bridge refuses to start without a certificate; only its Docker entrypoint makes one.
  private func makeCertificateIfNeeded() {
    guard !FileManager.default.fileExists(atPath: workDir + "/cert.pem") else { return }
    let openssl = Process()
    openssl.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
    openssl.arguments = [
      "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "30", "-subj", "/CN=localhost",
      "-keyout", workDir + "/key.pem", "-out", workDir + "/cert.pem",
    ]
    openssl.standardOutput = FileHandle.nullDevice
    openssl.standardError = FileHandle.nullDevice
    try? openssl.run()
    openssl.waitUntilExit()
  }

  private func launch(_ args: [String], log: String, done: @escaping (Int32) -> Void) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: node)
    process.arguments = args
    process.currentDirectoryURL = URL(fileURLWithPath: workDir)
    // Ports are off the defaults so this can run beside a real bridge on 3000/3443.
    process.environment = [
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "NODE_ENV": "production", "LOG_LEVEL": "info",
      "HOST": "0.0.0.0", "PORT": "3100", "HTTP_PORT": "3100", "HTTPS_PORT": "3543",
      "SSL_CERT": workDir + "/cert.pem", "SSL_KEY": workDir + "/key.pem",
    ]
    FileManager.default.createFile(atPath: workDir + "/" + log, contents: nil)
    let handle = FileHandle(forWritingAtPath: workDir + "/" + log)
    process.standardOutput = handle
    process.standardError = handle
    process.terminationHandler = { finished in DispatchQueue.main.async { done(finished.terminationStatus) } }
    do {
      try process.run()
      child = process
    } catch {
      status.title = "Failed to start: \(error.localizedDescription)"
    }
  }

  @objc private func openLogs() {
    NSWorkspace.shared.open(URL(fileURLWithPath: workDir))
  }

  func applicationWillTerminate(_ note: Notification) {
    child?.terminationHandler = nil
    child?.terminate()
  }
}

let app = NSApplication.shared
let shell = Shell()
app.delegate = shell
app.setActivationPolicy(.accessory)
app.run()
