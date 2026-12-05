# Keyboard Battery

Menu bar app showing the battery level of both Eyelash Corne halves. See SPEC.md.

## Build and test

    swift test
    ./build.sh          # produces KeyboardBattery.app (ad-hoc signed)

## Install / uninstall

    ./install.sh        # copies to ~/Applications and launches; registers launch at login on first run
    # uninstall: untick "Launch at Login" in the menu, quit, then
    rm -rf ~/Applications/KeyboardBattery.app

## Options

- `open KeyboardBattery.app --args --no-login-item` (or env `KB_NO_LOGIN_ITEM=1`) skips the first-launch login-item registration (for testing).
- `defaults write com.local.keyboardbattery deviceNameMatch "Name"` matches a different keyboard name (default: `Corne`).

## Troubleshooting

- Logs: `/usr/bin/log show --last 5m --info --predicate 'subsystem == "com.local.keyboardbattery"'`
- Dimmed icon + "Bluetooth permission needed": allow it in System Settings > Privacy & Security > Bluetooth.
- "Keyboard not connected": wake the keyboard (press a key); macOS must hold the connection.
- Right half "not reported": flash the left half with the battery proxy options, then remove and re-pair the keyboard in macOS Bluetooth settings.
