# ASD Core (ASDC)

## What is ASDC?

**ASD Core is an open-source framework for Roblox experiences, focused on making cameras faster to build and easier to configure.** Its direction is a library of reusable camera templates: choose a starting point, adjust its behavior, and adapt it to your experience instead of writing every controller from scratch.

The current codebase provides a helmet-style camera and supporting gameplay systems. A general-purpose template selection API is not implemented yet; the planned camera library is described below. Movement, weapons, UI, audio, and world systems are supporting components, not the project's primary focus.

## Creator

ASDC was created by **rap_god20**.

## Where is it used?

ASDC is used in **Camera Test Place**, a Roblox experience where its camera and supporting gameplay systems are developed and tested.

## Available cameras

### Helmet / Shoulder Camera

The current camera implementation is a **HELLMET-inspired, R6 shoulder camera** with:

- Immediate left/right shoulder switching and hold-to-lean controls.
- Configurable field of view and mouse sensitivity.
- Camera collision handling, recoil response, and character-linked motion.
- Integration with the existing body-anchored ViewModel, menus, and scene lifecycle.

Source: [`src/camera/character/HelmetCamTracker.client.luau`](src/camera/character/HelmetCamTracker.client.luau).

**Supporting camera components:** `CameraManager` manages the helmet camera lifecycle and interaction queries. `CinematicCameraEffects` adds film grain and simulated exposure response; it is an effects layer, not a separate cinematic camera controller.

The existing camera depends on the project's R6 character setup and Studio hierarchy. It is not yet a standalone, rig-independent template. See the [source structure and deployment map](STRUCTURE.md) before installing it.

## Planned cameras

The following templates are planned directions, **not currently available implementations**. Scope and delivery order may change; there are no release dates yet.

| Template | Intended use |
| --- | --- |
| **First Person** | A dedicated first-person view with configurable look limits, sensitivity, and motion. |
| **Third Person / Orbit** | A character-following camera with adjustable distance, orbit controls, and collision handling. |
| **Shoulder** | A general-purpose over-the-shoulder template, separate from the existing helmet-specific behavior. |
| **Fixed / Tracking** | A camera at a fixed position, with optional target tracking for rooms, security views, and static scenes. |
| **Top Down** | An overhead camera with adjustable height, angle, and target following. |
| **Side Scroller** | A side-on camera with constrained movement axes and configurable framing. |
| **Cinematic** | Scripted camera movement between defined points for introductions, transitions, and cutscenes. |

## External links

- [rap_god20 on Twitter / X](https://x.com/rap_god20)
- [ASDC source repository](https://github.com/2020mods/asdcore)
- [Bug reports and feature requests](https://github.com/2020mods/asdcore/issues)
- [Roblox camera documentation](https://create.roblox.com/docs/workspace/camera)
