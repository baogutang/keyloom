<p align="center">
  <img src="docs/assets/icon.png" width="112" alt="Keyloom icon">
</p>

<h1 align="center">Keyloom</h1>

<p align="center">
  A native macOS menu bar app and firmware add-on for the <b>NuPhy Kick75</b>.<br>
  Remap keys, set the lighting, record macros and watch the battery over the <b>cable, the 2.4G receiver or Bluetooth</b>.
</p>

<p align="center">
  <a href="https://baogutang.github.io/keyloom/">Website</a> ·
  <a href="README.zh-CN.md">中文说明</a> ·
  <a href="#install">Install</a> ·
  <a href="#how-the-wireless-link-works">How it works</a>
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111?logo=apple&logoColor=white">
  <img alt="Swift 6.2" src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white">
  <img alt="Firmware: QMK" src="https://img.shields.io/badge/firmware-QMK-6BA543">
  <a href="LICENSE"><img alt="License: MIT and GPL-2.0" src="https://img.shields.io/badge/license-MIT%20%2B%20GPL--2.0-3F63D8"></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/keys-dark.webp">
  <img alt="Keyloom's main window: a drawing of the Kick75 on top, the key picker below, battery and connection on the right" src="docs/assets/keys-light.webp">
</picture>

## Why Keyloom

The Kick75 is a lovely low-profile keyboard. Keyloom gives it a Mac app of its own:

- **Every connection.** Cable, 2.4G receiver and Bluetooth all get the full set: keys on all 8 layers, lighting, macros, backups and battery. No drivers, and nothing on the receiver or the wireless module is changed.
- **Battery in the menu bar.** A number and a coloured light that starts to blink as the battery runs low, and breathes while charging. Details below.
- **Looks like the keyboard.** The main window draws your Kick75 and is laid out like NuPhy's own configurator, so its categories and terms are the ones you already know.
- **Hard to get wrong.** Keyloom backs up the keyboard on first connect, before the first change of every session and before every restore. Over the air the firmware refuses anything that could wipe the keyboard or reveal what you type.
- **Fast where it can be.** Measured on a Kick75: a full read takes 0.4 s over the cable. Over the air the first full read takes about 40 s, and after that about 1 s, because Keyloom checks the keyboard's checksums before reading anything again.

> [!NOTE]
> Keyloom is an independent project. It is not made, endorsed or supported by NuPhy. The interface is in Simplified Chinese for now.

## The menu bar light

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/status-dark.webp">
  <img alt="Menu bar states: green above 50%, yellow 21–50%, orange blinking every 2 s at 11–20%, red blinking every second at 10% or less, a breathing bolt while charging, grey when the reading is old" src="docs/assets/status-light.webp" width="640">
</picture>

| Battery | Light |
| --- | --- |
| 51% and up | Green, steady |
| 21–50% | Yellow, steady |
| 11–20% | Orange, blinks every 2 s |
| 10% or less | Red, blinks every second |
| Charging | Green bolt, slowly breathing |
| Reading older than 10 min | Grey number |

The icon in front of the number shows the connection: a plug, the 2.4G receiver or Bluetooth. Click it for a panel with the details, **Open Keyloom** and **Launch at login**.

Other tools can read the same status from `~/Library/Application Support/Keyloom/status.json`. For example, a SketchyBar or Übersicht widget can use `link`, `percent`, `power` and `read_at`.

## What you can change

| | |
| --- | --- |
| <img src="docs/assets/lights-dark.webp" alt="Lighting page" width="420"> | **Lighting.** Every backlight effect, plus brightness, speed and colour (with HEX). The keyboard follows as you drag, and the change is saved when you stop for a second. |
| <img src="docs/assets/macros-light.webp" alt="Macro page" width="420"> | **Macros.** 16 macros sharing 2,384 bytes. Record them by typing, or build them step by step: hold, tap, release, wait and type text. |
| <img src="docs/assets/backups-light.webp" alt="Backup page" width="420"> | **Backup and restore.** Automatic and manual backups as plain JSON files. Keyloom keeps the 30 newest automatic ones and moves older ones to the Trash. |

**Keys.** All 8 layers: Mac, Mac+Fn, Win, Win+Fn, side light and three spare layers. The functions are grouped the way NuPhy groups them: basic, more keys, media, lighting, layers, connection and system, macros and mouse. Add modifiers to any key, or give it a second job while it is held. You can search for a function in English or Chinese ("space", "cmd", "音量"), and **⌘Z** undoes a change.

## Install

There is no signed download yet, so you build Keyloom yourself. It takes a few minutes.

**You need:**

- A Mac with **macOS 26** or later
- **Xcode 26**, or the Command Line Tools with the macOS 26 SDK (Swift 6.2)
- A **NuPhy Kick75** (ANSI) with the Keyloom firmware, to use 2.4G, Bluetooth and the battery. Without it, Keyloom can still change the keys, lighting and macros over the cable, because NuPhy's firmware speaks VIA.

**Steps:**

1. Build the app:

   ```sh
   git clone https://github.com/baogutang/keyloom.git
   cd keyloom
   sh Scripts/build.sh          # makes dist/Keyloom.app
   ditto dist/Keyloom.app ~/Applications/Keyloom.app
   open ~/Applications/Keyloom.app
   ```

2. For 2.4G and Bluetooth, allow Keyloom under **System Settings → Privacy & Security → Input Monitoring** (Keyloom has a button that opens it). Keyloom needs this to read the one reserved byte of the keyboard's reports; see [Privacy](#privacy).

3. Put the Keyloom firmware on the keyboard, as described below.

## The firmware

[`Firmware/`](Firmware) adds a small module to [NuPhy's published QMK source](https://github.com/nuphy-src/qmk_firmware/tree/nuphy-keyboards) for the Kick75 (version 1.0.6):

- **`keyloom.c`** is the wireless link described below. It also pushes battery and connection status, and starts a watchdog that restarts the keyboard within 4 s if it ever hangs. Keyloom shows how often that has happened.
- **`debounce_v105.c`** brings back the key debounce of the factory 1.0.5 firmware. The published 1.0.6 source sets `debounce` to 0 with no other filtering, which makes keys chatter.
- **`nuphy-kick75-1.0.6.patch`** connects both to NuPhy's `ansi.c`, `rf.c` and `rules.mk`.

### Build

You need the QMK toolchain (`arm-none-eabi-gcc` and the QMK Python packages).

```sh
git clone -b nuphy-keyboards https://github.com/nuphy-src/qmk_firmware.git
cd qmk_firmware
git checkout f1856912d603800eaca227ae2e1c5c8548fdf261
git submodule update --init --recursive
git apply ../keyloom/Firmware/nuphy-kick75-1.0.6.patch
cp ../keyloom/Firmware/{keyloom.c,keyloom.h,debounce_v105.c} keyboards/nuphy/kick75/ansi/
make SKIP_GIT=yes nuphy/kick75/ansi:via   # makes nuphy_kick75_ansi_via.bin
```

### Flash

> [!WARNING]
> Flashing a keyboard always carries some risk, and it is at your own risk. Every new build also resets the keymap, lighting and macros. **Back up in Keyloom first**, then restore the backup afterwards.

1. In Keyloom, open **备份与恢复** (Backup and restore) and click **现在备份** (Back up now).
2. Leave the mode switch on the cable position, not off. Unplug the cable, hold **Esc** and plug the cable back in. The keyboard shows up as an STM32 DFU device (`0483:df11`).
3. Flash it:

   ```sh
   dfu-util -d 0483:df11 -a 0 -s 0x08000000 -D nuphy_kick75_ansi_via.bin
   ```

4. When dfu-util says the download is done, unplug the cable and plug it back in.
5. Open Keyloom again and restore the backup you made in step 1.

## How the wireless link works

The 2.4G receiver and the Bluetooth link carry only standard keyboard reports. Keyloom uses two parts of those reports that normal typing leaves alone:

- **Mac to keyboard:** the LED output report, the one that turns the Caps Lock light on. The wireless module passes it to the keyboard's main chip. Over 2.4G only three of its bits get through, so every change of the value carries one base-7 digit. Over Bluetooth all eight get through, giving seven data bits per change. The keyboard acknowledges each change before the Mac sends the next one.
- **Keyboard to Mac:** the reserved byte of the keyboard input report, framed with parity and a CRC-16.

```mermaid
sequenceDiagram
    participant App as Keyloom (Mac)
    participant Link as Receiver or Bluetooth
    participant KB as Kick75 (Keyloom firmware)
    App->>Link: LED report (Num, Scroll, Num opens a session)
    Link->>KB: LED bits
    KB-->>App: reserved byte: acknowledgement
    App->>Link: VIA request, one symbol per LED change
    KB-->>App: reserved byte: reply frame with CRC-16
    Note over KB: Caps Lock keeps its real state on the keyboard while a session is open
```

The firmware runs the same VIA commands the cable uses, so everything Keyloom can do over the cable it can also do over the air. A Caps Lock press in the middle of a frame only garbles that frame: the keyboard waits for a pause and Keyloom sends it again. The tests below cover this case.

## Privacy

- Keyloom makes no network connections and has no analytics.
- Input Monitoring lets an app read keystrokes. Keyloom reads only the reserved byte of each report, never the keys.
- Over the air, the firmware refuses to say which keys are pressed. It also refuses to reset the keymap, wipe its settings or jump to the bootloader.

## Development

```sh
sh Scripts/test.sh     # unit tests, plus the tunnel against the real firmware code
sh Scripts/build.sh    # release build in dist/Keyloom.app
```

`Tests/FirmwareSim` compiles `Firmware/keyloom.c` unchanged against a model of the wireless module and the radio. The tunnel tests then run against it in real time: 2.4G, Bluetooth with lost reports, a Caps Lock press mid-frame and a sleeping keyboard.

On a real keyboard, the app can check itself:

```sh
~/Applications/Keyloom.app/Contents/MacOS/Keyloom --check         # reads only
~/Applications/Keyloom.app/Contents/MacOS/Keyloom --check-write   # backs up, writes, puts everything back
```

| Folder | What is in it |
| --- | --- |
| `Sources/KeyloomCore` | Keycodes, the keyboard model, macros, battery display, link protocol |
| `Sources/KeyloomDevice` | HID access: VIA over the cable, the tunnel over 2.4G and Bluetooth |
| `Sources/Keyloom` | The SwiftUI app and the menu bar item |
| `Firmware` | The firmware module and the patch for NuPhy's source |
| `Tests` | Swift Testing suites and the firmware simulator |

## FAQ

**Keyloom says the keyboard is asleep.** Over 2.4G and Bluetooth the keyboard sleeps after a few idle minutes, and only a key press wakes it. Press any key and Keyloom carries on by itself.

**Why is there no new battery number on the cable?** While the mode switch is on the cable, the wireless module does not measure the battery. Keyloom shows the last reading from before, with the charging bolt.

**Fn+1…4 do nothing.** The link keys work only with the mode switch on the wireless position.

**Does it work with other NuPhy keyboards?** Only the Kick75 ANSI for now. Boards built on the same NuPhy source should be close; pull requests are welcome.

## Acknowledgements

[QMK](https://qmk.fm) and [VIA](https://caniusevia.com) for the firmware and protocol Keyloom builds on, and NuPhy for publishing the Kick75 source.

## License

The app is under the [MIT License](LICENSE). The firmware files in [`Firmware/`](Firmware) are part of a QMK firmware and are under the [GNU GPL v2.0 or later](Firmware/LICENSE).

NuPhy and Kick75 are trademarks of their owner and are used here only to say which keyboard Keyloom works with.
