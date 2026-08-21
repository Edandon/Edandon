# Kobo Clara BW — KOReader + post-firmware restore

These notes assume firmware **4.45.x**. NickelMenu / KFMon / KOReader do **not** work on Kobo firmware 5.x. Stay on 4.x.

## First install (once)

Use NiLuJe's [One-Click Package](https://www.mobileread.com/forums/showthread.php?t=314220) (`OCP-KOReader-*.zip`) with the official `install.sh` / `install.ps1` from that thread. That is the simplest way to get KOReader + KFMon + NickelMenu onto a Clara BW.

A firmware update is safe, but it replaces the stock startup script KFMon patches. After that, tapping the KOReader icon (and any NickelMenu entry that talks to KFMon) does nothing until KFMon is reinstalled. KOReader's files in `.adds/koreader` usually survive.

## After every firmware update

1. Let the Kobo finish the update and reboot.
2. Plug it in over USB and wait until the computer mounts **KOBOeReader**.
3. Run the restore script (no prompts):

Linux / macOS:

```bash
kobo/restore-after-firmware.sh
```

Windows (PowerShell 5+):

```powershell
powershell -ExecutionPolicy Bypass -File kobo\restore-after-firmware.ps1
```

4. Eject and unplug. The Kobo should apply `KoboRoot.tgz` (looks like a firmware install) and reboot. KFMon works again.
5. If the icon still looks dead, power-cycle once more (known KFMon timing quirk).

Useful variants:

```bash
kobo/restore-after-firmware.sh --dry-run
kobo/restore-after-firmware.sh --check
kobo/restore-after-firmware.sh --mount /media/KOBOeReader
kobo/restore-after-firmware.sh --package ~/Downloads/OCP-KFMon-1.4.6-191-gca31869.zip
```

`--help` on either script lists the same flags.

## NickelMenu vanished after exiting KOReader

This is a known bug: leaving KOReader with **Bluetooth still on** (typical when you just tried a page-turner) can reboot the device and **uninstall NickelMenu**. KOReader itself is still there; only the Nickel hook is gone.

Restore it:

```bash
kobo/restore-after-firmware.sh --nickelmenu
```

Windows:

```powershell
powershell -ExecutionPolicy Bypass -File kobo\restore-after-firmware.ps1 -NickelMenu
```

Eject, unplug, wait for the install reboot. NickelMenu should be back in the main menu, including **KOReader (direct)**.

Until that bug is gone: if Bluetooth is on in KOReader, leave with **Reboot**, not **Exit**. Turn Bluetooth off before you quit if you can.

If a file named `uninstall` exists in `.adds/nm/`, the script deletes it (that file tells NickelMenu to remove itself).

## What the script does

- Finds the `KOBOeReader` volume (or `--mount`).
- Downloads the current **OCP-KFMon** zip from NiLuJe's public listing (not the full KOReader package). Local zips via `--package` skip the download. MD5 is checked when the listing provides one.
- Re-applies `ExcludeSyncFolders` so Nickel ignores `.adds` and a root `calibre/` folder (firmware updates often wipe this).
- Unzips OCP-KFMon onto the device (stages `.kobo/KoboRoot.tgz`).
- Writes `.adds/nm/koreader-direct`, a NickelMenu item that launches KOReader with `cmd_spawn` instead of KFMon. That menu entry keeps working even if you forget this script after the *next* update.

It does not reinstall KOReader. Use the full OCP-KOReader zip, or KOReader's in-app updater, for that.

## Tests

```bash
kobo/tests/restore-after-firmware.test.sh
```
