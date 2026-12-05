#!/usr/bin/env python3
"""Print the battery level of both halves of the Eyelash Corne (ZMK split) on macOS.

Usage (from the repo root, keyboard connected to this Mac over Bluetooth):

    myenv/bin/python tools/check_battery.py            # default: device name contains "Corne"
    myenv/bin/python tools/check_battery.py --name Foo # match a different device name
    myenv/bin/python tools/check_battery.py --verbose  # dump every battery characteristic found

One-time setup:

    myenv/bin/pip install pyobjc-framework-CoreBluetooth

The first run makes macOS ask whether your terminal app may use Bluetooth; allow it
(System Settings > Privacy & Security > Bluetooth).

How it works
------------
macOS already holds the BLE connection to the keyboard, so a normal BLE scan does not
see it. CoreBluetooth's retrieveConnectedPeripheralsWithServices: returns peripherals
that are already connected to the system, and our app can then open its own "virtual"
connection and read GATT, without disturbing typing.

ZMK exposes:
  * Battery Service 0x180F / Battery Level 0x2A19 for the central (LEFT half), no
    user-description descriptor.
  * With CONFIG_ZMK_SPLIT_BLE_CENTRAL_BATTERY_LEVEL_PROXY=y, a second 0x180F service
    whose 0x2A19 characteristic(s) carry a User Description (0x2901) of
    "Peripheral 0", "Peripheral 1", ... (app/src/split/bluetooth/central_bas_proxy.c).
    On this keyboard Peripheral 0 is the RIGHT half.
"""

from __future__ import annotations

import argparse
import sys
import time

try:
    import objc
    from CoreBluetooth import (
        CBCentralManager,
        CBUUID,
        CBManagerStatePoweredOn,
        CBManagerStatePoweredOff,
        CBManagerStateUnauthorized,
        CBManagerStateUnsupported,
    )
    from Foundation import NSObject, NSRunLoop, NSDate, NSDefaultRunLoopMode
except ImportError:
    sys.stderr.write(
        "Missing dependency. Install it into the repo venv with:\n"
        "    myenv/bin/pip install pyobjc-framework-CoreBluetooth\n"
        "then run:  myenv/bin/python tools/check_battery.py\n"
    )
    sys.exit(2)

BAS_SERVICE = CBUUID.UUIDWithString_("180F")
BATTERY_LEVEL = CBUUID.UUIDWithString_("2A19")
HID_SERVICE = CBUUID.UUIDWithString_("1812")
CUD_DESCRIPTOR = "2901"

# ZMK proxy index -> label. The Eyelash Corne has a single peripheral (right half).
PERIPHERAL_LABELS = {"Peripheral 0": "Right half"}


class BatteryReader(NSObject):
    def initWithName_verbose_(self, name, verbose):
        self = objc.super(BatteryReader, self).init()
        if self is None:
            return None
        self.name = name.lower()
        self.verbose = verbose
        self.done = False
        self.error = None
        self.peripheral = None
        self.device_name = None
        self.pending = 0  # outstanding GATT operations
        self.readings = []  # dicts: order, service_index, cud, level
        self.manager = CBCentralManager.alloc().initWithDelegate_queue_(self, None)
        return self

    # ---- helpers -------------------------------------------------------
    @objc.python_method
    def log(self, msg):
        if self.verbose:
            print(f"  [debug] {msg}")

    @objc.python_method
    def finish(self, error=None):
        if error and not self.error:
            self.error = error
        self.done = True

    @objc.python_method
    def dec(self):
        self.pending -= 1
        if self.pending <= 0:
            self.finish()

    # ---- CBCentralManagerDelegate --------------------------------------
    def centralManagerDidUpdateState_(self, central):
        state = central.state()
        if state == CBManagerStatePoweredOn:
            found = {}
            for svc in (BAS_SERVICE, HID_SERVICE):
                for p in central.retrieveConnectedPeripheralsWithServices_([svc]) or []:
                    found[str(p.identifier())] = p
            names = [str(p.name()) for p in found.values()]
            self.log(f"connected BLE peripherals: {names}")
            match = [p for p in found.values() if p.name() and self.name in str(p.name()).lower()]
            if not match:
                self.finish(
                    f"No connected Bluetooth device whose name contains '{self.name}'. "
                    f"Connected BLE devices seen: {names or 'none'}.\n"
                    "Make sure the keyboard is on, connected to this Mac, and awake "
                    "(press a key)."
                )
                return
            self.peripheral = match[0]
            self.device_name = str(self.peripheral.name())
            self.peripheral.setDelegate_(self)
            self.log(f"connecting to {self.device_name}")
            central.connectPeripheral_options_(self.peripheral, None)
        elif state == CBManagerStateUnauthorized:
            self.finish(
                "Bluetooth access denied for this terminal app. Allow it in "
                "System Settings > Privacy & Security > Bluetooth, then re-run."
            )
        elif state == CBManagerStatePoweredOff:
            self.finish("Bluetooth is turned off.")
        elif state == CBManagerStateUnsupported:
            self.finish("Bluetooth LE is not supported on this Mac.")
        # Unknown / Resetting: wait for the next update.

    def centralManager_didConnectPeripheral_(self, central, peripheral):
        self.log("connected; discovering battery services")
        peripheral.discoverServices_([BAS_SERVICE])

    def centralManager_didFailToConnectPeripheral_error_(self, central, peripheral, error):
        self.finish(f"Could not connect to {self.device_name}: {error}")

    # ---- CBPeripheralDelegate ------------------------------------------
    def peripheral_didDiscoverServices_(self, peripheral, error):
        if error:
            self.finish(f"Service discovery failed: {error}")
            return
        services = [s for s in (peripheral.services() or []) if s.UUID() == BAS_SERVICE]
        self.log(f"found {len(services)} Battery Service(s)")
        if not services:
            self.finish("Keyboard exposes no Battery Service (0x180F).")
            return
        self.pending = len(services)
        for s in services:
            peripheral.discoverCharacteristics_forService_([BATTERY_LEVEL], s)

    def peripheral_didDiscoverCharacteristicsForService_error_(self, peripheral, service, error):
        chars = [] if error else [c for c in (service.characteristics() or []) if c.UUID() == BATTERY_LEVEL]
        for c in chars:
            r = {
                "order": len(self.readings),
                "service": str(service),
                "cud": None,
                "level": None,
                "char": c,
            }
            self.readings.append(r)
            self.pending += 2  # value read + descriptor discovery
            peripheral.readValueForCharacteristic_(c)
            peripheral.discoverDescriptorsForCharacteristic_(c)
        self.dec()

    @objc.python_method
    def _reading(self, characteristic):
        for r in self.readings:
            if r["char"] is characteristic or r["char"] == characteristic:
                return r
        return None

    def peripheral_didUpdateValueForCharacteristic_error_(self, peripheral, characteristic, error):
        r = self._reading(characteristic)
        if r is not None and r["level"] is None:
            data = characteristic.value()
            if not error and data is not None and data.length() >= 1:
                r["level"] = bytes(data)[0]
            else:
                r["level"] = f"read error: {error}"
            self.dec()

    def peripheral_didDiscoverDescriptorsForCharacteristic_error_(self, peripheral, characteristic, error):
        cuds = [d for d in (characteristic.descriptors() or [])
                if str(d.UUID().UUIDString()).upper() in (CUD_DESCRIPTOR, "00002901-0000-1000-8000-00805F9B34FB")]
        for d in cuds:
            self.pending += 1
            peripheral.readValueForDescriptor_(d)
        self.dec()

    def peripheral_didUpdateValueForDescriptor_error_(self, peripheral, descriptor, error):
        r = self._reading(descriptor.characteristic())
        if r is not None and not error and descriptor.value() is not None:
            v = descriptor.value()
            r["cud"] = str(v) if not hasattr(v, "bytes") else bytes(v).decode("utf-8", "replace")
        self.dec()


def run(name: str, timeout: float, verbose: bool) -> int:
    reader = BatteryReader.alloc().initWithName_verbose_(name, verbose)
    deadline = time.monotonic() + timeout
    loop = NSRunLoop.currentRunLoop()
    while not reader.done and time.monotonic() < deadline:
        loop.runMode_beforeDate_(NSDefaultRunLoopMode, NSDate.dateWithTimeIntervalSinceNow_(0.1))

    if reader.peripheral is not None:
        # Drops only our app's virtual connection; macOS keeps the keyboard connected.
        reader.manager.cancelPeripheralConnection_(reader.peripheral)

    if reader.error:
        print(f"Error: {reader.error}")
        return 1
    if not reader.done and not reader.readings:
        print(
            f"Timed out after {timeout:.0f}s without reading the battery. Is the keyboard "
            "connected to this Mac and awake? Try again, or use --timeout 20 --verbose."
        )
        return 1

    if verbose:
        for r in reader.readings:
            print(f"  [debug] 0x2A19 #{r['order']}: level={r['level']} description={r['cud']!r}")

    left = [r for r in reader.readings if not r["cud"]]
    proxied = [r for r in reader.readings if r["cud"]]

    def fmt(level):
        return f"{level}%" if isinstance(level, int) else str(level or "no value")

    print(f"{reader.device_name or 'Keyboard'} battery:")
    if left:
        print(f"  Left half  (central):    {fmt(left[0]['level'])}")
    else:
        print("  Left half  (central):    not reported")

    if not proxied:
        print(
            "  Right half (peripheral): not reported -- the left half's firmware does not\n"
            "      proxy it. Flash the left half with CONFIG_ZMK_SPLIT_BLE_CENTRAL_BATTERY_LEVEL_FETCHING=y\n"
            "      and CONFIG_ZMK_SPLIT_BLE_CENTRAL_BATTERY_LEVEL_PROXY=y. If it is already flashed,\n"
            "      remove the keyboard in macOS Bluetooth settings and pair it again so macOS\n"
            "      re-reads the GATT services."
        )
    for r in proxied:
        label = PERIPHERAL_LABELS.get(r["cud"], r["cud"])
        level = r["level"]
        note = ""
        if level == 0:
            note = "  (0 usually means the right half is off/disconnected or not reported yet)"
        print(f"  {label + ' (peripheral):':<25}{fmt(level)}{note}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Read battery levels of both ZMK split halves on macOS.")
    ap.add_argument("--name", default="Corne", help="substring of the keyboard's Bluetooth name (default: Corne)")
    ap.add_argument("--timeout", type=float, default=10.0, help="seconds to wait before giving up (default: 10)")
    ap.add_argument("--verbose", "-v", action="store_true", help="print debug details")
    args = ap.parse_args()
    if sys.platform != "darwin":
        print("This script only works on macOS (uses CoreBluetooth).")
        return 2
    return run(args.name, args.timeout, args.verbose)


if __name__ == "__main__":
    sys.exit(main())
