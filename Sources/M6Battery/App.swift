import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.isEmpty { M6BatteryApp.main() } else { exit(runCLI(args)) }
    }
}

/// Headless mode: `--status`, `--dpi-level N`, `--polling-level N` (N is a 1-based stage).
func runCLI(_ args: [String]) -> Int32 {
    if args[0] == "--login" {
        if args.last == "on" { LoginItem.isEnabled = true } else if args.last == "off" { LoginItem.isEnabled = false }
        print("launch at login: \(LoginItem.isEnabled ? "on" : "off")")
        return 0
    }
    let hid = M6HID()
    hid.start()
    func wait(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    func show() {
        guard let s = hid.status, hid.responding else { print("mouse not responding"); return }
        let dpi = s.dpiLevels.enumerated().map { $0 == s.dpiLevel(hid.link) ? "[\($1)]" : "\($1)" }.joined(separator: " ")
        let hz = s.pollingLevels.enumerated().map { $0 == s.pollingLevel(hid.link) ? "[\($1)]" : "\($1)" }.joined(separator: " ")
        print("link=\(hid.link == .cable ? "cable" : "receiver") battery=\(s.battery)% charging=\(s.charging) dpi=\(dpi) polling=\(hz)")
    }
    wait(6) { hid.responding }
    show()
    guard hid.responding else { return 1 }
    if args.count == 2, let n = Int(args[1]), args[0] == "--dpi-level" || args[0] == "--polling-level" {
        let stamp = hid.updatedAt
        let sent = args[0] == "--dpi-level" ? hid.setDPILevel(n - 1) : hid.setPollingLevel(n - 1)
        guard sent else { print("invalid stage"); return 1 }
        wait(3) { hid.lastSetResult != nil && hid.updatedAt != stamp }
        if let r = hid.lastSetResult { print("ack command=0x\(String(r.command, radix: 16)) status=\(r.status)") } else { print("no ack") }
        wait(0.5)
        show()
    }
    return 0
}

/// Launch at login through a per-user LaunchAgent. SMAppService refuses ad-hoc signed
/// builds that have moved on disk ("Operation not permitted"), so the agent is written directly.
enum LoginItem {
    private static let label = "local.m6battery"
    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        get {
            guard let plist = NSDictionary(contentsOf: plistURL),
                  let args = plist["ProgramArguments"] as? [String] else { return false }
            return args.last == Bundle.main.bundlePath
        }
        set {
            let fm = FileManager.default
            do {
                if newValue {
                    try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let plist: NSDictionary = [
                        "Label": label,
                        "ProgramArguments": ["/usr/bin/open", Bundle.main.bundlePath],
                        "RunAtLoad": true,
                    ]
                    try plist.write(to: plistURL)
                } else if fm.fileExists(atPath: plistURL.path) {
                    try fm.removeItem(at: plistURL)
                }
            } catch {
                NSLog("M6Battery: could not change launch at login: \(error)")
            }
        }
    }
}

struct M6BatteryApp: App {
    @StateObject private var model = MouseModel()

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
        } label: {
            Image(nsImage: model.menuBarIcon)
        }
        .menuBarExtraStyle(.window)
    }
}

final class MouseModel: ObservableObject {
    private let hid = M6HID()
    private let systemBattery = SystemBattery()
    private var timer: Timer?

    init() {
        UserDefaults.standard.register(defaults: ["showPercent": true, "systemBattery": true])
        hid.onUpdate = { [weak self] in
            self?.syncSystemBattery()
            self?.objectWillChange.send()
        }
        hid.start()
        // Every minute: retry quickly while the mouse is silent, otherwise read every 5 minutes.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let age = Date().timeIntervalSince(self.hid.updatedAt ?? .distantPast)
            if !self.hid.responding || age >= 290 { self.hid.refresh() }
        }
        timer?.tolerance = 10
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.hid.refreshBurst() }
    }

    var status: MouseStatus? { hid.status }
    var live: Bool { hid.responding && hid.status != nil }
    var charging: Bool { live && hid.status?.charging == true }
    var updatedAt: Date? { hid.updatedAt }

    var menuBarIcon: NSImage {
        MenuBarIcon.image(level: hid.status?.battery, charging: charging, dimmed: !live, showPercent: showPercent)
    }

    var showPercent: Bool {
        get { UserDefaults.standard.bool(forKey: "showPercent") }
        set {
            UserDefaults.standard.set(newValue, forKey: "showPercent")
            objectWillChange.send()
        }
    }

    /// Whether the mouse is listed with the other accessories in the system battery views.
    var showInSystemBattery: Bool {
        get { UserDefaults.standard.bool(forKey: "systemBattery") }
        set {
            UserDefaults.standard.set(newValue, forKey: "systemBattery")
            syncSystemBattery()
            objectWillChange.send()
        }
    }

    private func syncSystemBattery() {
        if showInSystemBattery, live, let s = hid.status {
            systemBattery.publish(percent: s.battery, charging: s.charging)
        } else {
            systemBattery.withdraw()
        }
    }

    var connectionText: String {
        if live { return hid.link == .cable ? "USB cable" : "2.4 GHz receiver" }
        if hid.status != nil { return "Not responding" }
        if hid.hasDevice { return hid.hasReceiver ? "Receiver only, mouse asleep or off" : "Not responding" }
        return "Not found"
    }

    var launchAtLogin: Bool {
        get { LoginItem.isEnabled }
        set {
            LoginItem.isEnabled = newValue
            objectWillChange.send()
        }
    }

    var dpiLevel: Int { hid.status?.dpiLevel(hid.link) ?? 0 }
    var pollingLevel: Int { hid.status?.pollingLevel(hid.link) ?? 0 }

    func refresh() { hid.refresh() }
    func setDPILevel(_ level: Int) { hid.setDPILevel(level) }
    func setPollingLevel(_ level: Int) { hid.setPollingLevel(level) }
}

struct PanelView: View {
    @ObservedObject var model: MouseModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let s = model.status {
                batteryCard(s)
                if !s.dpiLevels.isEmpty {
                    stageRow("DPI", values: s.dpiLevels.map(String.init), current: model.dpiLevel) { model.setDPILevel($0) }
                }
                if !s.pollingLevels.isEmpty {
                    stageRow("Polling rate (Hz)", values: s.pollingLevels.map(String.init), current: model.pollingLevel) { model.setPollingLevel($0) }
                }
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 290)
        .onAppear { model.refresh() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Keychron M6").font(.headline)
                HStack(spacing: 5) {
                    Circle().fill(model.live ? Color.green : Color.secondary).frame(width: 6, height: 6)
                    Text(model.connectionText).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private func batteryCard(_ s: MouseStatus) -> some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(s.battery) / 100)
                    .stroke(batteryColor(s).gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: s.battery)
                Text("\(s.battery)")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    + Text("%").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundColor(.secondary)
            }
            .frame(width: 76, height: 76)
            .opacity(model.live ? 1 : 0.45)

            VStack(alignment: .leading, spacing: 4) {
                Text("Battery").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    if model.charging {
                        Image(systemName: "bolt.fill").foregroundStyle(.green)
                    }
                    Text(batteryState(s)).font(.system(.body, design: .rounded).weight(.medium))
                }
                if let t = model.updatedAt {
                    Text("Updated \(t.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// A row of selectable pills; the current stage is highlighted.
    private func stageRow(_ title: String, values: [String], current: Int, select: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    let isCurrent = index == current
                    Button {
                        select(index)
                    } label: {
                        Text(value)
                            .font(.system(size: 11, weight: isCurrent ? .semibold : .regular, design: .rounded))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .foregroundStyle(isCurrent ? Color.white : Color.primary)
                            .background(
                                isCurrent ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.quaternary.opacity(0.6)),
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .disabled(!model.live)
            .animation(.easeOut(duration: 0.15), value: current)
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            setting("Show percentage in menu bar", Binding(get: { model.showPercent }, set: { model.showPercent = $0 }))
            setting("Show in system battery list", Binding(get: { model.showInSystemBattery }, set: { model.showInSystemBattery = $0 }))
            setting("Launch at login", Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
            HStack {
                Button {
                    model.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .controlSize(.small)
        }
    }

    private func setting(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func batteryColor(_ s: MouseStatus) -> Color {
        if s.charging || s.battery > 30 { return .green }
        return s.battery > 15 ? .yellow : .red
    }

    private func batteryState(_ s: MouseStatus) -> String {
        if !model.live { return "Last known" }
        if s.charging { return s.battery >= 100 ? "Fully charged" : "Charging" }
        return s.battery <= 15 ? "Low battery" : "On battery"
    }
}
