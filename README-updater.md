# GDK Mod Pack client updater

[Pack overview](README.md)

The **7DTD-GDK-Mod-Pack** contains the mods needed for the private server, targeting **7 Days To Die V3.5.0 B16** on Windows. Pack versions are separate from each mod's ModInfo version.

1. Open **Releases → Latest** in the pack repository. Download **Update-GDK-Mod-Pack.bat** and **Update-GDK-Mod-Pack.ps1** into the same writable folder (such as Downloads).
2. **Close the game completely** and run the updater before joining. Double-click **Update-GDK-Mod-Pack.bat** and choose your Steam installation if asked. Wait for each mod to report installed, updated or up to date before starting the game. Every player needs the same ServerEvents version as the server. Use the same BAT for future updates.
3. **Start the game with EasyAntiCheat (EAC) turned off** before joining. The server runs with EAC off. Use the game's start option without EAC or turn EAC off in the launcher settings.

No administrator rights or credentials are needed. Keep the game closed until the updater exits.

When installation or repair is needed, the tool downloads **one assembled pack ZIP** and verifies its SHA256 and exact size against the release JSON before touching installed mods. It validates the ZIP paths, listed folders, internal manifest, file checksums and each folder's ModInfo version. All changed mods are installed in one transaction; an ordinary swap failure attempts to restore **every swapped folder**, including earlier swaps. Unchanged mods are skipped only when both their version and all shipped file hashes match. A different version, missing file or changed shipped file triggers replacement, including when the installed version is newer. Force reinstalls all listed mods.

The complete previous folder becomes `<folder>.old-<UTC timestamp>-<suffix>` under Mods. Only the latest tool-named backup is retained per changed mod after success; pruning failure warns and keeps extras. Custom settings are backed up, **not merged**. Changes to a shipped config file trigger repair; additional local files are ignored when checking an otherwise matching installation.

Folders outside the pack are never changed. Previously managed installed mods omitted from a later pack are reported **no longer part of the pack; left installed**. There is no deletion flag. `Mods\.GDK-Mod-Pack.json` records the installed pack version, current mod versions and known pack folders. The updater also checks actual ModInfo versions and shipped files every run; that receipt alone is never trusted. It cannot classify never-managed mods as retired. Normal up-to-date runs can refresh this receipt; Check does not.

## Options and logs

```powershell
.\Update-GDK-Mod-Pack.ps1 -GamePath 'D:\SteamLibrary\steamapps\common\7 Days To Die'
.\Update-GDK-Mod-Pack.ps1 -Check -NoPause
.\Update-GDK-Mod-Pack.ps1 -Force -NoPause
.\Update-GDK-Mod-Pack.ps1 -Version
.\Update-GDK-Mod-Pack.ps1 -Help
```

GamePath contains `7DaysToDie.exe`, not Mods. Discovery uses Steam registry/libraryfolders.vdf/common paths, preferring one installation containing a listed pack mod; multiple matches prompt for a number. Network installs and junction/symlink mod trees are refused. Check reads release metadata and verifies installed files, but downloads no ZIP and writes no game files. If everything matches, a normal run also needs no ZIP download.

**Update-GDK-Mod-Pack.log** sits beside the script, rotated once at1 MiB. It records per-mod statuses and exit codes without signed URLs; failure diagnostics include file/folder paths and full exception stacks (review before sharing). Help/version print without a log. BAT applies ExecutionPolicy Bypass only to its PowerShell process and pauses before closing.

| Exit | Meaning |
|---|---|
| 0 | Pack ready / mods up to date |
| 1 | PowerShell startup/parameter error |
| 2 | Game running at the initial check |
| 3 | Feed/manifest/download/configuration error |
| 4 | Unsafe game/mod path or invalid tracking |
| 5 | Pack ZIP/hash/size/payload invalid; installed mods unchanged |
| 6 | Swap/lock failure; changed mods restored, no pack update committed |
| 7 | Rollback needs manual attention; original backups retained where present |
| 10 | Check-only: install/update/repair is needed |

## Recovery and limits

Ordinary failures during swapping roll back all changed mods; starting the game mid-swap also triggers rollback/exit6. Do not launch the game during an update. Exit7, power loss or forced termination can leave a mixed pack: close the game/updater, preserve all backups, move incomplete new folders aside and restore each affected original `<folder>.old-*` to `<folder>`. Never merge different versions or touch unrelated mods.

Remove `.GDK-Mod-Pack.update.lock` only after confirming no updater is running. Own temporary names are `.GDK-Mod-Pack.stage-*` and `.GDK-Mod-Pack.receipt-*`; inspect/restore the pack before cleaning leftovers. Do not delete `.GDK-Mod-Pack.json` routinely. A hash from the same release checks integrity, not independent publisher authenticity.

Old Update-ServerEvents.ps1/.bat are thin compatibility launchers for the **whole pack**, requiring Update-GDK-Mod-Pack.ps1 beside them. New distributions use the new pair.

## Verification status

Updater 1.2.1 passed 22 updater runs and 4 game-discovery cases on Windows PowerShell 5.1 against local test files.
