# Kysona M600 for macOS

Native macOS port (Swift + SwiftUI + IOKit) of the Windows **"KYSOAN Gaming Mouse"** configuration tool (v1.0.0.4)
for the **Kysona M600** and the other models in the same package (Aztec, M511, M600 V2). It follows the
[Linux port](https://github.com/gsllucas/kysona-m600-linux): same protocol, flash layout, vendor data files and
configuration file format. No driver or kernel extension is needed, and no macOS permission is requested: the app
only opens the receiver's vendor command interface (usage page `0xFFxx`), never its keyboard/mouse interfaces.

[Leia em português](README.pt-BR.md)

| Buttons | DPI / Sensor |
|---|---|
| ![Buttons](docs/screenshots/buttons.png) | ![DPI and sensor](docs/screenshots/performance.png) |

> Unofficial project, not affiliated with or endorsed by Kysona/Compx. Tested with a Kysona M600
> (`3554:f57c`, mouse firmware v1.15, receiver v1.11) on macOS 26. The app writes to the mouse's flash memory.

## Features

Everything the Windows software does, as in the Linux port: button remapping (clicks, DPI loop/+/−, scrolling,
media keys, combos of up to 3 keys, fire key, polling switch, DPI lock, macros, disabled) with the "keep one left
click" protection; debounce time; DPI stages (1–6, 50–32000) with colours; polling rate (125–1000 Hz on the 1K
receiver); LOD, LP/HP mode, motion sync, angle snapping, ripple control, peak performance; DPI light effect,
brightness and speed; macro library (record keyboard/mouse, automatic delays, edit, cycle modes, import/export);
profiles 1–4, long-distance mode, pairing, factory reset; battery, firmware versions; export/import of the
configuration; English, 한국어, 简体中文 and Português (Brasil).

macOS specifics: a menu bar item (battery, DPI, polling rate, profile switch) and a login item. Launched at login the
app stays in the menu bar only; the window opens from the menu bar or by opening the app again.

## Build and install

Requires Xcode 15+ (Swift 5.10) and macOS 14+.

```bash
git clone https://github.com/gsllucas/kysona-m600-macos.git
cd kysona-m600-macos

scripts/build-app.sh     # dist/Kysona M600.app (release, ad-hoc signed)
scripts/install.sh       # copies it to /Applications, registers the login item and opens it
```

Start at login can be toggled in Settings → "Run On System Boot" or from the command line:

```bash
"/Applications/Kysona M600.app/Contents/MacOS/KysonaM600" --enable-autostart   # or --disable-autostart
```

## Tests

```bash
swift test                                   # protocol, flash map, DPI, catalog, languages, bindings, storage
.build/debug/kysona-hwtest --read            # read-only report from the connected mouse
.build/debug/kysona-hwtest --full hwtest-backups   # backs up the flash, writes and re-reads every feature, restores
.build/debug/kysona-hwtest --controller      # the app's asynchronous path, plus live events from the mouse
.build/debug/kysona-hwtest --restore hwtest-backups/<file>.bin   # write a backup back
```

`--full` keeps the flash backup in `hwtest-backups/` (git-ignored). Restoring makes the configuration identical to
the backup; bytes of macro/shortcut slots that no button uses may keep test residue, because the firmware does not
accept rewriting erased (`0xFF`) bytes in the middle of a slot. The firmware never reads those slots.

## Layout

```
Sources/KysonaCore/     protocol, flash map, DPI, device catalog, languages, bindings, storage,
                        IOKit transport (HIDTransport), DeviceSession (sync ops), MouseController (async)
Sources/KysonaM600/     SwiftUI app: window pages, menu bar, login item
Sources/kysona-hwtest/  hardware test tool
Tests/KysonaCoreTests/  unit tests
```

## License

The source code is MIT-licensed (see [LICENSE](LICENSE)). The files in `Sources/KysonaCore/Resources/` come from the vendor's Windows software and belong to their owners;
they are included for interoperability only. The English and Portuguese language files carry extra `App_*` texts
used only by the ports.
