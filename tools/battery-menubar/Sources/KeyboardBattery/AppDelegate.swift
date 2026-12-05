import AppKit
import BatteryCore
import ServiceManagement
import UserNotifications

/// Launch with `--no-login-item` (or env KB_NO_LOGIN_ITEM=1) to skip the first-launch
/// "register as login item" step. Used for smoke tests.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let reader = BatteryReader()
    private var monitor = LowBatteryMonitor()
    private var reading: BatteryReading?
    private var connection: ConnectionState = .notConnected
    private var refreshTimer: Timer?
    private var tooltipTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.menu = {
            let m = NSMenu()
            m.delegate = self
            return m
        }()
        updateUI()
        setUpNotifications()
        registerLoginItemOnFirstLaunch()

        reader.onStatusChange = { [weak self] status in self?.bluetoothChanged(status) }
        reader.start()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        tooltipTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateUI() }
        }
    }

    // MARK: Reading

    private func bluetoothChanged(_ status: BluetoothStatus) {
        switch status {
        case .poweredOn:
            refresh()
            return
        case .off: connection = .bluetoothOff
        case .unauthorized, .unsupported: connection = .permissionDenied
        case .unknown: break
        }
        updateUI()
    }

    @objc private func refresh() {
        // A request during a read is ignored.
        reader.read { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .success(let r):
                connection = .connected
                reading = r
                for half in monitor.process(r) {
                    if let level = r.level(of: half) { notifyLow(half: half, level: level) }
                }
            case .notFound:
                log.info("keyboard not found among connected peripherals")
                connection = .notConnected
            case .failed(let why):
                log.error("read failed: \(why, privacy: .public); keeping previous values")
                // Keep previous values; bluetooth problems are tracked via status callbacks.
                if reader.status == .poweredOn { connection = .notConnected }
            }
            updateUI()
        }
    }

    // MARK: UI

    private func updateUI() {
        let now = Date()
        guard let button = statusItem.button else { return }
        let state = IconState.make(connection: connection, reading: reading)
        let base = Self.baseIcon()
        switch state {
        case .low:
            button.image = base.map { Self.tinted($0, .systemRed) }
            button.alphaValue = 1
        case .normal:
            base?.isTemplate = true
            button.image = base
            button.alphaValue = 1
        case .dimmed:
            base?.isTemplate = true
            button.image = base
            button.alphaValue = 0.4
        }
        button.toolTip = TooltipFormatter.tooltip(connection: connection, reading: reading, now: now)
    }

    /// Bunny icon, made from keeb.png (Resources/bunny.png + bunny@2x.png, a template image: alpha = ink).
    /// Falls back to the SF Symbol when run outside the .app bundle (e.g. `swift run`).
    private static func baseIcon() -> NSImage? {
        let img = Bundle.main.image(forResource: "bunny")?.copy() as? NSImage
            ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        img?.accessibilityDescription = "Keyboard battery"
        return img
    }

    /// Solid-colour copy of a template image (used for the low-battery red icon).
    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let out = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        out.isTemplate = false
        out.accessibilityDescription = image.accessibilityDescription
        return out
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let t = TooltipFormatter.menu(reading: reading, now: Date())
        func info(_ s: String) {
            let item = NSMenuItem(title: s, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        info(t.left)
        info(t.right)
        if let hint = t.rightHint { info(hint) }
        info(t.updated)
        menu.addItem(.separator())

        let r = NSMenuItem(title: "Refresh Now", action: #selector(refresh), keyEquivalent: "r")
        r.target = self
        menu.addItem(r)
        let l = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        l.target = self
        l.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(l)
        menu.addItem(.separator())
        let q = NSMenuItem(title: "Quit Keyboard Battery", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(q)
    }

    // MARK: Login item

    private var skipLoginItem: Bool {
        CommandLine.arguments.contains("--no-login-item")
            || ProcessInfo.processInfo.environment["KB_NO_LOGIN_ITEM"] == "1"
    }

    private func registerLoginItemOnFirstLaunch() {
        let key = "didRegisterLoginItem"
        guard !skipLoginItem, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        do { try SMAppService.mainApp.register() } catch {
            log.error("login item register failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            log.error("login item toggle failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Notifications

    private func setUpNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            log.info("notification permission granted=\(granted, privacy: .public) error=\(error?.localizedDescription ?? "none", privacy: .public)")
        }
    }

    private func notifyLow(half: Half, level: Int) {
        let content = UNMutableNotificationContent()
        content.title = LowBatteryMonitor.title
        content.body = LowBatteryMonitor.body(half: half, level: level)
        let request = UNNotificationRequest(identifier: "low-\(half.name)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { log.error("notify failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
