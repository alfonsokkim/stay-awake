import SwiftUI
import AppKit

// Stay Awake: one big button that keeps a Mac running with its lid closed
// and its screen on (for a Mac driving an always-on display like an office TV).
//
// On:  pmset disablesleep 1 (no sleep, even with the lid shut)
//      pmset displaysleep 0 (screen never turns off)
//      screen saver off for this user
// Off: puts all three back to what they were before.
//
// The first use installs a small root-owned helper (stayawake-helper.sh) and a
// sudoers rule allowing only "helper on" / "helper off" without a password, so
// the Mac password is asked once. "Remove saved permission" undoes that.

@main
struct StayAwakeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    var body: some Scene {
        Window("Stay Awake", id: "main") {
            ContentView()
                .frame(width: 340, height: 500)
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class Power: ObservableObject {
    @Published private(set) var awake = Power.sleepDisabled()
    @Published private(set) var permissionSaved = Power.helperInstalled()
    @Published private(set) var busy = false
    @Published var message: String?

    nonisolated static let helperPath = "/Library/PrivilegedHelperTools/com.alfonsokim.stayawake.sh"
    nonisolated static let sudoersPath = "/etc/sudoers.d/stayawake"
    nonisolated static let statePath = "/Library/Preferences/com.alfonsokim.stayawake.displaysleep"
    private let defaults = UserDefaults.standard

    func refresh() {
        awake = Self.sleepDisabled()
        permissionSaved = Self.helperInstalled()
    }

    func toggle() {
        guard !busy else { return }
        busy = true
        message = nil
        let turnOn = !awake
        if turnOn {
            if let idle = Self.screenSaverIdle() { defaults.set(idle, forKey: "previousScreenSaverIdle") }
            else { defaults.removeObject(forKey: "previousScreenSaverIdle") }
        }
        let mode = turnOn ? "on" : "off"
        Task.detached {
            // Saved permission: no password. Otherwise (first time) install it, which asks once.
            let result: AdminResult = Self.runHelperWithoutPassword(mode) ? .ok : Self.installHelperAndRun(mode)
            await MainActor.run {
                if result == .ok {
                    if turnOn { Self.setScreenSaverIdle(0) }
                    else { Self.setScreenSaverIdle(self.defaults.object(forKey: "previousScreenSaverIdle") as? Int) }
                } else if result == .failed {
                    self.message = "Couldn't change the setting. Try again."
                }
                self.refresh()
                self.busy = false
            }
        }
    }

    /// Turns Stay Awake off if needed and removes the helper and its saved permission.
    func removePermission() {
        guard !busy else { return }
        busy = true
        message = nil
        let wasAwake = awake
        Task.detached {
            let h = Self.shellQuoted(Self.helperPath)
            let cmd = "\(h) off; /bin/rm -f \(Self.shellQuoted(Self.sudoersPath)) \(h) \(Self.shellQuoted(Self.statePath))"
            let result = Self.runAsAdmin(cmd)
            await MainActor.run {
                if result == .ok, wasAwake {
                    Self.setScreenSaverIdle(self.defaults.object(forKey: "previousScreenSaverIdle") as? Int)
                } else if result == .failed {
                    self.message = "Couldn't remove the permission. Try again."
                }
                self.refresh()
                self.busy = false
            }
        }
    }

    // MARK: Helper

    nonisolated static func helperInstalled() -> Bool {
        FileManager.default.fileExists(atPath: helperPath) && FileManager.default.fileExists(atPath: sudoersPath)
    }

    nonisolated static func runHelperWithoutPassword(_ mode: String) -> Bool {
        guard helperInstalled() else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", helperPath, mode]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Installs the root-owned helper plus a sudoers rule that lets this user run
    /// only "helper on" and "helper off" without a password, then runs it once.
    nonisolated static func installHelperAndRun(_ mode: String) -> AdminResult {
        guard let bundled = Bundle.main.path(forResource: "stayawake-helper", ofType: "sh") else { return .failed }
        let rule = "\(NSUserName()) ALL=(root) NOPASSWD: \(helperPath) on, \(helperPath) off\n"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("stayawake-sudoers-\(UUID().uuidString)")
        do { try rule.write(to: temp, atomically: true, encoding: .utf8) } catch { return .failed }
        defer { try? FileManager.default.removeItem(at: temp) }
        let h = shellQuoted(helperPath), t = shellQuoted(temp.path)
        let cmd = [
            "/bin/mkdir -p /Library/PrivilegedHelperTools",
            "/usr/bin/install -o root -g wheel -m 755 \(shellQuoted(bundled)) \(h)",
            "/usr/sbin/visudo -cf \(t)",
            "/usr/bin/install -o root -g wheel -m 440 \(t) \(shellQuoted(sudoersPath))",
            "\(h) \(mode)",
        ].joined(separator: " && ")
        return runAsAdmin(cmd)
    }

    // MARK: Reading settings

    nonisolated static func pmsetLines() -> [String] {
        run("/usr/bin/pmset", ["-g"]).split(separator: "\n").map(String.init)
    }

    nonisolated static func sleepDisabled() -> Bool {
        pmsetLines().contains { line in
            let parts = line.split(whereSeparator: \.isWhitespace)
            return parts.first == "SleepDisabled" && parts.dropFirst().first == "1"
        }
    }

    nonisolated static func screenSaverIdle() -> Int? {
        let out = run("/usr/bin/defaults", ["-currentHost", "read", "com.apple.screensaver", "idleTime"])
        return Int(out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    nonisolated static func setScreenSaverIdle(_ seconds: Int?) {
        if let seconds {
            run("/usr/bin/defaults", ["-currentHost", "write", "com.apple.screensaver", "idleTime", "-int", String(seconds)])
        } else {
            run("/usr/bin/defaults", ["-currentHost", "delete", "com.apple.screensaver", "idleTime"])
        }
    }

    // MARK: Running commands

    enum AdminResult { case ok, cancelled, failed }

    nonisolated static func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Runs a shell command as administrator; macOS shows its own password prompt.
    nonisolated static func runAsAdmin(_ command: String) -> AdminResult {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = Pipe()
        do { try process.run() } catch { return .failed }
        process.waitUntilExit()
        if process.terminationStatus == 0 { return .ok }
        let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.contains("-128") ? .cancelled : .failed
    }

    @discardableResult
    nonisolated static func run(_ path: String, _ args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do { try process.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// First-run explanation of the one-time password, shown whenever the saved
/// permission isn't installed (first launch, or after it was removed).
struct PermissionNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 20))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("One-time setup")
                    .font(.system(size: 12, weight: .semibold))
                Text("The first time you press the button, your Mac asks for its password. Stay Awake then saves a permission so it can switch on and off without asking again. You can remove it here any time.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.secondary.opacity(0.1)))
    }
}

struct ContentView: View {
    @StateObject private var power = Power()
    @State private var pressed = false

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 8)
            Button(action: power.toggle) {
                ZStack {
                    Circle()
                        .fill(power.awake
                              ? AnyShapeStyle(LinearGradient(colors: [Color(red: 1, green: 0.8, blue: 0.3), Color(red: 1, green: 0.55, blue: 0.15)],
                                                             startPoint: .top, endPoint: .bottom))
                              : AnyShapeStyle(Color.secondary.opacity(0.18)))
                        .shadow(color: power.awake ? .orange.opacity(0.45) : .black.opacity(0.12), radius: power.awake ? 24 : 8, y: 6)
                    VStack(spacing: 10) {
                        Image(systemName: power.awake ? "sun.max.fill" : "moon.zzz.fill")
                            .font(.system(size: 62, weight: .semibold))
                        Text(power.awake ? "AWAKE" : "OFF")
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                            .tracking(1.5)
                    }
                    .foregroundStyle(power.awake ? Color.white : Color.primary.opacity(0.75))
                    if power.busy { ProgressView().controlSize(.large).offset(y: 92) }
                }
                .frame(width: 200, height: 200)
                .scaleEffect(pressed ? 0.95 : 1)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(power.busy)
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in withAnimation(.easeOut(duration: 0.1)) { pressed = true } }
                .onEnded { _ in withAnimation(.spring(duration: 0.25)) { pressed = false } })
            .animation(.easeInOut(duration: 0.25), value: power.awake)
            .help(power.awake ? "Let this Mac sleep normally again" : "Keep this Mac awake with the lid closed")

            VStack(spacing: 6) {
                Text(power.awake ? "This Mac stays on with the lid closed,\nand the screen won't turn off."
                                 : "Click to keep this Mac on with the lid\nclosed and the screen always on.")
                    .font(.system(size: 14))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = power.message {
                    Text(message).font(.system(size: 12)).foregroundStyle(.red)
                } else if power.awake {
                    Text("Keep it plugged in. Click again to turn it off.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            if power.permissionSaved {
                Button("Remove saved permission", action: power.removePermission)
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .disabled(power.busy)
                    .help("Turns Stay Awake off and removes its helper; the next use asks for the password again")
                    .transition(.opacity)
            } else {
                PermissionNote()
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            Spacer(minLength: 8)
        }
        .padding(24)
        .animation(.easeInOut(duration: 0.3), value: power.permissionSaved)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            power.refresh()
        }
        // The permission can disappear outside the app (deleted, reset, new user),
        // so keep checking; the setup note comes back on its own when it does.
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            power.refresh()
        }
    }
}
