# 7DTD GDK Mod Pack

The mods needed to play on the private server, for **7 Days To Die V3.5.0 B16** on Windows. Arrange server access separately with the host.

## Install and update

1. Open **Releases → Latest** here. Download **Update-GDK-Mod-Pack.bat** and **Update-GDK-Mod-Pack.ps1** into the same writable folder. See the [updater guide](README-updater.md) for details.
2. **Close the game completely** and run the updater before joining. Double-click the BAT and choose your installation if asked. Wait for each mod to report installed, updated or up to date before opening the game. Every player needs the same ServerEvents version as the server. Run the same BAT for later updates.
3. **Start the game with EasyAntiCheat (EAC) turned off** before joining. The server runs with EAC off. Use the game's start option without EAC or turn EAC off in the launcher settings.

The updater downloads one assembled pack ZIP when needed, verifies its hash and replaces only listed mods needing an update or repair. Pack versions are independent of each mod's version. No admin rights or account credentials are required.

Unrelated mods stay untouched. A previously managed mod dropped from the pack is reported and left installed; ask the host about manual removal. Backups preserve old settings; custom settings are not merged.

## Troubleshooting

- **Game running:** close it completely and retry.
- **Game not found:** use GamePath as described in the player README.
- **Hash/download error:** stop and ask the host; do not bypass verification.
- **Failure/rollback error:** read Update-GDK-Mod-Pack.log beside the script. Ordinary swap failures attempt to restore every changed mod. Keep backups; after power loss or a rollback error follow the player README's recovery steps before starting the game.

This public repository is releases-only distribution: updater files, player documentation and assembled pack assets. Separate mod source and test tooling are not published here.
