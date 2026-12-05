# Known issue: both nice!view screens are blank (hardware fault)

**Status:** open. Probably a hardware fault. I'm asking the seller whether there is a fix or a replacement.
**First noticed:** before 2026-12-03. Investigated 2026-12-03.

## Symptoms

- Neither screen shows anything, on either half.
- Everything else works: typing, the split link between halves, Bluetooth, the knob and the joystick.
- The screens worked when the keyboard was new. Then one day I connected the keyboard and turned it on, and both were blank. I hadn't flashed new firmware just before that.

## Conclusion

The firmware drives the screens correctly, so the fault is almost certainly in the hardware: the screens, their sockets or the pins. Firmware can't detect whether a nice!view actually received an image, so this can't be proven from software. But every check that software can make passed (see below).

Likely causes, most likely first:

1. A damaged nice!view panel. Both screens may have been damaged together, for example by pressure from a case or cover.
2. A loose or broken connection between a screen and its socket header, such as a bent pin, a half-inserted header or a cracked solder joint.

## What was tested

| # | Test | Result |
|---|---|---|
| 1 | Flashed `settings_reset` and then the normal firmware to both halves | Halves pair and type normally. Screens still blank. |
| 2 | Checked the GitHub Actions build logs for the display code | `CONFIG_ZMK_DISPLAY` and the nice!view driver are compiled into **both** halves. |
| 3 | Checked the generated devicetree (SPI bus, display pins) | Matches the original upstream repo and stock ZMK `nice_view`. |
| 4 | Compared the custom `nice_view_bunny` screen code with stock ZMK nice!view code, line by line | The left screen uses the same code path as stock. Nothing missing. |
| 5 | Found that the screens share a switched power rail with the RGB LEDs. `CONFIG_ZMK_RGB_UNDERGLOW_EXT_POWER=y` cut screen power whenever RGB was off | Fixed: RGB disabled, and the rail is now controlled by **SYS + H** (`&ext_power EP_TOG`). Screens **still** blank after toggling it, both tap and hold. |
| 6 | Debug build #1: left half with USB logging (`zmk-usb-logging` snippet), log read over `/dev/cu.usbmodem*` | Display driver initialised with **no errors**. Full 160×68 frames are written to the screen. |
| 7 | Debug build #2: logs `ext_power` state every 2 s and forces it **on** 10 s after boot | Log: `POWERDBG ... ready=1 ext_power=1`. Power was on from startup and stayed on. Forcing it on changed nothing on screen. |
| 8 | Checked the screen under bright light (a nice!view has no backlight, so it can look blank in a dim room) | Still blank. |
| 9 | Reseated the screens with the keyboard off (lifted, then pressed back evenly) and checked for bent pins | Still blank. |

All debug code and the temporary debug build were removed afterwards (commits `212e36e`, `6ccb06c`). The normal firmware was flashed back.

### Relevant commits

- `137d3f3`: keep screens powered when RGB is off
- `b160f31`: disable RGB, add the screen on/off key (SYS + H)
- `31dd94b`, `8089079`: temporary USB-logging and power-debug builds (since removed)

## What to ask the seller

- Is this a known fault with this batch of nice!view screens or with the screen sockets on the Eyelash Corne?
- Can they replace the screens, or the whole board, under warranty?
- Is there a known reseat or repair procedure?

## If the screens get replaced

Replacement nice!views plug into the same socket and should work with this firmware unchanged. After fitting them:

1. Flash the normal firmware to both halves.
2. Press **SYS + H** if a screen stays blank. Screen power is a saved toggle and may have been saved as off.

Until then, check battery levels from the Mac instead (see "Checking battery" in the README).
