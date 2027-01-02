# Surf Sim

A cartoon surfing sim built in Godot 4.8. Ride a directional swell over a
sandbar, tune the break in Wave Lab, or see how far you can carry a turn.

**Play it:** https://mccarthyah.github.io/surf-sim/

## Play on a phone or tablet

Turn the phone sideways for a wider view, or play upright. Touch controls
appear automatically. Hold **Paddle** with your right thumb and use the
left and right arrows with your other thumb to steer. After takeoff, the
same button becomes **Trim**. Slide between the arrows to change direction
or lift your thumb to hold your line.

- **Out** paddles away from shore. It becomes **Brake** while riding.
- Tap **Air** when it turns gold, or slide from **Trim** onto it.
- Drag open water to orbit the camera. Tap **Camera** to change views.
- Tap **Lineup** for a fresh wave, **Pause** to stop, or **Wave Lab** to
  adjust the ocean. Tap **Hide** in the lab to return to your controls.

## Catch your first wave

Hold **W** from the lineup. When a rising face picks up the board, the
surfer stands automatically. Tap **A** or **D** for about half a second to
angle across the face. Release to hold your line. Keep **W** down to crouch
and reduce drag. Climbing the face costs speed, so turn downhill again
before you stall. The orange hint shows when you can launch off a lip.

The display tracks your current or last ride, wave count and longest ride
in metres for this session. Press **L** to try another wave. The sim looks
for a nearby takeoff spot without rewinding the ocean or clearing your best.
Changing presets or randomizing the ocean also returns you to the lineup.

## Single wave ride (default view)

The sim now opens on one big set wave that peels into a tube — a single
packet component wrapped in a Gaussian envelope, with the surfer's whole
ride baked offline and played back deterministically. The bottom transport
bar controls it (**? Controls** reopens the on-screen help card; on touch
screens these become big -2s / Play-Pause / +2s / Ride buttons bottom-left):
**Restart**, **-2s / +2s**, **Play / Pause**, **Ride**
(jump to takeoff), a scrub slider with the cycle time, and playback speed.
Keyboard: **Space** play/pause, **← / →** scrub (Shift = faster), **R**
restart. Scrubbing re-poses the surfer exactly, so you can rewind into the
barrel or fast-forward to the exit at any time. Untick **Single wave ride**
in the Wave Lab to go back to free surfing the full ocean.

| Input | Action |
|---|---|
| `W` / ↑ | Paddle with the swell, then trim |
| `S` / ↓ | Paddle back out, or brake while riding |
| `A` / `D` or ← / → | Paddle across the swell, or bank into a turn |
| `Space` | Launch when high on the wave with enough speed |
| `L` | Return to the lineup |
| `C` | Cycle follow, side and overview cameras |
| Mouse drag / wheel | Orbit / zoom |
| `Q` / `E`, `T` / `F`, `Z` / `X` | Orbit, change pitch, zoom |
| `H` | Open or close Wave Lab |
| `G` | Toggle break-line guide |
| `R` | Randomize the ocean |
| `P` | Pause |

The camera starts behind the surfer. Rotating it leaves the controls unchanged.

## Wave Lab

Open the panel in the top right (**Controls / Wave Lab**) to change the
ocean live. A controls card is shown on load; hide it with **Got it** and
reopen it from the transport bar's **? Controls** button.

- **Wave spectrum** — significant height Hs, peak period Tp, swell direction,
  steepness / crest sharpness, set-wave punch, wind chop.
- **Breaking** — break depth & intensity, break shape
  (Spilling / Plunging / Heavy — sets the breaker index γ), curl/lip pitch,
  sandbar height.
- **Beach & sky** — offshore depth, bar position, tide, beach slope,
  time of day (sun arc + 3 lighting palettes), sim speed.
- **Presets** — Glassy Offshore, Beginner Whitewash, Fun Beach Break,
  Heavy Barrel, Storm Surge, Sunset Session, Single Wave. Plus **Random ocean** for a
  fresh seed.

## How the water physics works

The water shader and the gameplay code share a wave model. Both evaluate
the displaced surface at four surrounding points to measure its slope.

- **Swell and chop** use fourteen JONSWAP-style swell components and six
  wind waves. Calm and offshore conditions concentrate more of the swell
  energy into a single long crest. Onshore wind spreads it across the
  spectrum. Normalisation preserves the intended swell height
  (`Hs = 4·sqrt(Σa²/2)`), with wind chop added separately.
- **Travel through the bay** starts with deep-water dispersion (ω² = gk).
  The simulation shortens the period with `TIME_SCALE` and exaggerates the
  height with `AMP_VIS` to fit the bay. For the peak period it solves
  ω² = gk tanh(kh) across the seabed, then integrates from offshore toward
  the beach. Each transect stores the resulting phase and the shoaling
  factor derived from group speed. The shader reads this map as a texture.
  The board estimates wave speed from the change in phase along the swell
  direction. All components use the peak wave's depth correction, an
  approximation that keeps the simulation practical in the browser.
- **Sets and peeling** come from an angled envelope moving more slowly
  than the crests. A section over the sandbar can pitch while its shoulder
  is still open. Increase Set-wave punch to make this effect stronger.
  The guide marks the mean depth-limit crossing. Individual set waves can
  break farther out.
- **Curl and foam** depend on the local ratio of wave height to breaking
  depth. A pitching crest can fold over a hollow tube. A smooth limit on
  displacement keeps the lip within reach of the surface solver. Foam
  follows the compressed crest, with broken water dissipating toward the
  shore. A small residual wave keeps the swash moving.
- **Bathymetry** (`TerrainProfile`): curved shoreline, beach-face slope,
  offshore depth cap, a longshore-varying sandbar (the break zone) and a
  rip channel that deepens one path back out to sea. The same profile
  shapes the visible terrain mesh, the wave physics and the shader depth.
- **Shore interaction**: the surface is *parametric* (grid point → displaced
  world point) in both CPU and shader, with a swash clamp — the sheet can
  never sink below the seabed, so near shore it rides up the beach face
  and recedes with each wave, moving the waterline; alpha feathers where
  the sheet thins onto sand and a foam lace tracks the moving edge.
  Terrain ripples fade out in the surf zone so the mesh shoreline exactly
  matches the physics depth.
- **Surfer** (`Surfer3D`): inverse-solves the parametric surface (sweep +
  Newton snap inside folds) and stays on the branch it is riding — inside
  a tube it rides the face under the lip ("In the barrel!" with a timer;
  stall and the lip clamps you). Takeoff requires forward
  paddle speed and sustained downhill slope around the break. Once standing,
  the board gains speed from gravity and the moving wave face. Turning
  redirects momentum and adds drag. Short glides allow cutbacks. A stall,
  prolonged loss of wave support, wipeout or grounding ends the ride.

## Project layout

```
project.godot            Godot 4.8, GL Compatibility (web-friendly), 1280×720
scenes/main.tscn         Single Node3D root running scripts/main_3d.gd
scripts/main_3d.gd       Scene assembly: sky/sun, ocean + terrain meshes,
                         decor (palms, rocks, buoys, clouds), cameras, input
scripts/ocean_params.gd  All tunable parameters + presets (Resource)
scripts/wave_spectrum.gd Swell spectrum, shared travel map and breaking model
scripts/water.gdshader   GPU mirror of the same wave + foam model
scripts/terrain_profile.gd  Bathymetry: shore, slope, sandbar, rip
scripts/surfer.gd        Board + rider, rides WaveSpectrum3D.sample_at()
scripts/ui_panel_3d.gd   CanvasLayer control panel ("WAVE LAB 3D")
scripts/export_web.sh    Exports the Web preset to build/web/index.html
export_presets.cfg       Linux + Web (no-threads) export presets
.github/workflows/pages.yml  CI: self-test gate + export + GitHub Pages
.github/godot-templates/ Committed no-threads web export template (9.3 MB)
```

## Running locally

```
tools/godot-4.8/Godot_v4.8-stable_linux.x86_64 --path .          # play in editor build
tools/godot-4.8/Godot_v4.8-stable_linux.x86_64 --headless --path . -- --wave-self-test
bash scripts/export_web.sh                                        # build/web/index.html
python3 -m http.server 8000 --bind 0.0.0.0 -d build/web           # serve it
```

The `--wave-self-test` flag checks swell energy, finite-depth dispersion,
crest travel, displacement bounds and surface normals against nearby heights,
then runs each preset through shoreline, curl, takeoff, carve, pause and
lineup checks. It also checks a lip launch on Fun Beach Break and tube
clearance on Heavy Barrel. CI requires `WAVE3D_SELF_TEST PASS` before deploying.

To preview the mobile layout on desktop, start Godot with
`--path . -- --touch-controls`. Run the touch regression test with
`--headless --path . --script tests/touch.gd -- --touch-controls`.

## Deployment

Pushing to `main` (or the `arena/391f6393-surf-sim` branch) triggers
`.github/workflows/pages.yml`: it downloads the Godot 4.8 editor, installs
the committed web template, runs the self-test, exports Web, and deploys
to GitHub Pages. The template is committed (`web_nothreads_release.zip`,
9.3 MB) because the sandbox/CI-friendly full template download is 1.3 GB.

## History

- **Milestone 1** was a 2D side-view wave lab (since replaced): analytic
  wave profile over a beach profile with depth-limited breaking.
- **Milestone 2** rebuilt it in 3D with a directional spectrum,
  Gerstner crests, finite-depth shoaling/breaking and a rideable surfer.
- **Free surf** adds wave-driven takeoffs, carving, trim, aerials, a
  follow camera and session ride distances.
