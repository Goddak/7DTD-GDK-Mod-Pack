# 7DTD GDK Mod Pack

The mods needed to play on the private server, for **7 Days To Die V3.5.0 B16** on Windows. Arrange server access separately with the host.

## Install and update

1. Open **Releases → Latest** here and download one file, **Update-GDK-Mod-Pack.bat**. You can save it in any folder and rename it as long as it keeps the `.bat` extension. It fetches the current updater each time it runs, so you need internet access.
2. **Close the game completely** and double-click the BAT. Windows may show a warning because the file is unsigned. Check that it came from this repository's Releases page, then select **More info → Run anyway**.
3. Choose your installation if asked. Wait for each mod to report installed, updated or up to date before opening the game. Every player needs the same ServerEvents version as the server. Run the same BAT for later updates.
4. **Start the game with EasyAntiCheat (EAC) turned off** before joining. The server runs with EAC off. Use the game's start option without EAC or turn EAC off in the launcher settings.

The updater downloads one assembled pack ZIP when needed, verifies its hash and replaces only listed mods needing an update or repair. Pack versions are independent of each mod's version. No admin rights or account credentials are required.

Unrelated mods stay untouched. A previously managed mod dropped from the pack is reported and left installed; ask the host about manual removal. The updater saves previous mod folders and their settings in `GDK-Mod-Pack-Backups`, beside `Mods` in the game folder. Custom settings are not merged.

## Troubleshooting

- **Game running:** close it completely and retry.
- **Old mod backups in Mods.** The game can load these as duplicate mods. With the game closed, you can move them outside `Mods` or delete them.
- **Game not found.** Use `-GamePath` from Command Prompt, as shown below.
- **Hash or download error.** Ask the host for help. Exit code 3 also covers failure to download the updater.
- **Failure or rollback error.** Read `%LOCALAPPDATA%\GDK-Mod-Pack\Update-GDK-Mod-Pack.log`. Ordinary swap failures attempt to restore every changed mod. Keep backups and follow the recovery steps in **README-updater.md** after power loss or a rollback error.

```bat
".\Update-GDK-Mod-Pack.bat" -Check -GamePath "D:\SteamLibrary\steamapps\common\7 Days To Die"
".\Update-GDK-Mod-Pack.bat" -Version
```

The older Update-ServerEvents.ps1/.bat compatibility launchers still require Update-GDK-Mod-Pack.ps1 beside them.

This public repository is releases-only distribution: updater files, player documentation and assembled pack assets. Separate mod source and test tooling are not published here.
