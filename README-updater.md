# GDK Mod Pack client updater

[Pack overview](README.md)

The **7DTD-GDK-Mod-Pack** contains the mods needed for the private server, targeting **7 Days To Die V3.5.0 B16** on Windows. Pack versions are separate from each mod's ModInfo version.

1. From **Goddak/7DTD-GDK-Mod-Pack → Releases → Latest**, download one file, **Update-GDK-Mod-Pack.bat**. You can save it in any folder and rename it as long as it keeps the `.bat` extension. It fetches the current updater every time it runs, so you need internet access.
2. **Close the game completely**, then double-click the BAT. Windows may show a warning because the file is unsigned. Check that it came from this repository's Releases page, then select **More info → Run anyway**.
3. Choose your Steam installation if asked. Wait for each mod to report installed, updated or up to date before starting the game. Every player needs the same ServerEvents version as the server. Use the same BAT for future updates.
4. **Start the game with EasyAntiCheat (EAC) turned off** before joining. The server runs with EAC off. Use the game's start option without EAC or turn EAC off in the launcher settings.

No administrator rights or credentials are needed. Keep the game closed until the updater exits.

When installation or repair is needed, the tool downloads **one assembled pack ZIP** and verifies its SHA256 and exact size against the release JSON before touching installed mods. It validates the ZIP paths, listed folders, internal manifest, file checksums and each folder's ModInfo version. All changed mods are installed in one transaction; an ordinary swap failure attempts to restore **every swapped folder**, including earlier swaps. Unchanged mods are skipped only when both their version and all shipped file hashes match. A different version, missing file or changed shipped file triggers replacement, including when the installed version is newer. Force reinstalls all listed mods.

The updater saves the complete previous mod folder as `<folder>.old-<UTC timestamp>-<suffix>` in `<Game>\GDK-Mod-Pack-Backups\`, beside `Mods` on the same volume. It also stages replacement folders there. After a successful update it keeps the latest tool-named backup per changed mod in that folder. If pruning fails, the updater warns and keeps the extras. Backups preserve custom settings for manual recovery. Changes to a shipped config file trigger repair; additional local files are ignored when checking an otherwise matching installation.

The updater leaves older updater versions' backup and staging folders in `Mods` untouched. An update or `-Check` reports any pack backups it finds there because the game can load them as duplicate mods. With the game closed, you can move those backups outside `Mods` or delete them.

Folders outside the pack are never changed. Previously managed installed mods omitted from a later pack are reported **no longer part of the pack; left installed**. There is no deletion flag. `Mods\.GDK-Mod-Pack.json` records the installed pack version, current mod versions and known pack folders. The updater also checks actual ModInfo versions and shipped files every run; that receipt alone is never trusted. It cannot classify never-managed mods as retired. Normal up-to-date runs can refresh this receipt; Check does not.

## Options and logs

```bat
".\Update-GDK-Mod-Pack.bat" -GamePath "D:\SteamLibrary\steamapps\common\7 Days To Die"
".\Update-GDK-Mod-Pack.bat" -Check
".\Update-GDK-Mod-Pack.bat" -Force
".\Update-GDK-Mod-Pack.bat" -Version
".\Update-GDK-Mod-Pack.bat" -Help
```

GamePath contains `7DaysToDie.exe`, not Mods. Discovery uses Steam registry/libraryfolders.vdf/common paths, preferring one installation containing a listed pack mod; multiple matches prompt for a number. Discovery skips missing drives. The updater refuses network installs and junctions or symlinks in the mod and backup trees it uses. Check reads release metadata and verifies installed files, but downloads no ZIP and writes no game files. If everything matches, a normal run also needs no ZIP download.

Run these commands from Command Prompt. The log is at `%LOCALAPPDATA%\GDK-Mod-Pack\Update-GDK-Mod-Pack.log` and rotates at 1 MiB. It records per-mod statuses and exit codes without signed URLs. Failure diagnostics include file and folder paths and full exception stacks, so review the log before sharing. Help and version print without a log. The BAT applies ExecutionPolicy Bypass only to the PowerShell process that runs the updater and pauses before closing.

| Exit | Meaning |
|---|---|
| 0 | Pack ready / mods up to date |
| 1 | PowerShell startup/parameter error |
| 2 | Game running at the initial check |
| 3 | Updater download failure or feed/manifest/download/configuration error |
| 4 | Unsafe game/mod path or invalid tracking |
| 5 | Pack ZIP/hash/size/payload invalid; installed mods unchanged |
| 6 | Swap/lock failure; changed mods restored, no pack update committed |
| 7 | Rollback needs manual attention; original backups retained where present |
| 10 | Check-only: install/update/repair is needed |

## Recovery and limits

Ordinary failures during swapping roll back all changed mods; starting the game mid-swap also triggers rollback/exit6. Do not launch the game during an update. Exit 7, power loss or forced termination can leave a mixed pack. Close the game and updater, preserve all backups, and move incomplete new folders aside. Restore each affected original from `GDK-Mod-Pack-Backups\<folder>.old-*` to `Mods\<folder>`. Never merge different versions or touch unrelated mods.

Remove `Mods\.GDK-Mod-Pack.update.lock` only after confirming no updater is running. Temporary names are `GDK-Mod-Pack-Backups\.stage-*` for staged mods and `Mods\.GDK-Mod-Pack.receipt-*` for the temporary receipt. Inspect and restore the pack before cleaning leftovers. Do not delete `.GDK-Mod-Pack.json` routinely. A hash from the same release checks integrity, not independent publisher authenticity.

The older Update-ServerEvents.ps1/.bat compatibility launchers still require Update-GDK-Mod-Pack.ps1 beside them.

## Verification status

Updater 1.2.2 passed 28 updater runs and 4 game-discovery cases on Windows PowerShell 5.1 with fake game folders. The BAT is unchanged since it passed 9 launcher cases with the previous script. Not yet verified for 1.2.2: discovery of a real Steam installation and a real download from GitHub.
