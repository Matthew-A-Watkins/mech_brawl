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
| StarterPlayer › StarterPlayerScripts › **MovementClient** | **LocalScript** | `src/StarterPlayer/StarterPlayerScripts/MovementClient.client.luau` |
| ServerScriptService › **Movement** | Folder | `src/ServerScriptService/Movement/` |
| ServerScriptService › Movement › **MovementServer** | **Script** | `MovementServer.server.luau` |
| ServerScriptService › Movement › **SpeedSanity** | ModuleScript | `SpeedSanity.luau` |
| ServerScriptService › **Weapons** | Folder | `src/ServerScriptService/Weapons/` |
| ServerScriptService › Weapons › **WeaponServer** | **Script** | `WeaponServer.server.luau` |
| ServerScriptService › **TestArena** | **Script** | `src/ServerScriptService/TestArena.server.luau` |

Names matter: the scripts find each other by name. Everything not marked LocalScript or Script is a ModuleScript.

## Setup in Studio

### Option A: Rojo (fastest)

`default.project.json` is included. Run `rojo serve` in this folder and connect with the Rojo Studio plugin.

### Option B: by hand

1. In **ReplicatedStorage**, add a Folder named `Movement`.
2. Inside `Movement`, add a ModuleScript `MovementConfig` and three Folders: `Core`, `Bodies` and `Client`.
3. Inside `Core`, add the ModuleScripts `MovementController`, `MovementPhysics` and `Signal`, plus a Folder `States`. Inside `States`, add the ModuleScripts `Grounded`, `Sprinting`, `Crouching`, `Sliding`, `Airborne` and `Dashing`.
4. Inside `Bodies`, add the ModuleScript `CharacterBody`.
5. Inside `Client`, add the ModuleScripts `MovementInput`, `MovementCamera`, `MovementFeedback` and `MovementDebugHud`.
6. In **ReplicatedStorage**, add a Folder named `Viewmodel` containing the ModuleScripts `ViewmodelConfig`, `ViewmodelController`, `ViewmodelBuilder` and `Spring`, plus a Folder `Items` containing the ModuleScripts `Knife`, `Pistol`, `Rifle` and `Sniper`. Also add a Folder `Weapons` containing the ModuleScripts `WeaponConfig` and `WeaponDamage` and a Folder `Client` with the ModuleScripts `WeaponController`, `BulletRenderer`, `WeaponHud` and `DamageNumbers`.
7. In **StarterPlayer › StarterPlayerScripts**, add a **LocalScript** named `MovementClient`.
8. In **ServerScriptService**, add a Folder `Movement`. Inside it, add a **Script** named `MovementServer` and a ModuleScript named `SpeedSanity`. Add a Folder `Weapons` with a **Script** named `WeaponServer`. Optionally, also add a **Script** named `TestArena` directly in ServerScriptService.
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
| Q | Dash |
| 1 / 2 / 3 / 4 | AR / pistol / knife / sniper |
| Left click | Fire (guns) or slash (knife). Hold for full-auto and repeated slashes. |
| Right click | Aim down sights (AR), scope (sniper) |
| R | Reload |
| F3 | Debug HUD |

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
| State poses | Sprint lowers and turns the knife in; slide tucks and rolls it; crouch dips it; dash pulls it back | `Poses` |
| Walk bob | A "smile" curve tied to distance walked, bigger when sprinting | `Bob` |
| Idle breathing | Slow vertical drift, fades out while moving | `Idle` |
| Look sway | Hands lag behind the mouse and roll slightly | `Sway` |
| Air lag | Hands drop while rising and lift while falling | `Air` |
| Strafe lean | Lean and shift with sideways movement; pull back when running forward | `Strafe` |
| Kicks | Spring impulses on jump, landing (scaled by impact), dash and slide start | `Kicks` |
| Draw | The knife swings up from below on spawn | `Equip` |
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
| Reload | 1.4s, one-handed | 2.2s, left hand swaps the magazine | 1.5s, automatic 0.25s after each shot |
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
- **Pistol reload:** the gun rolls over, the energy cell drops out and a new one slides in.
- **AR reload:** the AR is held with two hands, and the left hand grips the handguard. It reaches down to the magazine, pulls it out of view, brings a new one up and seats it with a clack, then returns to the handguard. The bolt racks if you were empty.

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
- **Keyboard and mouse only.** `MovementInput` is the only module to change for gamepad or touch: add bindings and fill the same snapshot fields.
- Not tested against packages that replace the default `PlayerModule`. The script calls `PlayerModule:GetControls():Disable()`.
