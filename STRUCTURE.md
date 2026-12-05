# Source organization

ASDC source is organized by subsystem. Folder names and documentation use English.

```text
src/
  camera/     # Helmet camera, camera management, cinematic camera effects
  physics/    # Existing character movement and locomotion animation
  ai/         # Existing placeholders only; no deployable AI implementation
  weapons/    # Pistol, fists, body-anchored viewmodel
  ui/         # HUD, inventory, menus, settings, shop, cursor, notifications
  gameplay/   # Client lifecycle, scenes, gestures, server interactions, characters, objectives
  audio/      # Master volume routing
  world/      # Lighting, atmosphere, helmet flashlight
  shared/     # Cross-system configuration
```

## Execution roles

- `client/`: client ModuleScripts loaded by the gameplay bootstrap.
- `character/`: LocalScripts installed directly in StarterCharacterScripts.
- `player/`: LocalScripts installed directly in StarterPlayerScripts.
- `server/`: Scripts installed directly in ServerScriptService.
- `weapons/pistol/` and `weapons/fists/`: scripts installed inside their existing Tools, not player/character script containers.
- `ai/behaviors/` and `ai/brain/`: preserved import placeholders, excluded from the distribution archive.

`physics` currently means character motion and animation. This reorganization does not add a rigid-body simulation or new procedural motion. ServerInteractionEngine still coordinates multiple gameplay protocols; it has not been split into independent services. There are no invented AI implementations or new runtime dependencies.

## Important: source folders are not Studio folders

**Only repository paths changed. The existing Roblox object hierarchy stays unchanged.** Do not drag the entire src tree into Studio or create matching subsystem folders under Modules.Client. Existing `script.Parent`, sibling lookups, and `WaitForChild` calls rely on the deployment destinations below.

For an existing place, no Roblox object moves are required: replace script contents at the same destinations as before. Remove obsolete duplicate scripts if importing again. Restart Play after replacing Tool templates. Tool assets, models, animations, RemoteEvents, and external scene templates must already exist in the place; they are not supplied by a source-folder reorganization.

`source-layout.json` is the machine-readable inventory of source files, script kinds, destinations, and placeholder status. It is documentation/build metadata, **not a Rojo project file**. No automatic Studio importer or Rojo mapping is provided.

## Deployment map

Replace the existing controller even if its instance name differs (for example, PistolClient instead of HandgunScript). Do not add a second controller to the Tool.

| Source | Kind | Studio destination |
| --- | --- | --- |
| `src/ai/behaviors/ALLY_COMMS.server.luau` | Script | Not deployed: import placeholder |
| `src/ai/behaviors/ALLY_EXEC.server.luau` | Script | Not deployed: import placeholder |
| `src/ai/behaviors/ENEMY_COMBAT.server.luau` | Script | Not deployed: import placeholder |
| `src/ai/behaviors/ENEMY_PATROL.server.luau` | Script | Not deployed: import placeholder |
| `src/ai/brain/AIDebugBrain.server.luau` | Script | Not deployed: import placeholder |
| `src/audio/player/MasterVolumeController.client.luau` | LocalScript | `StarterPlayer.StarterPlayerScripts.MasterVolumeController` |
| `src/camera/character/CinematicCameraEffects.client.luau` | LocalScript | `StarterPlayer.StarterCharacterScripts.CinematicCameraEffects` |
| `src/camera/character/HelmetCamTracker.client.luau` | LocalScript | `StarterPlayer.StarterCharacterScripts.HelmetCamTracker` |
| `src/camera/client/CameraManager.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.CameraManager` |
| `src/gameplay/client/GameplayController.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.GameplayController` |
| `src/gameplay/client/GestureComms.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.GestureComms` |
| `src/gameplay/client/SceneManager.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.SceneManager` |
| `src/gameplay/player/ClientGameplayManager.client.luau` | LocalScript | `StarterPlayer.StarterPlayerScripts.ClientGameplayManager` |
| `src/gameplay/server/CharacterSwitcher.server.luau` | Script | `ServerScriptService.CharacterSwitcher` |
| `src/gameplay/server/ServerInteractionEngine.server.luau` | Script | `ServerScriptService.ServerInteractionEngine` |
| `src/gameplay/server/TestObjectivesHandler.server.luau` | Script | `ServerScriptService.TestObjectivesHandler` |
| `src/physics/character/LocalAnimationOverrider.client.luau` | LocalScript | `StarterPlayer.StarterCharacterScripts.LocalAnimationOverrider` |
| `src/physics/client/MovementSystem.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.MovementSystem` |
| `src/shared/Config.luau` | ModuleScript | `ReplicatedStorage.Modules.Shared.Config` |
| `src/ui/character/MouseUnlockController.client.luau` | LocalScript | `StarterPlayer.StarterCharacterScripts.MouseUnlockController` |
| `src/ui/client/ActionNotifier.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.ActionNotifier` |
| `src/ui/client/HUDManager.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.HUDManager` |
| `src/ui/client/InventoryManager.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.InventoryManager` |
| `src/ui/client/MainMenu.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.MainMenu` |
| `src/ui/client/Setup.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.Setup` |
| `src/ui/client/Shop.luau` | ModuleScript | `ReplicatedStorage.Modules.Client.Shop` |
| `src/weapons/character/ViewModelController.client.luau` | LocalScript | `StarterPlayer.StarterCharacterScripts.ViewModelController` |
| `src/weapons/fists/FistsClient.client.luau` | LocalScript | `StarterPack.Fists.FistsClient` |
| `src/weapons/pistol/HandgunScript.client.luau` | LocalScript | `ServerStorage.Weapons.PistolA1.HandgunScript` |
| `src/weapons/pistol/ShootServer.server.luau` | Script | `ServerStorage.Weapons.PistolA1.ShootServer` |
| `src/world/character/FlashlightHelmet.client.luau` | LocalScript | `StarterPlayer.StarterCharacterScripts.FlashlightHelmet` |
| `src/world/server/environment.server.luau` | Script | `ServerScriptService.environment` |

## Maintenance

From a full Git checkout, run:

```bash
python3 build_distribution.py
python3 check_language.py
LUAU_WEB_MODULE=/tmp/arena-luau-check/node_modules/luau-web/src/index.js node core-regression.mjs
git diff --check
```

The build checks that the manifest lists every Luau source exactly once, that deployment destinations are unique, and that AI stubs are marked and excluded from the ZIP. Run it from a full checkout, not the extracted distribution (which intentionally omits AI stubs). Add or move files in the manifest when changing the layout. Update test paths and this map as needed.

The regression runner recursively finds all Luau files under src and executes eight existing mock-based suites. It compiles syntax, not Roblox types; Studio integration testing is still required. See CORE_REVIEW.md for test dependency setup and limitations.
