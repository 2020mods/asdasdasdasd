# Core gameplay integration review

Reviewed on 2026-12-04. ASD Core (ASDC) is an open-source framework for Roblox experiences, created by rap_god20 and used in Camera Test Place. This document describes the current prototype integration, not a framework roadmap.

## Installation

**Deploy these scripts together. The new ServerInteractionEngine is incompatible with older HandgunScript and SceneManager versions.** Old weapon clients do not send the Tool identity and shot sequence. Old scene clients do not send a completion token. Mixed versions can reject shots or leave a scene waiting for its timeout.

| File | Roblox Studio destination |
| --- | --- |
| `src/shared/Config.luau` | `ReplicatedStorage.Modules.Shared.Config` |
| `src/server/ServerInteractionEngine.server.luau` | `ServerScriptService.ServerInteractionEngine` |
| `HandgunScript.client.luau` | Existing LocalScript inside `ServerStorage.Weapons.PistolA1` |
| `ShootServer.server.luau` | Existing Script inside `ServerStorage.Weapons.PistolA1` |
| `FistsClient.client.luau` | Existing LocalScript inside `StarterPack.Fists` |
| `src/client/*.luau` | Matching ModuleScripts in `ReplicatedStorage.Modules.Client` |
| `src/clientScripts/*.client.luau` | LocalScripts in `StarterPlayer.StarterPlayerScripts` |
| `src/characterScripts/*.client.luau` | LocalScripts in `StarterPlayer.StarterCharacterScripts` |

Install **MasterVolumeController** in StarterPlayerScripts. Without it, the updated Setup only stores the volume setting and does not apply master gain.

Replace old Tool scripts rather than running both versions. Existing LocalScript names may differ (`PistolClient` versus `HandgunScript`); replace the appropriate controller's contents. Restart Play after updating Tool templates so existing Tool instances receive the new code.

ShootServer creates a `ServerShotAccepted` **BindableEvent inside the Tool**. The legacy `Tool.Events.CreateBullet` may remain, but the server no longer trusts its client requests. Weapon acknowledgements use the existing `ReplicatedStorage.Events.InteractEvent.OnClientEvent`; no additional weapon RemoteEvent is needed.

Five AI placeholder scripts are excluded from the distribution archive. **Do not overwrite actual Studio AI implementations with placeholders.**

This checkout does not contain `.rbxl/.rbxlx` files, models, animation assets, or `default.project.json`. It is a source bundle, not a verified complete Roblox place or configured Rojo project. Root-level Tool scripts must not be installed in StarterPlayerScripts.

## Implemented changes

### Firearms

- The server tracks ammunition and four spare magazines. A tactical reload consumes one spare magazine and discards remaining rounds in the old magazine, matching the supplied client's original behavior.
- Config defines 6.5 pistol shots per second instead of mismatched client/server rates. Server timing includes a 5% jitter allowance.
- Reload completion is server-timed, including while the same living character carries the Tool in Backpack. Reloads do not carry over to another character.
- `CombatState` includes a revision, acknowledged request sequence, ammunition, spare magazines, and reload state. The client accounts for pending predicted shots and ignores stale revisions.
- Tool identity prevents a delayed request for one weapon from applying to a different equipped Tool.
- `ReloadAck` prevents a delayed shot acknowledgement from cancelling a predicted reload start.
- Hitmarker and HitSound require `CombatHit` after a server-observed Health decrease. ForceField-protected hits should not produce false damage confirmation.
- Server-accepted shots trigger impact marks and shell effects through a BindableEvent. Misses also eject a shell. Client CreateBullet requests no longer authorize object creation.
- Local muzzle flash, recoil, and tracers remain predicted for responsiveness and can appear for a subsequently rejected request. Lag compensation is not implemented.
- Dead or locked attackers, non-finite vectors, invalid origins, and attacks during scenes are rejected. The path between the head and the submitted origin is checked for cover.
- Target Humanoids are found through ancestor models. Fist blocking no longer reduces bullet damage. Existing friendly-fire behavior is preserved.
- InteractEvent has a per-player request budget of 90 per second. BulletsFolder is limited to 256 effect objects.

### Melee

- `MeleeChargeStart` and `MeleeChargeCancel` let the server bound reported charge by elapsed time. This limits heavy-attack timing; it cannot prove that a physical mouse button was held.
- Without a registered charge, only light-attack damage is available. NaN and infinite charge values are rejected.
- A previous heavy attack retains its recovery deadline even if the next request claims to be light.
- Attack origins are restricted to the head area. Range and damage are server-controlled.
- Server blocking can be cleared after unequip and is also cleared on Tool changes and death.
- Knockback applies an impulse instead of replacing the target's entire velocity.

### Scenes and lifecycle

- Scene completion requires the active server-issued token. Unsolicited or stale completion requests no longer eject a player from an ordinary seat.
- Server ejection occurs once and only while the same Humanoid occupies the registered seat. Another occupant's SeatWeld is not removed.
- SceneManager cleans up the running script, temporary objects, and camera binding on completion, Destroy, character changes, death, launch errors, and timeout.
- Client timeout is 170 seconds; server timeout is 180 seconds. Longer scenes require coordinated changes to both limits.
- Previous UI, mouse, and camera state is restored instead of unconditionally forcing gameplay mode.
- ClientGameplayManager and GameplayController check initialization generations after waits to prevent stale character setup from attaching over newer controllers.
- Locomotion uses three distinct asset IDs already referenced by the original LocalAnimationOverrider, rather than one ID for all movement modes. Asset access and joint channels still require Studio verification.
- MouseUnlockController removes stale cursor UI and cleans up its binding. FlashlightHelmet disconnects input handlers, excludes CurrentCamera from queries, and ignores menu/cutscene input.

### Master volume

- MasterVolumeController creates one client master SoundGroup. Existing top-level SoundService groups are nested under it while retaining their own gain. Ungrouped Sound objects are routed to the master.
- Newly created Sound objects are included. Setup no longer overwrites every group's Volume or attempts to modify RespectFilteringEnabled.
- This covers legacy `Sound`/`SoundGroup`. New Audio API graphs using AudioPlayer/AudioFader are not automatically supported or verified.

### QPC

- Target range is checked on the server; broadcasts are restricted to a radius of 42 instead of sent to every client.
- The 11 existing preset IDs retain their branches and animation attributes. Phrases use gameplay wording without terminal punctuation.
- Text passes through TextService:FilterStringAsync and GetNonChatStringForBroadcastAsync. Filtering errors fail closed, without an unfiltered fallback. Clients display the server-provided filtered string.
- `[TACTICAL]` and `[QPC]` identify system presets without changing the UI layout.
- **The client and server send interval is 10 seconds.** This is an intentional pacing change and does not support the former 0.3-second text-command queue.
- Reference: https://create.roblox.com/docs/chat/preset-system-guidelines. Filtering, a 10-second send interval, and a maximum of 12 displayed presets per Universe are documented requirements. These changes are not a guarantee of Roblox approval; presets elsewhere in the Universe must also be considered.

### English-only source cleanup

- Runtime warnings and documentation use English. Non-English comments were removed and affected modules received concise English descriptions.
- Inventory name fallback now recognizes English names only: `wedge`, `med`, `heal`, and `stim`. Use the existing `ItemCategory` attribute (`Wedge`, `Medical`, or `Gadget`) for explicit classification independent of item names.
- `check_language.py` scans working-tree filenames, UTF-8 text, ZIP entry names, archive comments, and nested ZIP contents for Cyrillic characters. It excludes Git internals and generated dependency/cache folders. Git history is not rewritten.
- The distribution archive is rebuilt from the current source and documentation rather than retaining older text.

## Validation

- Syntax compilation covers **all 32 Luau files**: 29 under src, including five AI placeholders, and three root-level Tool scripts.
- `core-regression.mjs` contains eight mock-based suites: animation ownership, movement, handgun, fists, server combat/QPC, accepted-shot effects, master volume, and scene lifecycle.
- Coverage includes delayed/stale ammunition acknowledgements, reload acknowledgement, cooldowns, empty magazines, invalid vectors, obstructed origins, Tool identity, charge timing, block cleanup, scene tokens, fail-closed text filtering, QPC range/cooldown, shell effects on misses, effect budgets, late-created sounds, and cleanup.
- **These are not Roblox type checks or engine integration tests.** Mocks do not verify physics, replication, live network ordering, asset permissions, animation channels, audio mixing, or visual feel.
- UI, Shop, MainMenu, HUD, and environment were not redesigned. Successful syntax compilation is not a complete functional audit of every subsystem.

### Running tests

Install the test dependency outside the checkout; no project package.json or node_modules is required:

```bash
npm install --prefix /tmp/arena-luau-check --no-audit --no-fund luau-web@1.5.1
LUAU_WEB_MODULE=/tmp/arena-luau-check/node_modules/luau-web/src/index.js node core-regression.mjs
python3 check_language.py
```

In PowerShell, set `$env:LUAU_WEB_MODULE` to the absolute installed `luau-web/src/index.js` path, then run `node core-regression.mjs`. Run the tests from the repository root, not Roblox Studio.

## Known limitations

1. Animation asset contents are not in Git. Shoulder/neck channels may still combine with procedural C0 offsets. Inspect them in Animation Editor; priorities alone do not prove correct hand poses.
2. Shot origin validation retains the project's ShotOriginTolerance of 10 and a visibility check. Separate server-muzzle reconciliation, speed/fly protection, lag compensation, and network-ownership validation are not implemented.
3. An ordinary seat configured with IsCutscene=false and CanMove=false has no defined exit protocol. Avoid that combination until an explicit interaction is implemented.
4. Client NoiseRadius and procedural poses are not automatically authoritative NPC hearing input. A complete server noise/light model is not implemented.
5. Tracers and muzzle flash remain local. Other clients see server shell/impact objects; the effect budget can intentionally omit cosmetics under load.
6. QPC text may not appear if TextService is unavailable in Studio. Test with two accounts in a published test experience; do not bypass filtering. Target distance does not replace squad membership or NPC command authorization.
7. Environment darkness and CinematicCameraEffects were not retuned without the actual level and flashlight for visual comparison.
8. Five AI files remain ROJO_PLACEHOLDER stubs; no actual AI behavior was reviewed or invented.
9. External scene LocalScripts and model contents are absent. Their internal assumptions require Studio verification.

## Studio smoke test: Start Server with two players

- Fire 17 rounds, reload four times, and exhaust the supply: no fifth free reload. Repeat with network latency, tactical reloads, and rapid Tool changes.
- Rejected shots must not create server shell/impact effects or damage hitmarkers. Accepted misses must eject shells.
- Hold LMB/RMB/R, open TAB/C/settings, and Alt-Tab: no continued fire, stuck aiming, or unintended reload.
- Test light/heavy punches, blocking, switching weapons during block, and death. Blocking reduces melee damage, not bullet damage.
- Test normal scene completion, missing templates, death, character changes, return to the menu, and replay. Camera/cursor/CanMove must recover; old tokens must not complete new scenes.
- Test QPC filtering, distance, and the 10-second interval with two accounts.
- Test MasterVolume at 0/25/100% for footsteps, weapons, menus, and sounds created after the setting changes. Master gain must not be applied twice.
- Respawn five times: one cursor, one ViewModel, no stale render connections, and no Output errors.
