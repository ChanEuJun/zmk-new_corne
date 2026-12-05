# Keyboard Battery: menu bar app spec

A small native macOS menu bar app that shows the battery level of both halves of the Eyelash Corne. The keyboard's screens are broken, so this is the only way to see battery.

Reference implementation of the Bluetooth logic, already tested on this Mac against the real keyboard: `tools/check_battery.py` (Python + pyobjc CoreBluetooth). Port its approach to Swift. Read it first.

## Platform and tooling

- macOS 26 (Apple silicon). Swift 6.3 from Xcode, built from the command line. **No Xcode project**: use a Swift package.
- Native Swift with AppKit (`NSStatusItem`), CoreBluetooth, UserNotifications and ServiceManagement. No third-party dependencies.
- Location: `tools/battery-menubar/` in this repo.

## Layout

```
tools/battery-menubar/
  Package.swift
  Sources/BatteryCore/        pure logic, no AppKit/CoreBluetooth imports, fully unit-tested
  Sources/KeyboardBattery/    the app: AppKit status item + CoreBluetooth reader
  Tests/BatteryCoreTests/
  Resources/Info.plist
  build.sh                    builds release, assembles KeyboardBattery.app, ad-hoc codesigns
  install.sh                  copies the .app to ~/Applications and launches it
  README.md                   short: build, install, uninstall, troubleshooting
```

## Behaviour

### Menu bar icon (icon only, no text)

- SF Symbol `keyboard`, template image (follows light/dark menu bar).
- **Low** (any known half below 20%): the icon is tinted red (non-template).
- **Not connected, or Bluetooth off/denied:** the icon is drawn at about 40% opacity.

### Hover tooltip (`statusItem.button.toolTip`)

```
Left 91% · Right 85%
Updated 3 min ago
```

- A half with no reading shows `—`, for example `Left 91% · Right —`.
- Not connected: `Keyboard not connected` plus the last known values and their age, if there are any.
- Bluetooth off: `Bluetooth is off`. Permission denied: `Bluetooth permission needed (System Settings › Privacy & Security › Bluetooth)`.
- Refresh the tooltip text at least once a minute, so "Updated N min ago" stays correct between reads.

### Click menu

```
Left half     91%
Right half    85%            (or "not reported", see below)
Updated 3 min ago
─────────────
Refresh Now                  ⌘R
✓ Launch at Login
─────────────
Quit Keyboard Battery        ⌘Q
```

- The first three items are disabled (informational).
- If the right half is not reported (no "Peripheral 0" characteristic), its row reads `Right half    not reported`. A disabled sub-line below it reads `Flash left half with battery proxy, then re-pair`.

### Reading the battery

- Every **15 minutes**, at launch, when Bluetooth turns on, and on Refresh Now. Never run two reads at once: a refresh request during a read is ignored.
- Steps:
  1. Find the keyboard with `CBCentralManager.retrieveConnectedPeripherals(withServices: [CBUUID(string: "180F")])`, matching a name containing `Corne` (case-insensitive). Allow an override with the `deviceNameMatch` UserDefaults key. macOS already holds the HID connection. A normal scan will **not** find it.
  2. Connect, discover all `180F` services, then their `2A19` characteristics, then each characteristic's descriptors. Read the `2901` (User Description) descriptor if present, then read each `2A19` value. The value is 1 byte, 0–100.
  3. **Labelling:** a `2A19` with no `2901` descriptor is the **left** half (central). One whose description is `Peripheral 0` is the **right** half. Ignore any others.
  4. Then `cancelPeripheralConnection`. This only drops this app's handle; macOS keeps the keyboard connected.
- Overall timeout of 15 s per read. On timeout, keep the previous values, mark the read failed and log it, and don't crash.
- **Right half reporting 0:** ZMK reports 0 before it has a reading from the right half. Treat right == 0 as "no reading" (`—`), with no alert. Left == 0 is a real value.

### Low-battery notification

- Threshold **20%**. When a half's known level goes from ≥ 20 to < 20, post one `UNUserNotification`: title "Keyboard battery low", body "Right half at 18% — time to charge." The first reading after launch also fires if it's already below 20.
- Per half, re-arm only after the level reaches ≥ 25 (hysteresis), so values flickering around 19/20 don't spam notifications.
- Ask for notification permission on first launch. If it's denied, the red icon is the only warning.

### Launch at login

- `SMAppService.mainApp`. A menu checkbox shows and toggles the status. Register on first launch: default on, stored in UserDefaults so it only happens once.

### App bundle

- `LSUIElement = true` (no Dock icon). Bundle id `com.local.keyboardbattery`. `NSBluetoothAlwaysUsageDescription` = "Reads your keyboard's battery level."
- Minimum macOS 14. Ad-hoc signed (`codesign --force --deep -s -`).

## BatteryCore (pure, unit-tested)

Everything decidable without hardware lives here:

- `HalfLevel` / `BatteryReading` model (`left: Int?`, `right: Int?`, `rightReported: Bool`, `timestamp`).
- `labelHalves(characteristics: [(description: String?, value: UInt8)]) -> BatteryReading`: the labelling rules, including right == 0 → nil, values > 100 clamped or rejected, and unknown labels ignored.
- `LowBatteryMonitor`: the hysteresis state machine. It takes a reading and returns which halves should notify.
- `TooltipFormatter` / menu text: all the strings above, including relative age ("just now", "1 min ago", "3 min ago", "2 h ago"). Inject `now` so it can be tested.
- `IconState` from (connection state, reading): `normal`, `low` or `dimmed`.

Tests must cover every rule in this spec that lives in BatteryCore.

## Definition of done

- `swift build` and `swift test` pass with no warnings in `BatteryCore`.
- `./build.sh` produces a codesigned `KeyboardBattery.app` that launches. The icon appears, and with the keyboard connected the tooltip shows the left half's percentage. Right is `—` until the left half is reflashed.
- No force-unwraps or crashes on a missing device, Bluetooth off, or a timeout. All CoreBluetooth callbacks are handled on one queue, with Swift 6 concurrency correctness.
