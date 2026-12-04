# Helmet camera review

Historical notes from the initial camera pass. See [CORE_REVIEW.md](CORE_REVIEW.md) for current integration, installation requirements, and remaining limitations.

## Scope and references

The initial pass changed `src/characterScripts/HelmetCamTracker.client.luau`. It adapts the existing camera; it is not HELLMET source code or a verified one-to-one recreation.

Public control descriptions:

- https://hellmet.miraheze.org/Controls - Q/E side switching and hold-to-lean controls.
- https://hellmet-roblox.fandom.com/wiki/Controls - aiming, sprinting, slow walking, and camera controls.
- https://bloxscape.com/games/hellmet - methodical tactical gameplay description.

The original game was not run and video footage was not analyzed. These references do not establish exact camera offsets, angles, FOV, or recoil curves. Existing project values were preserved rather than presented as measurements of the original game.

## Camera changes

- Preserved immediate Q/E shoulder switching, the 0.14-second hold delay, linear 18-degree lean, shoulder offset `(1.28, 0.48, -0.12)`, default FOV 94, 25/75 body/neck pitch split, ViewModel integration, and attribute names.
- Added initial reads and change subscriptions for CustomSensitivity and CustomFOV, including type, NaN, infinity, and range validation.
- Mouse/Q/E input no longer changes hidden aim during cutscenes, text entry, or window focus loss.
- Held lean keys reset on menu/scene transitions and focus loss.
- Yaw resynchronizes with the character after a scene to avoid overwriting a server-applied turn.
- Replaced a single collision ray with a Spherecast. Character and camera/ViewModel are excluded; collidable surfaces are respected. Camera position uses sweep distance without normalizing a zero vector.
- Updated Camera.Focus for the Scriptable camera.
- Made recoil decay exponential to reduce frame-rate dependence.
- Added CurrentCamera replacement handling and explicit cleanup on character removal/destruction.
- Cleanup restores AutoRotate, camera type, FOV, and MouseBehavior unless a scene owns the camera.
- Initialization reads the existing shot timestamp to avoid replaying a stale recoil impulse.

Spherecast does not detect geometry already overlapping its initial volume. Spawns inside geometry and very narrow passages still require Studio testing. The 0.18 collision radius is an engineering choice, not a measured HELLMET parameter.

## Findings and subsequent integration

The original review identified competing locomotion tracks, missing animation-controller cleanup, incomplete master-volume routing, unvalidated scene completion, unrestricted QPC target/broadcast handling, differences between the preset specification and implementation, missing AI implementations, and absent Rojo configuration.

Several findings were addressed in the later core integration pass. The current status is documented in CORE_REVIEW.md; this historical list is not a list of unresolved issues.

## Validation boundaries

The original camera pass passed `git diff --check`, but the native Luau compiler download failed. Later regression tooling compiles the syntax of all current Luau sources through luau-web; this is not full Roblox type checking or a Studio run.

Roblox Studio is not available in this environment. Actual R6 animation, physics, asset permissions, and camera feel remain unverified.

## Studio checks

1. Tap Q/E to switch shoulders immediately; hold to lean linearly; release to return upright without changing shoulders. Test both keys together.
2. Exercise all sensitivity/FOV presets, attribute removal, and invalid values. CFrame must remain valid.
3. Hold Q, open settings/TAB/C, release Q, and close the menu. Repeat with Alt-Tab and TextBox focus; lean must not remain stuck.
4. Move the mouse during a scene and exit after a server-side turn or teleport. Hidden yaw must not accumulate or turn the body back.
5. Walk along doors, walls, corners, and allies on both shoulders at FOV 86/94/102/110. Test non-collidable decoration and initial wall overlap.
6. Check shooting, point-shooting, and gestures: viewmodel poses, shot direction, and target pings must remain consistent.
7. Compare recoil decay and lean at 30/60/144 FPS. Existing headbob was preserved, not calibrated against original-game footage.
8. Test death, five respawns, return to the main menu, and CurrentCamera replacement. Check Output, render bindings, and AutoRotate restoration.
