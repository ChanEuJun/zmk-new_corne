import BatteryCore
import CoreBluetooth
import Foundation
import os

let log = Logger(subsystem: "com.local.keyboardbattery", category: "app")

enum BluetoothStatus: Sendable, Equatable {
    case unknown, poweredOn, off, unauthorized, unsupported
}

enum ReadOutcome {
    case success(BatteryReading)
    case notFound
    case failed(String)
}

/// Reads the keyboard's battery over GATT. Everything runs on the main queue
/// (the CBCentralManager is created with `queue: .main`).
@MainActor
final class BatteryReader: NSObject {
    static let batteryService = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")
    static let userDescription = CBUUID(string: "2901")
    /// 15 s per spec. The `readTimeoutSeconds` UserDefaults key overrides it (testing only).
    static var timeout: Duration {
        let v = UserDefaults.standard.double(forKey: "readTimeoutSeconds")
        return v > 0 ? .milliseconds(Int(v * 1000)) : .seconds(15)
    }

    private struct Entry {
        let characteristic: CBCharacteristic
        var description: String?
        var level: UInt8?
    }

    var onStatusChange: ((BluetoothStatus) -> Void)?
    private(set) var status: BluetoothStatus = .unknown

    private var manager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var entries: [Entry] = []
    private var pending = 0
    private var completion: ((ReadOutcome) -> Void)?
    private var timeoutTask: Task<Void, Never>?
    private var generation = 0

    var isReading: Bool { completion != nil }

    func start() {
        guard manager == nil else { return }
        manager = CBCentralManager(delegate: self, queue: .main)
    }

    private var nameMatch: String {
        let custom = UserDefaults.standard.string(forKey: "deviceNameMatch") ?? ""
        return (custom.isEmpty ? "Corne" : custom).lowercased()
    }

    /// Starts a read. Returns false if one is already running or Bluetooth isn't ready.
    @discardableResult
    func read(_ completion: @escaping (ReadOutcome) -> Void) -> Bool {
        guard !isReading, let manager, status == .poweredOn else { return false }
        self.completion = completion
        entries = []
        pending = 0
        peripheral = nil
        generation += 1
        let gen = generation

        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.timeout)
            guard !Task.isCancelled else { return }
            self?.timedOut(generation: gen)
        }

        let candidates = manager.retrieveConnectedPeripherals(withServices: [Self.batteryService])
        log.info("connected peripherals with 180F: \(candidates.map { $0.name ?? "?" }.joined(separator: ", "), privacy: .public)")
        let needle = nameMatch
        guard let found = candidates.first(where: { ($0.name ?? "").lowercased().contains(needle) }) else {
            finish(.notFound)
            return true
        }
        peripheral = found
        found.delegate = self
        log.info("connecting to \(found.name ?? "?", privacy: .public)")
        manager.connect(found, options: nil)
        return true
    }

    private func timedOut(generation gen: Int) {
        guard gen == generation, isReading else { return }
        log.error("read timed out")
        finish(.failed("timed out"))
    }

    private func finish(_ outcome: ReadOutcome) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let p = peripheral, let manager {
            // Drops only our handle; macOS keeps the keyboard connected.
            manager.cancelPeripheralConnection(p)
        }
        peripheral = nil
        let done = completion
        completion = nil
        generation += 1
        done?(outcome)
    }

    private func decrement() {
        pending -= 1
        if pending <= 0, isReading { complete() }
    }

    private func complete() {
        let raw = entries.compactMap { e -> (description: String?, value: UInt8)? in
            guard let v = e.level else { return nil }
            return (e.description, v)
        }
        for e in entries {
            log.info("0x2A19 description=\(e.description ?? "<none>", privacy: .public) level=\(e.level.map(String.init) ?? "nil", privacy: .public)")
        }
        let reading = labelHalves(characteristics: raw)
        log.info("read ok: left=\(reading.left.map(String.init) ?? "nil", privacy: .public) right=\(reading.right.map(String.init) ?? "nil", privacy: .public) rightReported=\(reading.rightReported, privacy: .public)")
        finish(raw.isEmpty ? .failed("no battery values read") : .success(reading))
    }

    private func index(of c: CBCharacteristic) -> Int? {
        entries.firstIndex { $0.characteristic === c }
    }
}

extension BatteryReader: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            let new: BluetoothStatus
            switch state {
            case .poweredOn: new = .poweredOn
            case .poweredOff: new = .off
            case .unauthorized: new = .unauthorized
            case .unsupported: new = .unsupported
            default: new = .unknown
            }
            log.info("bluetooth state: \(String(describing: new), privacy: .public)")
            status = new
            if new != .poweredOn, isReading { finish(.failed("bluetooth \(new)")) }
            onStatusChange?(new)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        nonisolated(unsafe) let peripheral = peripheral
        MainActor.assumeIsolated {
            guard isReading else { return }
            log.info("connected; discovering services")
            peripheral.discoverServices([Self.batteryService])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let msg = error?.localizedDescription ?? "none"
        MainActor.assumeIsolated {
            // Also fires after our own cancelPeripheralConnection, when no read is active.
            guard isReading else { return }
            log.error("peripheral disconnected mid-read: \(msg, privacy: .public)")
            finish(.failed("disconnected: \(msg)"))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let msg = error?.localizedDescription ?? "unknown"
        MainActor.assumeIsolated {
            log.error("connect failed: \(msg, privacy: .public)")
            if isReading { finish(.failed("connect failed: \(msg)")) }
        }
    }
}

extension BatteryReader: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        nonisolated(unsafe) let peripheral = peripheral
        let failure = error?.localizedDescription
        MainActor.assumeIsolated {
            guard isReading else { return }
            if let failure { return finish(.failed("service discovery: \(failure)")) }
            let services = (peripheral.services ?? []).filter { $0.uuid == Self.batteryService }
            log.info("found \(services.count, privacy: .public) battery service(s)")
            if services.isEmpty { return finish(.failed("no battery service")) }
            pending = services.count
            for s in services { peripheral.discoverCharacteristics([Self.batteryLevel], for: s) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        nonisolated(unsafe) let peripheral = peripheral
        nonisolated(unsafe) let service = service
        let hadError = error != nil
        MainActor.assumeIsolated {
            guard isReading else { return }
            let chars = hadError ? [] : (service.characteristics ?? []).filter { $0.uuid == Self.batteryLevel }
            for c in chars {
                entries.append(Entry(characteristic: c))
                pending += 2 // value read + descriptor discovery
                peripheral.readValue(for: c)
                peripheral.discoverDescriptors(for: c)
            }
            decrement()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        nonisolated(unsafe) let characteristic = characteristic
        let byte = error == nil ? characteristic.value?.first : nil
        MainActor.assumeIsolated {
            guard isReading, let i = index(of: characteristic), entries[i].level == nil else { return }
            if let byte { entries[i].level = byte }
            decrement()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        nonisolated(unsafe) let peripheral = peripheral
        nonisolated(unsafe) let characteristic = characteristic
        MainActor.assumeIsolated {
            guard isReading else { return }
            let cuds = (characteristic.descriptors ?? []).filter { $0.uuid == Self.userDescription }
            for d in cuds {
                pending += 1
                peripheral.readValue(for: d)
            }
            decrement()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: Error?) {
        nonisolated(unsafe) let descriptor = descriptor
        let text: String? = {
            if let s = descriptor.value as? String { return s }
            if let d = descriptor.value as? Data { return String(decoding: d, as: UTF8.self) }
            return nil
        }()
        nonisolated(unsafe) let characteristic = descriptor.characteristic
        MainActor.assumeIsolated {
            guard isReading else { return }
            if let characteristic, let i = index(of: characteristic), error == nil {
                entries[i].description = text
            }
            decrement()
        }
    }
}
