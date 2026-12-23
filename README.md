# Mech Brawler: Movement System

A client-authoritative, momentum-based movement controller for R15 characters. It is built so the same controller can drive mechs later.

## Why Humanoid-based (not ControllerManager)

The controller keeps the **Humanoid** and takes full control of horizontal velocity. Every frame, in `RunService.PreSimulation`, it writes `AssemblyLinearVelocity`. It also sets `Humanoid:Move(dir)` and `WalkSpeed` to *exactly the same* velocity, so the Humanoid's internal controller agrees with ours instead of fighting it.

Why this approach and not ControllerManager:

- **Free robust features.** The Humanoid already handles step-ups and stairs, slope grounding, moving-platform floor velocity, state replication, the default `Animate` script, ladders, seats and swimming. With ControllerManager you re-implement or re-wire most of that, and you must set `EvaluateStateMachine = false` and drive your own animation states.
- **No fighting the controller.** ControllerManager's Ground and Air controllers still steer toward a target velocity with their own acceleration model. Source-style air strafing needs that turned off and replaced anyway.
- **Easier mech reuse.** The physics model is body-agnostic either way. A mech gets its own *body adapter* (it could use ControllerManager internally), and the controller doesn't change.

## Explorer layout

| Explorer path | Type | Source file |
|---|---|---|
| ReplicatedStorage › **Movement** | Folder | `src/ReplicatedStorage/Movement/` |
| ReplicatedStorage › Movement › **MovementConfig** | ModuleScript | `MovementConfig.luau` |
| ReplicatedStorage › Movement › **Core** | Folder | |
| ReplicatedStorage › Movement › Core › **MovementController** | ModuleScript | `Core/MovementController.luau` |
| ReplicatedStorage › Movement › Core › **MovementPhysics** | ModuleScript | `Core/MovementPhysics.luau` |
| ReplicatedStorage › Movement › Core › **Signal** | ModuleScript | `Core/Signal.luau` |
| ReplicatedStorage › Movement › Core › **States** | Folder | |
| … › States › **Grounded** | ModuleScript | `Core/States/Grounded.luau` |
| … › States › **Sprinting** | ModuleScript | `Core/States/Sprinting.luau` |
| … › States › **Crouching** | ModuleScript | `Core/States/Crouching.luau` |
| … › States › **Sliding** | ModuleScript | `Core/States/Sliding.luau` |
| … › States › **Airborne** | ModuleScript | `Core/States/Airborne.luau` |
| … › States › **Dashing** | ModuleScript | `Core/States/Dashing.luau` |
| ReplicatedStorage › Movement › **Bodies** | Folder | |
| … › Bodies › **CharacterBody** | ModuleScript | `Bodies/CharacterBody.luau` |
| ReplicatedStorage › Movement › **Client** | Folder | |
| … › Client › **MovementInput** | ModuleScript | `Client/MovementInput.luau` |
| … › Client › **MovementCamera** | ModuleScript | `Client/MovementCamera.luau` |
| … › Client › **MovementFeedback** | ModuleScript | `Client/MovementFeedback.luau` |
| … › Client › **CharacterAnimator** | ModuleScript | `Client/CharacterAnimator.luau` |
| … › Client › **MovementDebugHud** | ModuleScript | `Client/MovementDebugHud.luau` |
| ReplicatedStorage › **Viewmodel** | Folder | `src/ReplicatedStorage/Viewmodel/` |
| … › Viewmodel › **ViewmodelConfig** | ModuleScript | `ViewmodelConfig.luau` |
| … › Viewmodel › **ViewmodelController** | ModuleScript | `ViewmodelController.luau` |
| … › Viewmodel › **ViewmodelBuilder** | ModuleScript | `ViewmodelBuilder.luau` |
| … › Viewmodel › **Spring** | ModuleScript | `Spring.luau` |
| … › Viewmodel › **Items** | Folder | |
| … › Items › **Knife** | ModuleScript | `Items/Knife.luau` |
| … › Items › **Pistol** | ModuleScript | `Items/Pistol.luau` |
| … › Items › **Rifle** | ModuleScript | `Items/Rifle.luau` |
| … › Items › **Sniper** | ModuleScript | `Items/Sniper.luau` |
| ReplicatedStorage › **Weapons** | Folder | `src/ReplicatedStorage/Weapons/` |
| … › Weapons › **WeaponConfig** | ModuleScript | `WeaponConfig.luau` |
| … › Weapons › **WeaponDamage** | ModuleScript | `WeaponDamage.luau` |
| … › Weapons › **Client** | Folder | |
| … › Client › **WeaponController** | ModuleScript | `Client/WeaponController.luau` |
| … › Client › **BulletRenderer** | ModuleScript | `Client/BulletRenderer.luau` |
| … › Client › **WeaponHud** | ModuleScript | `Client/WeaponHud.luau` |
| … › Client › **DamageNumbers** | ModuleScript | `Client/DamageNumbers.luau` |
| … › States › **WallRunning** | ModuleScript | `Movement/Core/States/WallRunning.luau` |
| … › States › **Stomping** | ModuleScript | `Movement/Core/States/Stomping.luau` |
| ReplicatedStorage › **Mechs** | Folder | `src/ReplicatedStorage/Mechs/` |
| … › Mechs › **MechConfig** | ModuleScript | `MechConfig.luau` |
| … › Mechs › **MechBuilder** | ModuleScript | `MechBuilder.luau` |
| … › Mechs › **MechBody** | ModuleScript | `MechBody.luau` |
| … › Mechs › **Client** | Folder | |
| … › Client › **MechClient** | ModuleScript | `Client/MechClient.luau` |
| … › Client › **MechCamera** | ModuleScript | `Client/MechCamera.luau` |
| … › Client › **MechAnimator** | ModuleScript | `Client/MechAnimator.luau` |
| … › Client › **MechHud** | ModuleScript | `Client/MechHud.luau` |
| … › Client › **MountedGun** | ModuleScript | `Client/MountedGun.luau` |
| … › Client › **MechBeam** | ModuleScript | `Client/MechBeam.luau` |
| … › Client › **MechSword** | ModuleScript | `Client/MechSword.luau` |
| … › Client › **KitClient** | ModuleScript | `Client/KitClient.luau` |
| … › Client › **KitEffects** | ModuleScript | `Client/KitEffects.luau` |
| … › Client › **LoadoutWindow** | ModuleScript | `Client/LoadoutWindow.luau` |
| … › Mechs › **Kit** | Folder | `Kit/` |
| … › Kit › **KitConfig** | ModuleScript | `Kit/KitConfig.luau` |
| … › Kit › **MechKit** | ModuleScript | `Kit/MechKit.luau` |
| StarterPlayer › StarterPlayerScripts › **MovementClient** | **LocalScript** | `src/StarterPlayer/StarterPlayerScripts/MovementClient.client.luau` |
| ServerScriptService › **Movement** | Folder | `src/ServerScriptService/Movement/` |
| ServerScriptService › Movement › **MovementServer** | **Script** | `MovementServer.server.luau` |
| ServerScriptService › Movement › **SpeedSanity** | ModuleScript | `SpeedSanity.luau` |
| ServerScriptService › **Weapons** | Folder | `src/ServerScriptService/Weapons/` |
| ServerScriptService › Weapons › **WeaponServer** | **Script** | `WeaponServer.server.luau` |
| ServerScriptService › Weapons › **DamageService** | ModuleScript | `DamageService.luau` |
| ServerScriptService › **Mechs** | Folder | `src/ServerScriptService/Mechs/` |
| ServerScriptService › Mechs › **MechServer** | **Script** | `MechServer.server.luau` |
| ServerScriptService › Mechs › **KitServer** | **Script** | `KitServer.server.luau` |
| ServerScriptService › Mechs › **MechRemotes** | ModuleScript | `MechRemotes.luau` |
| ServerScriptService › Mechs › **MechCombat** | ModuleScript | `MechCombat.luau` |
| ServerScriptService › Mechs › **StatusService** | ModuleScript | `StatusService.luau` |
| ServerScriptService › Mechs › **Abilities** | Folder | `Abilities/` (ModuleScripts `Rockets`, `Dome`, `Drones`, `LaserPulse`, `Emp`) |
| ServerScriptService › Mechs › **MechService** | ModuleScript | `MechService.luau` |
| ServerScriptService › **TestArena** | **Script** | `src/ServerScriptService/TestArena.server.luau` |
| ReplicatedStorage › **Match** | Folder | `src/ReplicatedStorage/Match/` (`MatchConfig`, and `Client/` with `MatchHud`, `ShopWindow`) |
| ServerScriptService › **Match** | Folder | `src/ServerScriptService/Match/`: **Script** `MatchServer`, ModuleScripts `MapBuilder`, `MatchRemotes`, `Economy`, `Shop`, `Projectiles`, `Turrets`, `Creeps`, `Bots` |

Names matter: the scripts find each other by name. Everything not marked LocalScript or Script is a ModuleScript.

## Setup in Studio

### Option A: Rojo (fastest)

There are two places, and each has its own project file. Both contain all the code, and a `PlaceRole` module tells the scripts which place they're in.

| Place | Project file | Serve with |
|---|---|---|
| Match place | `default.project.json` | `rojo serve` |
| Lobby place | `lobby.project.json` | `rojo serve lobby.project.json` |

Open the matching place file in Studio and connect with the Rojo plugin.

**Going live:**
1. Both places live in one experience: the Lobby is the start place, the Match is a second place. Their PlaceIds are in `ReplicatedStorage/Lobby/LobbyConfig` (`LobbyPlaceId`, `MatchPlaceId`).
2. Publish with `./publish.sh` (both), `./publish.sh lobby` or `./publish.sh match`. It runs `rojo upload` through Open Cloud, so Studio doesn't need to be open. It needs an Open Cloud API key with **universe-places: Write** on the experience, either in `$ROBLOX_API_KEY` or in a `.roblox_api_key` file in the repo root (gitignored).
3. An upload builds each place purely from its project file: anything that exists only in a `.rbxl` (hand-placed parts, Lighting tweaks) is not published. That's why the project files also set the environment a Studio template would give you: `Lighting` (Future lighting, environment light, an `Atmosphere`, `Sky` and `Bloom`) and `Workspace.Terrain.Decoration` (the animated grass). Scripts can't change those at runtime. The match's orange haze and colour grade are applied on top of that by `MapBuilder` when a match starts.
4. Servers that are already running keep the old version until they close. **Restart Servers for Updates** in Creator Hub moves everyone over.
5. Teleports between the places only work live, not in Studio.

### Option B: by hand

1. In **ReplicatedStorage**, add a Folder named `Movement`.
2. Inside `Movement`, add a ModuleScript `MovementConfig` and three Folders: `Core`, `Bodies` and `Client`.
3. Inside `Core`, add the ModuleScripts `MovementController`, `MovementPhysics` and `Signal`, plus a Folder `States`. Inside `States`, add the ModuleScripts `Grounded`, `Sprinting`, `Crouching`, `Sliding`, `Airborne` and `Dashing`.
4. Inside `Bodies`, add the ModuleScript `CharacterBody`.
5. Inside `Client`, add the ModuleScripts `MovementInput`, `MovementCamera`, `MovementFeedback` and `MovementDebugHud`.
6. In **ReplicatedStorage**, add a Folder named `Viewmodel` containing the ModuleScripts `ViewmodelConfig`, `ViewmodelController`, `ViewmodelBuilder` and `Spring`, plus a Folder `Items` containing the ModuleScripts `Knife`, `Pistol`, `Rifle` and `Sniper`. Also add a Folder `Weapons` containing the ModuleScripts `WeaponConfig` and `WeaponDamage` and a Folder `Client` with the ModuleScripts `WeaponController`, `BulletRenderer`, `WeaponHud` and `DamageNumbers`.
7. In **StarterPlayer › StarterPlayerScripts**, add a **LocalScript** named `MovementClient`.
8. In **ServerScriptService**, add a Folder `Movement`. Inside it, add a **Script** named `MovementServer` and a ModuleScript named `SpeedSanity`. Add a Folder `Weapons` with a **Script** named `WeaponServer` and a ModuleScript `DamageService`, and a Folder `Mechs` with the **Scripts** `MechServer` and `KitServer`, the ModuleScripts `MechRemotes`, `MechCombat` and `StatusService`, and a Folder `Abilities` (ModuleScripts `Rockets`, `Dome`, `Drones`, `LaserPulse`, `Emp`). In ReplicatedStorage add the `Mechs` folder (see the table above), and add `WallRunning` and `Stomping` to the movement `States` folder. Optionally, also add a **Script** named `TestArena` directly in ServerScriptService.
9. Paste each file's contents into the matching script. Each file's header comment repeats its name, type and location.
10. Recommended project settings:
   - **StarterPlayer › CharacterAutoLoads** = true (default).
   - **StarterPlayer › EnableMouseLockOption** = false. The server also forces this, because Shift is sprint.
   - **First person is on by default.** `Camera.FirstPerson = true` sets `Player.CameraMode = LockFirstPerson` from both client and server. Set it to `false` for the normal Roblox camera; the character then faces the camera like shift-lock.
   - **Workspace › Gravity** stays at 196.2. Air gravity is shaped by the config instead.
   - Avatar: R15. **Game Settings › Avatar › Animation** can be Standard.
11. Press Play. In Studio the debug HUD shows automatically; **F3** toggles it.

### Controls

| Key | Action |
|---|---|
| WASD | Move |
| Shift (hold) | Sprint |
| Space | Jump; hold to auto-hop |
| C / Left Ctrl | Crouch; slide if fast enough |
| Q | Dash (2 charges). Look up first to **up-dash** straight up |
| 1 / 2 / 3 / 4 | AR / pistol / knife / sniper |
| Left click | Fire (guns) or slash (knife). Hold for full-auto and repeated slashes. |
| Right click | Aim down sights (AR), scope (sniper) |
| E | Board your mech (on foot). Hold to eject (in the mech). |
| R | Reload |
| P (or the ⚙ at the top right) | Settings: rebind any control |
| F3 | Debug HUD |

**Controller** (defaults):

| Button | Action |
|---|---|
| Left stick | Move; click it (LS) to sprint (stays on until you stop) |
| Right stick | Look (on foot and in the mech) |
| A | Jump / jets |
| B | Crouch; slide if fast enough. Closes menus |
| RB | Dash |
| RT / LT | Fire / aim (in a mech: left- and right-hand weapons) |
| X | Reload on foot; punch (or parry) in a mech |
| Y | Board your mech; hold to eject |
| LB | Mech special |
| D-pad left / right | Previous / next weapon |
| D-pad up | Use the upgrade terminal |
| D-pad down | Lobby: jump into your squad panel |
| View (touchpad on PlayStation) | Settings |

In menus (settings, upgrade bay, play-again vote, squad panel) the D-pad moves the selection, A presses and B closes. While a menu has the selection, the controller doesn't move your character, jump or fire.

**Consoles (Xbox, PlayStation):** the same controller support, plus:
- **TV layout:** on a TV-sized display (`GuiService.ViewportDisplaySize` = Large) the HUD and windows are drawn 1.5x bigger at 1080p and kept 5% in from the screen edges, which some TVs cut off. HUD panels opt in with `Controls.Hud(...)`; windows with `Controls.FitToScreen(...)`. The amounts are `TV_REFERENCE_HEIGHT` and `TV_SAFE` in `Settings/Controls`.
- **Button names:** hints show Cross / Circle / Square / Triangle / L1... on a PlayStation controller.
- **Settings menu:** only the controller column shows when there's no keyboard.
- **Turning it on:** scripts can't. In the [Creator Dashboard](https://create.roblox.com/dashboard/creations), open the experience's audience / access settings, tick **Console** in the device list and save. It's an experience setting, so it covers both places. The experience also needs its Content Ratings Questionnaire filled in.
- **Testing in Studio:** pick a console in the device emulator and open the Controller Emulator (**Emulation** tab > **Controller**), or plug in a real controller.

**Phones and tablets:** the movement system turns off Roblox's default touch controls (they'd fight it), so `Settings/Client/TouchControls` draws its own while the last input was touch:
- **Left half:** a floating joystick (put your thumb down anywhere and drag; push it all the way to sprint).
- **Right side:** FIRE, AIM, JUMP, CROUCH, DASH, RELOAD and SWAP on foot. In a mech the buttons change to FIRE, ALT, JETS, CROUCH, DASH, SPECIAL, PUNCH and EJECT (hold). BOARD only shows next to a mech you can board. In the lobby you just get JUMP, CROUCH and DASH.
- **Look:** drag anywhere else on the screen.
- **Menus:** tap; the ⚙ at the top right opens settings. Windows shrink to fit small screens, and HUD panels at the bottom right move up above the buttons.

Every device goes through one input layer, `Settings/Controls`: game code asks for actions (`"Jump"`, `"Fire"`, `"Special"`), never for keys, so keys, controller buttons and touch buttons all drive the same code.

These are the defaults. **Every control can be rebound in the settings menu** (`ReplicatedStorage/Settings`), keyboard/mouse and controller separately:
- Click a key slot, then press the new key. Fire and Aim also take a mouse button. Backspace clears a slot; clicking it again (or waiting 6 seconds) cancels. Most actions take two keys.
- A key used by two actions that are live at the same time shows in red (R as reload on foot and as the special in a mech is fine: they're never live together).
- **Reset to defaults** puts everything back.
- Binds are saved per player in a DataStore (`ServerScriptService/Settings/SettingsServer`, store `Keybinds_v1`) and follow you between the lobby and match servers. In Studio this needs **Game Settings › Security › Enable Studio Access to API Services**; without it binds still work but reset each session.
- How it works: `Settings/Keybinds` lists every action and edits the original config tables (`MovementConfig.Keys`, `WeaponConfig.Keys`, `KitConfig.Keys`, `MechConfig.Mech.Punch.Keys`) in place, so code that reads them live follows along; code that binds keys once listens to `Keybinds.Changed` and binds again. The mech HUD hints (`[E] BOARD MECH`, `[F] PUNCH`, ...) show your current keys.

> **Dash note:** Your mechanics list skipped item 5, but dash shows up everywhere else in the spec (the movement chain, the state list, the HUD and the camera kick). I implemented it as a short burst with a cooldown, bound to **Q**.

## Default values (feel targets)

| What | Default | Feels like |
|---|---|---|
| Walk / Sprint / Crouch speed | 16 / 27 / 8 st/s | Roblox-normal walk, sprint about 1.7× walk |
| Ground accel / sprint ramp / stop | 120 / 32 / 90 st/s² | 0→walk in 0.13 s, walk→sprint in 0.34 s, stop in 0.3 s |
| Ground turn rate | 20 rad/s | Turning keeps full speed; a 90° key change takes about 0.08 s |
| Overspeed friction on ground | 30 st/s² | Landing at 45 st/s bleeds to sprint in about 0.6 s |
| Jump velocity | 52 st/s | About a 5.7-stud jump, 0.42 s airtime |
| Gravity multiplier rise / fall | 1.2 / 1.45 | Snappy arc, not floaty |
| Bhop window | 0.10 s | No friction if you jump within it |
| Jump buffer / coyote time | 0.12 / 0.10 s | Forgiving input |
| Perfect hop gain | +2.5, ×0.8 each hop | A full chain adds at most +12.5 st/s |
| Air accel / air speed cap | 12 / 2.2 | About +10 st/s per second of perfect strafing at 27 st/s |
| Air forward steer | 3 rad/s | W + mouse turns in the air |
| Air max brake | 45 st/s² | Ground brake is 110 |
| Slide start / end speed | 18 / 11 st/s | Sprinting qualifies, walking doesn't |
| Slide boost / boost cooldown | +7 st/s / 1.25 s | |
| Slide friction / downhill gravity | 13 st/s² / ×1.6 | About 1.7 s slide on flat ground, accelerates downhill |
| Crouch height drop | 1.6 studs (HipHeight) | |
| Dash speed / duration / exit / cooldown | 62 st/s / 0.16 s / 34 st/s / 3 s | About 10 studs of burst |
| Soft cap / hard cap | 52 / 90 st/s | Excess above 52 decays with a 1.15 s half-life |
| FOV | 70 → 92 | Widens from 18 to 75 st/s |
| Server flag limit | 129 st/s averaged over 1 s | `90 × 1.3 + 12` |

## Tuning guide: the knobs that matter most

In rough order of impact:

1. **`Ground.OverspeedFriction`** decides whether momentum survives landing. Lower it to make momentum "stickier" and runs more forgiving. Raise it to make ground time costly so bhop timing matters more. This is the biggest single feel knob.
2. **`Bhop.Window`** sets how much skill a hop takes. 0.1 s is tight but humane; 0.05 s is hardcore. `AutoHop` + `AutoHopGetsBonus = false` lets casual players keep speed while only timed presses *gain* speed.
3. **`Air.SpeedCap`** (and `Air.Acceleration`) set strafe gain. Gain scales with roughly `SpeedCap²`, so small changes matter: 2.2 → 3.0 nearly doubles it. If `Acceleration × SprintSpeed / SubstepRate` drops below `SpeedCap`, the acceleration value becomes the limit instead.
4. **`Caps.SoftCap` / `SoftCapDecay`** set where skilled players plateau. Strafing and chaining reach an equilibrium a bit above the soft cap. Raise `SoftCapDecay` to pin speeds closer to the cap.
5. **`Slide.Friction` + `Slide.Boost` + `Slide.BoostCooldown`** set how valuable the slide is in the chain. A long boost cooldown stops slide-spam from out-earning bhops.
6. **`Jump.GravityMultiplier` / `FallGravityMultiplier` / `Velocity`** set airtime, which multiplies everything air-related. More airtime gives more strafe gain per hop.
7. **`Ground.Acceleration` / `Deceleration`** make it feel tight (high) or weighty (low). Below about 60 it starts to feel slippery.
8. **`Dash.ExitSpeed`** sets how much a dash feeds the chain. Since you exit at `max(entry, ExitSpeed)`, it's a floor, not a bonus, for fast players.
9. **`Air.SteerRate`** sets how much W-only air steering forgives players who can't strafe. 0 gives pure Source.

**Mechs:** copy `MovementConfig` (for example `MechMovementConfig`). Lower the accelerations, raise `Crouch`/`Slide` thresholds, set `Dash.LockVertical = false`, and so on. Then write a `MechBody` adapter that implements the body interface documented at the top of `MovementController`. Set the `MovementMaxSpeed` attribute on the mech model so the server check uses the mech's hard cap.

### Hooks for your own code

```lua
controller.StateChanged:Connect(function(new, old) end)
controller.Jumped:Connect(function(kind, perfectHop, hopChain) end)   -- kind: Ground|Slide|Coyote|Dash
controller.Landed:Connect(function(impactSpeed, airTime, bhopped) end)
controller.DashStarted:Connect(function(direction) end)
controller.SlideStarted:Connect(function(boosted) end)
feedback.Footstep:Connect(function(speed, material, intensity) end)  -- material-based footstep sounds
feedback.HardLanding:Connect(function(impactSpeed) end)
-- Server:
SpeedSanity.Exempt(player, seconds)      -- before launch pads / knockback / vehicles
SpeedSanity.Teleport(player, cframe)     -- server teleports that won't trip the check
```

Fill in asset ids in `Config.Feedback.Animations` and `Config.Feedback.Sounds` to enable the placeholder animations and sounds.

## First-person viewmodel (hands + knife)

You spawn holding a knife, rendered locally in first person and parented to the Camera. All of its motion is procedural and driven by the movement controller:

| Layer | What it does | Config |
|---|---|---|
| Hold pose | CS-style: forearm from the bottom-right, blade angled up-left with its flat side facing you | `Items/Knife`: `HAND_POSITION`, `FOREARM_DIRECTION`, `BLADE_DIRECTION` |
| State poses | Sprint swings the gun into a low carry; slide braces it up and rolls it over; wall runs lean it off the wall; dash throws it forward; slam hauls it over the shoulder. Each pose is a spring that overshoots and settles | `Poses`, `PoseSpring` |
| Air and jets | Floats up in the air; braced and rumbling while the jets burn | `AirPose`, `JetPose` |
| Run cycle | A "smile" curve walking; sprinting and wall running add a figure-8 of pitch and yaw so the gun pumps with every stride | `Bob` |
| Inertia | The hands lag behind acceleration (starting, stopping, turning, starting to fall) and wobble back | `Inertia` |
| Idle breathing | Slow vertical drift, fades out while moving | `Idle` |
| Look sway | Hands lag behind the mouse and roll slightly | `Sway` |
| Air lag | Hands drop while rising and lift while falling | `Air` |
| Strafe lean | Lean and shift with sideways movement; pull back when running forward | `Strafe` |
| Kicks | Spring impulses on jump, landing (scaled by impact), dash and slide start | `Kicks` |
| Draw | Swings up from below and overshoots home | `Equip` |
| FOV compensation | Keeps the hands the same size on screen while FOV widens with speed | `CompensateFov` |

**Moving the knife on screen:** edit the pose block at the top of `Items/Knife.luau`. Camera space is X right, Y up, −Z forward.
- `HAND_POSITION`: where the fist sits. The default `(1.3, -1.05, -2.0)` is right, down, and 2 studs forward.
- `FOREARM_DIRECTION`: which way the arm runs from the wrist back to the elbow.
- `BLADE_DIRECTION`: which way the tip points. Make Y bigger for a more upright blade, X more negative to lean it left.
- `BLADE_ROLL`: spins the blade about its length. The default 45 turns the edge away from you while still showing the flat; 0 shows the full flat with the edge facing down-left.

The hand and knife rotations are computed from these, so you never edit raw angles. With the defaults, the fist sits at about 52% right / 75% down from the screen centre, and the tip a quarter-screen right of the crosshair at about its height.

**`Scale` (default 0.5)** shrinks the whole viewmodel toward the camera. It looks identical on screen but takes half the physical space, so it clips into walls far less. Poses are authored at scale 1.

**Using real models:** create `ReplicatedStorage › ViewmodelAssets` and put a Model named `Arms` and/or `Knife` in it. Add an Attachment named `Grip` to each: the palm for the arms, the handle for the knife, with −Z pointing forward or toward the tip. They replace the placeholders automatically.

**For the inventory later:** an item is a module with `Name`, `Hold`, `Grip`, `Motion` and `Build()` (see the header of `Knife.luau`). Swapping is `viewmodel:Equip(item)`, which rebuilds the model and replays the draw animation.

## Weapons (AR, pistol, knife, sniper)

CS layout: **1** is the AR, **2** the pistol, **3** the knife and **4** the sniper. You spawn holding the knife; set `WeaponConfig.DefaultSlot = 1` to spawn with the AR out. Switching plays the new weapon's draw animation, and you can't attack until it finishes. Slots are set in `WeaponConfig.Loadout`.

**No running and gunning:** firing a gun drops you out of a sprint immediately, and you can't sprint again until 0.35s after your last shot. Aiming down sights also blocks sprint. Walking, sliding, jumping, air strafing and dashing all still work while shooting. The knife doesn't block sprint. Tune this with `WeaponConfig.SprintBlock`. Under the hood it's `MovementController:SetSprintBlocked(reason, blocked)`, which any system can use.

### Knife

Left click does a CS-style light slash, alternating right-to-left and left-to-right. Hold the button to keep slashing.
- **Damage and timing:** 35 damage, one slash every 0.42s, with the blade connecting 0.16s into the swing.
- **Reach:** 5.5 studs. A fan of rays across the swing means you don't need to be pixel-perfect.
- **Hitting a wall** throws sparks and bounces the knife back.
- The keyframes for both swings are in `Items/Knife.luau` (`Knife.Slash`).

### Guns

| | Pistol | AR | Sniper |
|---|---|---|---|
| Fire mode | Semi-auto, about 7 shots/s | Full-auto (hold), 600 rpm | Single shot, then it cycles itself |
| Magazine / reserve | 12 / ∞ | 30 / ∞ | 1 / ∞ |
| Reload | 1.05s, flick and slap | 1.65s, left hand swaps the magazine | 1.15s bolt cycle, automatic 0.12s after each shot |
| Body / head / limb | 24 / 48 / 18 | 20 / 40 / 15 | 110 / 275 / 77 |
| Falloff | Short: full to 20 studs, down to 50% at 70+ | Medium: full to 60, down to 65% at 160+ | None |
| Bullet | 700 st/s, amber | 950 st/s, cyan | 2500 st/s, thick violet bolt with a lingering trail |
| Spread | Tight; small movement penalty | Accurate first shot, blooms while spraying | Hopeless from the hip; ~0.04° scoped and still |
| Recoil | Single view kick per shot | Kicks stack while you hold, so the spray climbs | Huge kick plus an FOV punch |
| Aim | None | Holo sight, 50° | Full-screen scope, 20° |

Press R to reload, or it starts automatically when you pull the trigger on empty. Switching weapons cancels a reload, and every reload fills the magazine.

**Damage model** (`WeaponDamage`, shared by client and server): damage = weapon damage × hit zone × range falloff.
- **Zones:** head > body > limbs. The defaults are head ×2, body ×1, limbs ×0.75, in `WeaponConfig.ZoneMultipliers`, and a weapon can override them.
- **What counts as what:** body is the torso and root; limbs are the arms, legs, hands and feet. Hats and other accessories count as the part they're attached to.
- **Falloff:** each gun's `Falloff = { Start, End, Min }` gives full damage up to Start, then a linear drop to Min at End. No table means no falloff.
- **The sniper:** 110 body damage kills from 100 HP in one shot, limbs take two (77 each), and headshots do 275.
- **Knife:** its damage is flat, with no zones or falloff.

**Damage numbers:** a number floats above whatever you hit.
- **Adding up:** hits on the same target while its number is still showing add together, so a spray or a body-then-head combo shows the total. Each hit pops the number.
- **Fading:** it fades out 0.5s after your last hit.
- **Colours:** white for body, yellow for head, grey for limbs, red on a kill.
- They only show server-confirmed damage, so they're exactly what the target lost. Tune them in `WeaponConfig.DamageNumbers`.

**Sniper scope:** right mouse zooms to 20°. Once you're fully scoped, a full-screen black scope with crosshair lines replaces the view and the gun hides, CS-style. Each shot kicks the view hard, then the sniper unscopes to cycle: it rolls to show the breech, the left hand plucks out the spent glowing cell and loads a new one, and the bolt slams home. If you're still holding right mouse, it scopes back in.

**Aiming down sights (AR):** hold right mouse to aim, or set `WeaponConfig.Aiming.Mode = "Toggle"` for CS-scope style. Over 0.16s:
- The rifle moves to the centre of the screen with the holo sight's amber dot exactly on your aim point. The pose is computed from the sight's position, so it stays aligned at any zoom.
- The view zooms from 70° to 50°.
- Bob, sway and movement poses drop to 15% for a steady sight, and gun kicks are halved.
- Spread drops to 30% and view recoil to 60%.
- The crosshair fades out.
- Mouse sensitivity scales with the zoom so turning feels the same. Each weapon's `Aim.Sensitivity` multiplies on top (the sniper scope uses 0.75 for finer aim).

You can't aim while drawing or reloading. Tune it in `WeaponConfig.Weapons.Rifle.Aim` and `ViewmodelConfig.Aim`. Any weapon gets ADS by adding an `Aim` table to its stats and an `Aim.Hold` to its item.

**Animations** are all procedural (no assets needed):
- **Draw:** each gun swings up from below with its own motion.
- **Fire:** the slide (pistol) or bolt (AR) blows back, the muzzle flashes and lights up, and the gun and your view kick. On empty, the slide or bolt holds open.
- **Pistol reload (1.05s):** the gun flicks up and rolls, the energy cell spits out tumbling, a left hand comes up from below with a fresh one and slaps it in, and the slide slams home if it was empty.
- **AR reload (1.65s):** the left hand yanks the magazine and flings it spinning, dips off-screen for a fresh one, slaps it home, and on an empty reload reaches over and rips the charging handle.
- **Sniper bolt cycle (1.15s, after every shot):** the right hand lets go of the grip, flips the bolt up, rips it back (the spent round spins out of the port), drives it forward, slams it down and drops back onto the grip.
- Every reload snaps in with anticipation and overshoot, and settles with a bounce. Timelines are `RELOAD_STYLES` in `WeaponController`; per-gun motion (tilt, how far mags fly, spin) is each item's `Reload` table.

**Gun models** are built from parts in `Items/Pistol`, `Items/Rifle` and `Items/Sniper`: rails with teeth, serrations, ejection ports, pins, grip panels, slotted handguards, ported muzzle brakes, a hooded holo sight, a scope with turrets, a folded bipod, and glowing accents. The same models are held in third person.

### Third-person animation (what other players see)

`Movement/Client/CharacterAnimator` animates every R15 player character procedurally on every client and replaces Roblox's default `Animate` script (R6 characters keep the defaults). It poses the joints in `PreSimulation`, after the Humanoid's built-in Animator has run (posed earlier, the Animator wipes it every frame and bodies stand stiff), and places held guns on the rendered frame so they don't trail the hands. A rig whose joints get replaced (streaming, respawn) is rebuilt automatically.
- **Moving:** a run cycle with knee lift, toe-off, a bounce on every step and hips twisting against the shoulders; sprinting lengthens the stride; free arms pump. Crouch walking folds the legs.
- **Slide:** lead leg out, trailing leg tucked, leaning way back, free arm out for balance.
- **Wall run:** leaning off the wall.
- **Air:** knees tuck going up, legs reach down coming down. **Jets:** legs trail behind and swing, body pitched into the flight.
- **Dash:** a lunge. **Slam:** a cannonball. **Seated:** sitting.
- **Looking up and down** bends the waist and neck.
- **Held gun:** the equipped weapon sits in front of the chest pointing where the player aims, and both arms are solved onto it (two-bone IK). Sprinting swings it into a low carry, reloading cants it with the left hand at the magazine, and shots kick it and flash the muzzle. The knife rides in the right hand. Your own is hidden in first person.

Every pose is a spring that overshoots slightly; the run cycle is layered on top so strides stay crisp. Your own body uses your controller's state directly; other players' state comes from `MoveState`, `WallSide`, `Jets` and `AimPitch` on their character (mirrored by `MovementServer`), plus `Weapon` and `ReloadEnd` (set by `WeaponServer`). Tuning: the `A`, `HOLDS` and `GUN_POSES` tables at the top of the module.

**How shots and slashes are checked:** your client shows the action instantly and reports what it hit. The server re-checks everything before applying damage:
- **Shots:** fire rate, ammo, draw time and reload time.
- **Bullet hits:** the bullet must have had time to get there, the point must lie on the shot's line, the target must really be there, and no wall can be in the way.
- **Knife hits:** the knife must be out, the swing rate respected, the target within reach, and no wall in the way.

Other players see your bullets, and you get a hit marker when the server confirms: yellow for a headshot, red for a kill. All tolerances are in `WeaponConfig.Server`.

**Sounds:** fill in `WeaponConfig.Sounds`. Each gun has fire, dry fire, draw, magazine out/in and slide/bolt rack. The knife has draw, swing, flesh hit and wall hit. Empty ids are silent.

The gun fire sounds and the jetpack dash are original effects synthesized by `tools/generate_sfx.py` (`python tools/generate_sfx.py`) into `assets/sfx/`. To use them, import the WAVs in Studio (**View → Asset Manager → Bulk Import**), copy each one's asset id, and paste it as `"rbxassetid://<id>"`:

| File | Goes in |
|---|---|
| `dash_jetpack.wav` | `MovementConfig.Feedback.Sounds.DashWhoosh` |
| `sniper_laser.wav` | `WeaponConfig.Sounds.Sniper.Fire` |
| `rifle_pulse.wav` | `WeaponConfig.Sounds.Rifle.Fire` |
| `pistol_blaster.wav` | `WeaponConfig.Sounds.Pistol.Fire` |

**Adding a weapon:**
1. Add its stats under `WeaponConfig.Weapons`.
2. Create an item module in `Viewmodel/Items`. Copy `Rifle.luau` for a two-handed weapon or `Pistol.luau` for a one-handed one. It needs a pose, the groups `Magazine`, `Flash` and a blowback group, a `Muzzle` part, a `Reload` table, and `LeftHand` for two-handed.
3. List it in `WeaponConfig.Loadout` and add a key to `Keys.Slots`.
4. Add it to `ITEMS` in `MovementClient`.

**Mech size:** mechs are 1.5× (`MechConfig.Mech.Scale`). The model is built at 1x and scaled; size-dependent distances (probes, camera, punch / sword / ram / electric reach, strides) are written for 1x and scaled at the end of `MechConfig` and `KitConfig`.

**Pilot wall running** is on (`MovementConfig.WallRun.Enabled`); the camera leans away from the wall. Run along a wall and jump at it to latch on.
- **Latching:** you keep your speed and any upward momentum, and a fall is caught.
- **During the run:** gravity starts near zero and eases in, so the run arcs down. A gentle pull keeps you on the wall, and short gaps like window frames don't knock you off.
- **Leaving:** jump to kick off (out, up, and toward where you're looking), crouch to drop.

**Up-dash:** dash while looking up (past 35°) to launch straight up, about 18 studs, for scaling buildings. It works from the ground, mid-air and off a wall run (`Dash.UpDash`). Pilots now have **2 dash charges** (3s each). Mechs don't up-dash; they have jets.

**Stairs** in city buildings are a smooth invisible ramp under visual steps, because step-ups snag the movement controller.

## Lobby

Everyone loads into the **lobby place**: a hangar with a movement playground (ramps, wall-run walls, crates, a catwalk). There are no weapons or mechs here.

**Deployment pads.** Four glowing rings stand along the front, each with a sign above it and a showcase mech behind.
- **Joining:** run into a ring to join that squad (up to 4); step out to leave.
- **Refused:** a full, locked or launching squad pushes you back out, and so does a squad that kicked you.

**The host** is the first one in, marked with a crown. If they leave, the longest-waiting member takes over. Hold **G** for a cursor to use the squad panel:
- **Kick:** removes a member, who can't rejoin that pad until it launches or empties.
- **Lock:** stops anyone new from joining.
- **Fill with AI:** empty slots get AI opponents (on by default).
- **START / CANCEL:** a 5-second countdown (shown on the sign and on everyone's screen). Anyone can still step out; the host stepping out cancels it.

**Launch:** the squad is teleported together to a fresh reserved server of the match place (`TeleportData`: party, host, fill AI).
- **Who plays:** that server waits up to 20s for everyone, then plays only that squad. Anyone else who lands there is sent back.
- **After the results:** a 15-second vote with **PLAY AGAIN** and **BACK TO LOBBY**. If every squad member votes Again, a new match starts on the same server; otherwise everyone goes back to the lobby. BACK TO LOBBY takes you back immediately.

**Studio:** teleports don't work in Studio. In the lobby place a launched squad plays its match on the same Studio server: the map builds 4000 studs away from the hangar, and you're dropped back at the lobby spawn afterwards. Opening the match place directly still runs matches with whoever is there (the old behaviour).

Tuning is in `LobbyConfig`: pad count and radius, squad size, countdown, fill-AI default, cursor key, how long to wait for the squad, and results time. The scripts are `ServerScriptService/Lobby` (`LobbyServer`, `LobbyBuilder`, `LobbyBridge`) and `ReplicatedStorage/Lobby/Client/LobbyHud`.

## Match (4 players, 10 minutes)

`ReplicatedStorage/Match/MatchConfig` runs the game. With `Mode = "Match"` (the default) the server generates the map and runs matches back to back. Set `Mode = "TestArena"` to get the old test arena and free kit window instead.

**The map** is regenerated every match (it clears `Workspace.Terrain` when it does).
- **Bases:** four on the diagonals, each a bowl ringed by mountains too tall to jet over, with one opening facing the city (like a cornucopia).
- **Base forcefields:** until the battle starts, each base sits under a forcefield dome. You can walk through it and shoot out of it, but every shot, rocket, laser, beam, EMP or melee hit coming in from outside is blocked, on screen and on the server. The domes drop when the battle starts.
- **Base repair drone** (`MatchConfig.BaseHeal`): while you're on foot inside your own base (prep and battle), a little cream-and-green drone flies out to hover over your shoulder and heals you at 15 health a second, with a pulsing green beam into your chest. "✚ REPAIRING" shows under your crosshair while it works. It only heals the pilot, not the mech, and leaves when you walk out or board. Everyone sees everyone's drones (the server sets the pilot's `HealDrone` attribute; `Match/Client/HealDrones` draws them).
- **The city:** a 5 × 4 grid of big blocks, about 860 × 620 studs, mostly commercial. It has 40-stud asphalt streets for mechs, and blocks are split by 12-stud alleys that only pilots fit through.
  - **Commercial buildings:** up to 5 storeys, with storefront windows and shop fascias at street level, signs, and billboards on some roofs.
  - **Street furniture:** dead traffic lights at intersections and bus shelters.
  - **Commercial blocks:** 2–4 walk-in buildings of 2–4 storeys plus a walkable roof, with stairs inside and big upper windows to shoot out of. Dumpsters sit in the alleys.
  - **Residential blocks:** rows of 1–2 storey houses with pitched roofs, front yards and picket fences, and a back alley between the rows.
  - **Other blocks:** parks, plazas and a parking lot.
  - **Streets:** lane markings, crosswalks, streetlights, abandoned cars, hydrants and barriers.
- **Destructible buildings:** walls, upper floors and stairs. Each flight of stairs breaks as one piece (`Map.StairHealth`). Every wall and floor piece has health (4 per square stud, 60–500). Shoot it, knife it, punch or slash it with a mech (×2 damage), stomp near it, or hit it with rockets or the Sunder Laser. It bursts apart, and nothing falls down. Ram dashes still ignore walls. Tune it with `Map.WallHealthPerArea` / `WallHealthMin` / `WallHealthMax` and `MechConfig.Mech.WallDamageMultiplier`.
- **Recently hit by a catastrophe:**
  - **Buildings:** some have a collapsed top storey, and some have blast holes.
  - **Streets:** most cars are just abandoned, with a few burnt or flipped. About half the streetlights still work, and some lean or have fallen. There are craters, rubble heaps, rooftop smoke columns and fires still burning.
  - **Light:** a dusty orange haze. During a match `Lighting` is changed: Atmosphere, colour grade, late-afternoon time.
  - **Tuning:** `MatchConfig.Map` (`CollapseChance`, `BlastHoleChance`, `Craters`, `RubbleHeaps`, `SmokeColumns`, `Fires`, `Atmosphere`).
  - **Ground:** terrain, grass outside the city and asphalt inside it, so hills blend in and no grass grows through the streets.
- **Plains:** between the city and the bases there are rolling hills, rock clusters and groves of trees and bushes for cover. Leaves stop bullets, but mechs walk through them. The straight lanes from each base opening stay clear.

**Phases.**
| Phase | Length | What happens |
|---|---|---|
| Prep | 5:00 | Farm scrap, bank it at home, upgrade at your terminal. Pilots revive at their base (3s). Mechs can fight, but a destroyed mech is gone for good. |
| Battle | 5:00 | The shop closes and base turrets stand down. A pilot who dies is **eliminated**; their mech stays, empty, for anyone to take. Last pilot standing wins; at time-out the survivor whose mech has the most health left wins. |
| Ended | 0:12 | Winner shown, then a fresh match. |

You can get in and out of your mech any time (E). There's no repair except Repair Drones.

**Pilots and mechs are separate.** The goal is to be the last pilot standing.
- **Stealing:** any empty mech can be boarded by anyone ("[E] STEAL MECH"), and whoever climbs in owns it.
- **Kit:** the mech's kit and stars go with it. The previous owner is left without one until they take another, and the upgrade bay works on whatever mech you own now.
- **Death:** a pilot dying, or being eliminated, leaves their mech standing there.

**Scrap.**
- **Crystals** grow at random spots in the city, mostly inside the buildings (32 at a time). Shoot or knife one apart (120 HP) and it bursts into 40 scrap worth of shards. A new crystal grows somewhere random a minute later.
- **Loose scrap:** 24 piles of 20 lie outside building doors in the streets and alleys, topped back up every 20s.
- **Scrap deposits:** glowing ore mounds in the middle of the streets (22 at a time). Shoot or punch one open and it bursts into shards in its colour. The richer the tier, the closer to the centre it grows:

  | Tier | Scrap | HP | Where |
  |---|---|---|---|
  | Blue | 30 | 100 | Mostly the outer streets |
  | Green | 70 | 180 | Mid-city |
  | Red | 160 | 340 | Toward the centre (sparkles) |
  | Yellow | 420 | 750 | Dead centre only; one at a time, regrows there 2 min after it's cracked |

  A cracked deposit regrows somewhere random after 75s. Tiers, odds by distance (`Bands`) and counts are in `MatchConfig.Deposits`.
- **Hoarding:** your unspent scrap (carried + banked) makes you a target. Over 800 you glow for everyone else; at 1000 or more you're visible through walls. Your HUD warns you when it's you (`Economy.GlowAbove` / `RevealAt`).
- **Grunts** shoot slow bolts you can strafe and hide from, and drop scrap when killed. Three kinds:

  | Grunt | HP | Weapon | Scrap |
  |---|---|---|---|
  | Grunt | 70 | Rifle: 3-shot bursts | 20 |
  | Heavy Grunt | 140 | Assault rifle: 10-shot fast bursts | 35 |
  | Rocket Grunt (battle only) | 90 | Slow rockets: splash, 70 to mechs (5x a rifle bolt) and a 1.5s stun | 30 |

  Grunts are animated on every client by `CharacterAnimator` (the same procedural run, poses and two-handed hold as players): rifles across the chest, the launcher on the shoulder, raised and aimed only while they have a target, kicking and flashing on every shot. Shots leave from the drawn gun's muzzle. Heavies wear armour and a pauldron; Rocket Grunts carry a backpack of spare rockets.

  **Eye burst** (every grunt, `MatchConfig.Creeps.EyeBurst`): within 60 studs, every 5-9 seconds a grunt drops its gun to the hip, plants a foot and steps 3 studs in, leans over the front knee and fires 4 quick red bolts from alternating eyes (8 damage to pilots, 15 to mechs). Its head snaps back with each bolt and its eyes flare red. The gun waits until the burst is over. The pose comes from the grunt's `EyeBurst` attribute (the server time it started), so every client sees the same thing.

  Each spawn has a 33% chance to be a Heavy, and there's at least one in every 6. Rocket Grunts join the mix (20%) once the battle starts.
- **How many:** every participant has a share of 2 grunts (8 in a 4-player match). Your share scales with the scrap you're **carrying**: x(1 + carried / 111), so 0 scrap = x1 and 1000 = x10, and it refills that many times faster (x1 = one grunt every 12.5s while your share is short). The battle multiplies it all by 5 again. Hard cap: 60 grunts at once.
- **Where from:** while you're out in the field your share comes for you: they appear 110-260 studs away at a spot no player can see (inside a building, behind a corner; raycast from every player's eyes, looking through glass) and run over along a path. Shares of players in their base, or out of the match, spawn at hidden building doors and patrol.
- Walking over shards (or driving over them in your mech) **carries** them. Carried scrap **banks** the moment you're back inside your base. Only banked scrap can be spent. **Dying drops everything you carry.** There's no passive income.

**Upgrades.** Use the terminal in your base (F) during prep.
- Everyone starts with the base mech: Standard Hull, Laser Gatling and Standard Dash at 1 star, and no special.
- **UPGRADE** adds a star to a part, up to 5. Costs rise per star (80, 140, 220, 320), so maxing one part costs 760 and spreading out is usually better. Each star adds:
  - **Defense:** +15% health, plus electric field / barrier strength.
  - **Weapon:** +12% damage on every mech weapon and melee.
  - **Movement:** faster dash recharge, +1 charge at 3 and 5 stars, and a stronger blink / fire / ram.
  - **Special:** stronger and shorter cooldown.
- **SWITCH** buys a different option at 1 star (150, or 200 for a special) and refunds 50% of what you'd put into the old one.
- Your mech is refitted where it stands and keeps its damage.

**Base turrets.** Each base has an indestructible turret that fires a slow laser every 0.5s at any other player's pilot or mech inside the base. It aims where you are, not where you're going, so keep moving. It's on during prep only (`Turret.ActiveInBattle`).

**AI opponents** fill empty slots, and hand theirs over to a player who joins during prep.
- **Prep:** they path to the nearest crystal or deposit (a richer one is worth a detour), harvest it, grab shards, head home once carrying about 120 (or near the end of prep) and buy random upgrades.
- **Battle:** they climb into their mech and hunt the nearest enemy, circle-strafing and dashing. If they have no mech, they go and steal the nearest empty one, and fight on foot if there isn't one.
- **Movement:** smooth pathing (resuming from where they are, following waypoints every frame), constraint-based mech turning, and the same procedural third-person animation as players (`CharacterAnimator` on every client), rifle in hand.
- **Limits:** they only buy parts they can use (hull / gatling / dash stars, Fortified, Electrified, Scorch Dash) and never use specials.

**HUD.**
- Phase and timer at the top; scrap carried and banked at the top left; pickup popups; and a HOME marker over your base while you carry scrap.
- **Battle warnings:** "BATTLE IN 1 MINUTE" and "BATTLE IN 30 SECONDS". The timer pulses red for the last 30 seconds, and a big 10-second countdown beeps you into the battle (`Phases.PrepWarnings` / `Countdown` / `CountdownSound`).
- When you're eliminated, the camera follows someone still in.
- **Battle ping:** every 10s of the battle, every pilot and grunt within 300 studs shows a heartbeat-sensor blip on their chest for 0.5s: a dark red core with a two-beat pulse. It shows through walls and through the hull of the mech they're piloting, and it's sized in world units, so far-away blips are small (`MatchConfig.Ping`).
- **Mech damage:**
  - **Below 50% health:** a mech throws bursts of sparks from its hull and arms, with flashes of light.
  - **Below 25% health:** it also pours thick black smoke and burns, and wrecks smoke too.
  - **Pilot HUD:** a pulsing HULL DAMAGED / HULL CRITICAL warning.
  - **Tuning:** `MechAnimation.SparkBelow` / `SmokeBelow`, plus an optional crackle sound in `MechSounds.DamageCrackle`. The hit that cracks a cockpit shield pops a blue broken-shield symbol over the damage number.

**Studio shortcuts:** F6 skips to the next phase, F7 adds 500 banked scrap (`MatchConfig.Dev`).

**Tuning:** phase lengths, map sizes, crystal count / value / respawn, turret and grunt stats, and AI behaviour are all in `MatchConfig`. Star costs and effects are `KitConfig.Stars`.

### Testing switches (Studio only)

`MatchConfig.Testing` lets you try everything without farming. It only ever applies in Studio playtests (a live server ignores it), and the output prints which switches are on when a match server starts.

| Switch | Default | What it does |
|---|---|---|
| `Enabled` | `true` | Master switch. Set `false` to play Studio matches normally. |
| `InfiniteScrap` / `Scrap` | `true` / 99,999 | Your banked scrap is topped back up after every purchase. It doesn't make you glow or show through walls. AI opponents still farm normally. |
| `ShopAnywhere` | `true` | Upgrade without going back to your base. |
| `ShopKey` | `B` | Opens the upgrade bay wherever you are (you still need a mech). |
| `ShopAnyPhase` | `true` | The upgrade bay stays open during the battle. |
| `PrepTime` / `BattleTime` | `nil` | Shorter phases, e.g. `PrepTime = 30` to reach the battle fast. `nil` keeps the normal lengths. |
| `Grunts` | `true` | `false` turns grunts off. |

## Mechs

Every life you get **one mech**; there's no mech respawn. It spawns in front of you and you start already climbing in. If it's destroyed you're on foot until you die.

### Controls (in the mech)

| Input | Action |
|---|---|
| WASD / mouse | Move / aim (third-person, over the right shoulder) |
| Shift | Boost run |
| Space | Jump. Press again in the air for **jump jets** (hold to keep thrusting) |
| Q | Dash (3 charges) |
| C / Ctrl (in the air) | **Stomp**: slam down, area damage and knockback on landing |
| Left click (hold) | **Laser minigun**: spins up, then fires 20 bolts/s until it overheats (your kit can swap this, see below) |
| Right click | Your kit's right-click: shoulder weapon, Barrier Shield or parry |
| F or V | **Punch** with the left fist (F parries with Sword + Barrier) |
| R | **Special** ability (hold R to lock on with Swarm Rockets) |
| L | **Kit window** (testing) |
| Hold E | **Eject** |

### Movement

The mech uses the same movement controller as the pilot, through `MechBody` and `MechConfig`, so momentum works the same way: speed carries between ground, air, dashes and wall runs.
- **Dash meter:** 3 charges, shown as 3 segments at the bottom of the screen. Each charge refills in 1.8s, starting 0.5s after you last used it.
- **Jump jets:** these burn the same meter (a full meter is about 3.5s of thrust) and improve air steering. The meter glows amber while they burn.
- **Wall running:** jump at a wall while moving fast along it and you'll latch on, running at up to 44 studs/s with reduced gravity for up to 3s. Jump to kick off, Ctrl to drop. Touching a wall refunds air dashes.
- **Stomp:** a 140-stud/s slam from at least 7 studs up. It does 70 damage at the centre falling to 20 at 18 studs, with knockback, and 60% damage against mechs.

All of these are generic movement states, so they're switched off for the pilot by default. To give pilots wall running, set `WallRun.Enabled = true` in `MovementConfig`.

### Damage

All damage goes through `DamageService`.

| Hit | Effect |
|---|---|
| Body | Mech health (2500) |
| **Vent** (glowing amber panel on the back) | ×2.5, a weak point; shows as a yellow damage number |
| **Cockpit**, *from the front only* | Hits the **shield** first (400, regenerates 80/s after 5s with no cockpit hits). Once it's broken, the **pilot** takes 40% of the damage. Shield hits show cyan and pilot hits orange. |
| Pilot directly | Impossible; they're sealed in. |

At 0 health the mech blows up and the pilot is thrown clear. If the pilot dies, the mech goes with them.

### Boarding and eject

- **Boarding:** the mech kneels, the canopy hinges open, and you leap in on an arc while the camera swings out to third person. Press E near your mech to board.
- **Eject:** hold E for 0.45s. You're thrown out of the hatch at 95 studs/s upward, keeping the mech's momentum, and first person and your last weapon come back.

### Laser minigun

Mounted on the right arm, aiming where the camera points.
- **Firing:** it spins up for 0.35s, then fires red bolts at 1400 studs/s.
- **Damage:** 9 per bolt (×1.5 to a pilot's head), with falloff from 120 to 320 studs.
- **Overheat:** each bolt adds heat (60 bolts, 3s of fire, from cold to full). Let go and it cools after 0.35s, taking about 1.8s from full. At 100% it **overheats**: it stops, the barrels wind down and it's locked until it has fully vented (2.5s). The heat bar sits bottom-right and blinks "OVERHEATED" while locked. The barrels glow orange as they heat, and other players see the glow too.
- **Server checks:** it's validated like every other gun. The server only accepts it from a pilot, with shots starting near the mech. It tracks heat too, with some slack, so a client that ignores the overheat still gets locked out.

### Punch

F or V swings the left fist: a 0.12s wind-up, then the swing, with the hit landing 0.2s after the press. You can punch every 0.75s, and the mech lunges forward a little as you swing.
- **Reach:** a box 15 studs out in front of the hull, tall enough to reach pilots on the ground. Aim up or down to punch high or low. Walls block it.
- **Damage:** 100 to a pilot on foot (one punch kills at full health), and 220 to a mech's body. From **behind** it lands on the vent (×2.5 = 550).
- **Knockback:** what you hit is thrown back and up; mechs get half as much.
- **Server checks:** the client sends where the punch starts and where you're aiming; the server checks that's at your mech and the cooldown, then works out the hits itself.

Your own swing is animated immediately; other players see it when the server accepts it.

### Mech kit

On top of the base mech you pick **one option per category**. The catalog, every description and every number live in `Mechs/Kit/KitConfig`. For testing, press **L** (on foot or in the mech), click your picks and press **APPLY + REBUILD**: your mech is rebuilt with the new kit straight away. Set `Window.RebuildMechOnApply = false` to make picks apply on your next life instead. The plan is to turn this into the in-match upgrade screen later (farm resources, then spend them).

**Buttons.** The minigun is left click and the weapon pick goes on right click. Picking the **Barrier** gives right click to the shield, so your weapon pick moves onto left click in place of the minigun. The **Arc Blade** always replaces the minigun; its parry is on right click, or on F if you also picked the Barrier.

| Category | Option | What it does |
|---|---|---|
| Defense | Fortified Hull | Double health (5000), one fewer dash charge (`Fortified.DashChargePenalty`) |
| Defense | Electrified Hull | Anything within about 2 studs of the hull takes 100/s (mechs) or 48/s (pilots) and is shoved off. Punching, slashing, ramming or stomping it shocks the attacker for 120 (mech) / 40 (pilot) |
| Defense | Barrier Shield | Hold right click: a 900 HP frontal shield you can fire through. Slows you to 85%. Regenerates 150/s after 3s; if it breaks it's locked for 4s |
| Weapon | Scatter Cannon | 10 pellets × 16, every 0.8s, falloff 20–70 studs |
| Weapon | Lance Beam | Continuous beam, 100/s ramping to 300/s after 1.5s on the same target, 170-stud range, overheats in about 3.3s. It looks the part: a thin violet thread that thickens, turns hot pink then inferno orange with a white-hot core, grows up to three twisting strands, and sets the target ablaze as the lock holds (everyone sees it, from the server's `BeamRamp`) |
| Weapon | Arc Blade | Replaces the minigun. Slash every 0.42s for 240 (mechs) / 100 (pilots), each swing lunging forward without using the dash meter. Hitting a mech from behind lands on the vent. Parry (0.5s window, 1.1s cooldown) deflects bullets from the front, sending half the damage back at the shooter. +1 dash charge; dashing slashes what you pass through |
| Movement | Blink | The dash teleports you 32 studs (stops short of walls) |
| Movement | Scorch Dash | A 1.5x longer dash that lays a 16-stud-wide strip of fire (about 45 studs long, including a moment after the dash) lasting 2s; standing in it burns for 70/s (mechs) or 18/s (pilots), lasting 2s after you leave |
| Movement | Ram Dash | Dashing into a mech or pilot deals up to 260 / 100 (scaled by speed), knocks them back and bounces you off. Walls do nothing |
| Special | Swarm Rockets (10s) | Hold R to lock targets near the crosshair, release to fire homing rockets (90 mech / 45 pilot each). Special stars add rockets and blast: 6 / 9 / 12 / 15 / 18 rockets, and you can lock as many targets as you have rockets (rockets are shared out between the locks). The splash grows from 8 to 14 studs and from half to 82% of the damage, with more knockback. A dash can shake them |
| Special | Bastion Dome (15s) | A 22-stud dome with 1500 HP for 7s. Blocks shots and rockets from outside; anyone can walk through it |
| Special | Repair Drones (20s) | 3 drones heal 45/s each for 8s. 120 HP each, so they can be shot down |
| Special | Sunder Laser (10s) | A 1s charge (slowed to 40%): an energy orb swells at the chest, energy streams into it and lightning crackles onto it. Then a massive piercing beam (5-stud blast radius): 650 to mechs, 200 to pilots, stopped by walls, barriers and domes. It snaps open, holds for almost a second with energy rings racing down it and the far end detonating over and over, shakes everyone nearby, then collapses |
| Special | EMP Burst (12s) | Within 32 studs: mechs are stunned for 2s (no dash, jets, stomp, weapons or abilities; half speed; barrier, parry and electric field off), drones knocked out, enemy domes popped. Pilots on foot are slowed for 3s with screen static |

**Counters:** EMP beats the dome, drones, barrier and electric field. The dome and barrier stop rockets and the laser. Electrified punishes the blade, punches and rams.

**Server checks:** the server rebuilds every stat from the mech's kit attributes. It only accepts a weapon, melee profile or ability that's in that mech's kit, checks every cooldown and fire rate and that each attack starts at the mech, and finds melee, rocket, laser and EMP hits itself. Stunned mechs can't do any of it. Shotgun pellets are accepted as one volley of up to 10. The beam's damage ramp is tracked on the server.

**Test targets:** the arena has a mech target area south of the walls: a plain mech, an Electrified one (don't touch it), and a strafing Fortified one. They face north, so their vents are on the far side, and they rebuild 3s after being destroyed.

### Animation

`MechAnimator` runs on every client for every mech. Poses are heavy springs with a little overshoot, and the stride is layered on top so it never smears:
- **Walking:** the hip swings forward fast and pushes back slowly while planted, the knee lifts on the swing, the toes push off, the body drops onto each footfall and sways over the planted leg, and the waist twists with the stride. Each step of your own mech thumps the camera (`FootfallShake`).
- **Landing:** the body squashes down and springs back, harder the faster it fell.
- **Air:** knees tuck rising, legs reach down falling. **Jets:** legs trail behind the motion and swing like a pendulum, the body pitches into the flight, and the thrust makes it shudder.
- **Dash:** a lunge with the legs split. **Stomp:** knees up, hunched, fist cocked. **Slide:** one leg out, one tucked.
- **Wall run:** the body leans away from the wall.
- **Boarding:** the kneel.
- **Moving parts:** the canopy hinge, barrel spin, the gun arm following its pilot's aim, thruster flames, and the shield glow fading as it's worn down.
- **Kit:** blade slashes and the parry guard, the barrier raised with the left arm up, drones orbiting, the laser charge glow, the EMP stun slump, and other players' beams.

Other players' mechs animate from their real velocity plus state their pilot reports to the server. A mech's rig is rebuilt whenever joints arrive (refits, respawns, streaming), and mechs stream in as one piece, so none are left rigid.

### Effects and star levels

`Mechs/Client/MechFX` makes the mech kit loud: muzzle flashes with light, glowing casings out of the minigun, thick tracers, spark-spraying impacts, fireball explosions with shockwave rings and smoke, lightning, afterimages, dust, and screen shake for anyone nearby. Everything scales with the star level of the kit category doing it:

| Stars | What changes |
|---|---|
| 1 | Base: flashes, tracers, explosions |
| 2 | Sparks from muzzles; dashes blow a ring out the back |
| 3 | Tracers leave trails; explosions and slams add a second ring; a power aura (sparks and glow in the category's colour) crackles on the hull |
| 4 | Lightning off impacts, explosions and the Sunder Laser / Lance Beam; jets burn blue-white |
| 5 | Hottest colours, biggest everything; slams split the ground with lightning |

Sizes, light and particle counts grow from 1x (1 star) to 2.4x (5 stars), and colours run hotter toward white. Weapons use Weapon stars; rockets, laser, EMP and dome use Special stars; dashes, jets, landings, slams and blinks use Movement stars; the Electrified shock uses Defense stars. The sword leaves a glowing slash trail (longer with stars), hard landings and sprint footfalls kick up dust, and melee hits burst where they land.

**Tuning:** everything is in `MechConfig`: movement values, `Mech` (health, shield, vent, eject, stomp), `MechCamera`, `MechAnimation` and `MechSounds`. Punch tuning is `Mech.Punch` (its pose is `MechAnimation.PunchWindup` / `PunchStrike`). The minigun's stats, including `Heat`, are in `WeaponConfig.Weapons.MechMinigun`; the kit weapons are `MechShotgun` and `MechBeam` there, and everything else in the kit is in `Mechs/Kit/KitConfig`.

## Test arena

`ServerScriptService › TestArena` builds a movement test course in `Workspace.TestArena` every time you press Play. It's generated from code, so it stays in sync through Rojo. By default it **only builds in Studio** (`StudioOnly`), and it makes you spawn on the arena. The arena floor is 20 studs up, so it never clashes with a Baseplate.

You spawn in the centre facing north. Each station has a floating sign.

| Direction | Stations | What to test |
|---|---|---|
| **North** | 500-stud runway with markers every 25 and arches every 100 | Sprint ramp, bhop chains, air strafing, top speed |
| | Slide lane: bars with their underside at 4.4 studs | Sliding under obstacles at speed |
| **East** | Ramps at 10°, 20°, 30°, 40°, 50° (walk limit), 60° (too steep) | Slope gluing, uphill/downhill speed, steep surfaces act as walls |
| | Slide hill: up at 15°, down at 25° with a long runout | Downhill slide acceleration |
| | Drop tower: ladder with ledges at 15 / 30 / 45 / 60 | Ladder hand-off, landing kicks, hard-landing hooks |
| | Conveyor (20 st/s), sliding platform, elevator | Moving-platform velocity, inheriting platform speed when jumping off |
| **West** | Tunnels with 7 / 5.5 / 4.5 / 4-stud ceilings | Crouch and slide clearance |
| | 120-stud tunnel with a 4-stud ceiling | Releasing crouch under a ceiling keeps you crouched |
| | 7-stud ceiling to jump under | Head bonks |
| | Gap jumps of 8–26 studs on platforms 6 high | Jump distance: ~12 sprint, ~18 with momentum, 26 needs a dash |
| **South-east** | Shooting range: dummies at 25 / 50 / 100 / 175 studs, a strafing dummy, a backstop | Accuracy, spray control, scopes, falloff at range, hit zones, damage numbers, knife reach |
| **South** | 220-stud wall | Sliding along walls instead of sticking |
| | Walls at 30° and 60°, V corners at 90° and 45° | Wall clipping and corner handling |
| | Pillar field (0.6-stud poles) | Thin geometry and the blocked check |
| | Obstacles 0.5–3 studs tall | Step-up vs. blocked |
| | Stairs with 0.5 / 1 / 1.5-stud steps | Stair handling, staying grounded going down |

**Settings** are at the top of the script: `Enabled`, `StudioOnly`, `Origin`, `DisableOtherSpawns`, `RespawnPlayers`.

**To keep a permanent copy in your place:** press Play, copy `Workspace.TestArena`, stop, paste it into Workspace, then set `Enabled = false`.

## Known limitations and edge cases

- **Viewmodel can clip into walls** when you're pressed right against them. Roblox has no separate viewmodel render layer. `Scale` keeps it physically small to minimise this; below about 0.3 the camera's near clip plane starts cutting the arm instead.
- **Viewmodel is local only.** Other players don't see a knife on your character yet; that comes with the inventory (a world-model Tool or accessory).
- **Weapons are seen in first person only.** Other players see your bullets, but not a gun in your character's hands; that needs a third-person world model.
- **The pistol reload has no left hand.** Its cell ejects and seats itself; only the AR uses the left arm. Give the pistol a `LeftHand` and switch its `Reload.Style` to `"TwoHand"` if you want one.
- **The mech model is built from parts.** It uses procedural animation and no foot IK, so feet can slide slightly on slopes. Drop-in rigged models aren't supported for mechs yet.
- **Mech speed isn't checked by the server.** The pilot's speed check is skipped while seated, and the mech's own physics isn't checked yet (`MovementMaxSpeed` is set on the model ready for it).
- **The minigun doesn't block boost-running.** The pilot's "no running and gunning" rule isn't applied to the mech.
- **Kit picks rebuild your mech.** Both the test window and the match shop refit by rebuilding the mech in place (keeping its health fraction). That's why upgrades are limited to prep.
- **AI is simple.** AI opponents use pathfinding on foot and steer their mech straight at targets (they can get stuck on terrain). They don't use specials, barriers, swords or secondary weapons.
- **Match map clears Terrain** each match, and the town layout and crystal spots are random every time.
- **Joining mid-battle** makes you a spectator until the next match.
- **Server-side positions of drones lag what you see.** Joint animation is client-only, so the server checks drone hits with a looser distance, and rockets / the laser see drones at the hull.
- **Ram detection is client-side.** The client says when it touched something and the server checks that a target really is in front of the mech.
- **Punch, overheat, kit and hit sounds are empty.** Fill in `MechConfig.MechSounds` (Punch, PunchHit, Swing, SwingHit, Parry, Blink, Impact, Special, Lock, Laser) and `WeaponConfig.Sounds` (MechMinigun, MechShotgun, MechBeam). The minigun's `Fire` sound is empty too.
- **Only your own mech's sounds play in full.** Other mechs play their dash and jet sounds only.
- **Knife slashes don't show to other players.** There's no third-person weapon model yet, so others only see the damage.
- **Hit registration favours the shooter.** A player can be hit just after ducking behind cover on their own screen, within the latency tolerances in `WeaponConfig.Server`.
- **Viewmodel animation is procedural.** Keyframed animations (inspect, slash) need a rigged arms model with an `AnimationController`. The `ViewmodelAssets` override is the starting point for that.

- **Crouch is a HipHeight drop.** Without a crouch or slide animation, the legs visually sink into the floor. Add the `Slide`/`Crouch` animations to fix the visuals; the hitbox itself is correct. R15 legs don't collide, so the collision height is the torso and head.
- **Moving platforms:** the character rides physically simulated parts and conveyors, meaning anything with real `AssemblyLinearVelocity`. It does **not** ride anchored parts moved by CFrame or TweenService (default Humanoids don't either). Platform *rotation* isn't inherited, so you don't spin with a rotating platform.
- **Stairs:** step-ups are left to the Humanoid. Very tall steps (taller than about `HipHeight`) need a jump, and stair-step bumps can shave a little speed off a slide. Invisible ramp wedges over staircases give the smoothest results.
- **Wall sliding** uses two sphere probes, at root height and just above step height. Thin geometry between or below them falls back to the blocked-velocity check, which reacts in about 0.1 s rather than instantly. That check measures real speed from position change (on the ground the Humanoid moves the root without `AssemblyLinearVelocity` reflecting it). It only acts when a box probe confirms something solid is there, and then removes only the part of your velocity pointing into it.
- **Edge-of-ledge ground detection** uses a centre ray plus a sphere fallback. On very narrow beams it trusts `Humanoid.FloorMaterial`, which can lag by a frame.
- **Other scripts setting velocity** (knockback, launch pads) should set `AssemblyLinearVelocity` on the root. The controller reads vertical velocity every frame, but horizontal velocity is never read back from physics. For proper knockback, add a method that adds to `controller.velocity`; it's a one-liner on the controller.
- **FOV:** the camera module owns `Camera.FieldOfView`. If you add ADS or zoom, route it through `MovementCamera` (for example a multiplier) instead of writing FOV directly.
- **Character faces the camera** (`Character.RotateToCamera`). In first person the Humanoid does this natively. In third person the root's CFrame is written every frame, which is slightly less smooth. Turn it off if you want movement-facing third person.
- **Debug HUD "ACTUAL" line** is measured from position change. If it turns red while you move normally on open ground, something outside the controller (another script, a physics constraint, an unusual avatar) is changing your movement. It's expected to go red briefly when you run into something.
- **Ladders, seats and water** hand control back to the Humanoid (`Suspended` state). Momentum isn't preserved through them.
- **Client authority:** a determined exploiter can still move up to the server's tolerance (129 st/s by default) or fake their position within it. The sanity check stops speed and fly hacks, not subtle ones. Use `Action = "Rubberband"` if you want enforcement.
- **Frame-rate independence:** velocity integration is substepped at 120 Hz, so strafing gain is identical at 60 and 240 FPS. Ground probing and state transitions still run once per frame, so at very low FPS (under 20) the bhop window is effectively coarser.
- Not tested against packages that replace the default `PlayerModule`. The script calls `PlayerModule:GetControls():Disable()`.
