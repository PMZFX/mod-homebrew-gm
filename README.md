# Homebrew GM

Homebrew GM by PMZFX is a Wrath of the Lich King 3.3.5a addon and AzerothCore
server module that puts frequently used GM tools behind a focused in-game
interface. It is intended for private-server administrators who already run
[`mod-playerbots`](https://github.com/mod-playerbots/mod-playerbots).

The addon folder, server module, configuration keys, bridge protocol, slash
commands, and SavedVariables retain the established `HomebrewGM` name so
existing installations can upgrade without migration work.

The addon does not grant permissions. The server bridge accepts requests only
from GM accounts, checks AzerothCore RBAC for every action, enforces target
security, and writes actions to the worldserver log.

## Features

- Searchable, separate lists of online human players and Playerbots.
- Live character details and confirmed level, heal, revive, repair, save,
  cooldown, combat, skill, spellbook, reset, summon, and appear actions.
- One-click Playerbot observation using AzerothCore `appear` and `bindsight`,
  with an explicit **Stop observing** control.
- RBAC-filtered GM command catalog with help and confirmed execution.
- Item, spell, and teleport searches using AzerothCore's normal GM commands.
- Item granting and self, target, or target-group teleport controls.
- Ownership-validated deleted/vendor item restoration.
- Optional AtlasLoot integration: middle-click an AtlasLoot item to select it
  in HomebrewGM. HomebrewGM works without AtlasLoot.

## Requirements

- A World of Warcraft 3.3.5a client (`Interface: 30300`).
- The
  [`Playerbot` branch of `mod-playerbots/azerothcore-wotlk`](https://github.com/mod-playerbots/azerothcore-wotlk/tree/Playerbot).
- [`mod-playerbots` master](https://github.com/mod-playerbots/mod-playerbots).
- A GM account with the AzerothCore permissions for the actions it will use.

`mod-playerbots` requires its Playerbot AzerothCore fork; ordinary AzerothCore
master is not a supported combination.

## Install the server module

From the root of your Playerbot AzerothCore source tree:

```bash
cd modules
git clone https://github.com/PMZFX/mod-homebrew-gm.git
cd ..
```

Reconfigure and rebuild AzerothCore so it discovers the new module. For a
typical existing build directory:

```bash
cmake -S . -B build
cmake --build build --parallel
cmake --install build
```

The exact build command can differ by installation. Follow the
[AzerothCore module installation guide](https://www.azerothcore.org/wiki/installing-a-module)
if your server uses Docker, the dashboard, or a custom build directory.

After installation, confirm that `HomebrewGM.conf.dist` was installed into the
server's module configuration directory. Copy it to `HomebrewGM.conf` if your
installation does not create active module configurations automatically:

```ini
HomebrewGM.Enable = 1
HomebrewGM.EnableConsoleLogs = 0
```

Restart the worldserver after rebuilding. `.server debug` should list the
module, and startup logs should contain:

```text
mod-homebrew-gm loaded (protocol 2)
```

## Install the client addon

Download `HomebrewGM-1.0.1.zip` from the
[latest GitHub release](https://github.com/PMZFX/mod-homebrew-gm/releases/latest)
and extract it into your WoW client's `Interface/AddOns` directory. The final
layout must be:

```text
World of Warcraft/
└── Interface/
    └── AddOns/
        └── HomebrewGM/
            ├── HomebrewGM.toc
            ├── HomebrewGM_Comm.lua
            ├── HomebrewGM.lua
            └── LICENSE.txt
```

Log in with a GM character and use `/hgm` or `/homebrewgm`. A movable minimap
gear also opens the window.

## Permissions

HomebrewGM uses AzerothCore's existing RBAC permissions; it adds no custom
roles or permission rows. A button can be visible while the signed-in account
lacks its corresponding permission. In that case, the server rejects the
action and the addon displays the reason.

Playerbot observation requires the normal `appear`, `bindsight`, and
`unbindsight` permissions. Listing players and bots requires either the online
account-list or `pinfo` permission.

## Deleted and vendor item recovery

The recovery UI uses AzerothCore's existing item-recovery log. Operators who
want this feature should configure item deletion retention in
`worldserver.conf`, for example:

```ini
ItemDelete.Method = 1
ItemDelete.Vendor = 1
ItemDelete.Quality = 1
ItemDelete.ItemLevel = 1
ItemDelete.KeepDays = 90
```

These settings are optional. All other HomebrewGM features work without item
recovery history.

## Compatibility notes

- Protocol 2 is used by both the public addon and server module.
- The public module intentionally leaves the optional bot-autonomy description
  empty. Bot listing and observation do not depend on private bot extensions.
- Item, spell, teleport, and recovery searches currently parse AzerothCore's
  English GM command output. Structured player and command data are locale
  independent. Non-English server output may require parser additions.
- The module must be rebuilt whenever your AzerothCore/Playerbots installation
  requires modules to be rebuilt after an update.

## Troubleshooting

**The addon says the server bridge is connecting**

- Confirm the server module was compiled and loaded.
- Confirm `HomebrewGM.Enable = 1`.
- Confirm the character is logged in through a GM account.
- Check the worldserver log for `mod-homebrew-gm loaded (protocol 2)`.

**Players or commands are missing**

- Check the GM account's AzerothCore RBAC assignments.
- Details and actions are rejected when the selected target has a higher
  security level than the requesting GM.

**Show Bots or Observe fails**

- Confirm `mod-playerbots` is loaded and the target is an online Playerbot.
- Confirm the GM has `appear`, `bindsight`, and `unbindsight` permissions.

**Lookups return no rows on a non-English server**

- The current lookup parser recognizes AzerothCore's English hyperlink output.
  Direct item IDs and the structured player/command features still work.

## Building the addon package

Release archives are generated reproducibly:

```bash
./scripts/package-addon.sh
sha256sum dist/HomebrewGM-1.0.1.zip
```

Run all lightweight checks with:

```bash
./tests/test-release.sh
```

## License

Homebrew GM by PMZFX is licensed under GPL-2.0-or-later. AtlasLoot is not
included.
