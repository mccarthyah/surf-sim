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

Open the panel in the top right to change the ocean live.

- **Wave spectrum** — significant height Hs, peak period Tp, swell direction,
  steepness / crest sharpness, set-wave punch, wind chop.
- **Breaking** — break depth & intensity, break shape
  (Spilling / Plunging / Heavy — sets the breaker index γ), curl/lip pitch,
  sandbar height.
- **Beach & sky** — offshore depth, bar position, tide, beach slope,
  time of day (sun arc + 3 lighting palettes), sim speed.
- **Presets** — Glassy Offshore, Beginner Whitewash, Fun Beach Break,
  Heavy Barrel, Storm Surge, Sunset Session. Plus **Random ocean** for a
  fresh seed.

## How the water physics works

The water shader and the gameplay code share a wave model. Both evaluate
the displaced surface at four surrounding points to measure its slope.

- **Directional spectrum** (`WaveSpectrum3D`): 14 log-spaced JONSWAP
  components around the peak + 6 wind-chop components, each with its own
  direction spread, amplitude and random phase. Hs is enforced by
  normalising the spectrum (`Hs = 4·sqrt(Σa²/2)`).
- **Dispersion**: each component obeys ω² = gk in deep water, so period →
  wavelength → phase speed are physically linked. A compressed scene clock
  (`TIME_SCALE`) and a mild amplitude exaggeration (`AMP_VIS`) keep real
  8-second swell legible inside a diorama-sized bay; both apply identically
  on CPU and GPU.
- **Finite-depth effects** (from the bathymetry under each point):
  phase-speed warp via `sqrt(tanh(kh))`, Green's-law shoaling
  (amplitude ∝ √(cg_deep/cg)), wavelength compression, a depth limit
  (heights saturate at γ·h — the breaker criterion), and a Stokes term that
  sharpens crests / flattens troughs near shore.
- **Shape**: Gerstner horizontal displacement per component (Q from the
  steepness control) makes crests peak and troughs flatten; a slow group
  envelope modulates amplitude so **set waves** arrive in punchier sets.
- **Curl**: as a wave shoals toward the limit γ·h, a pitching band switches
  on — Gerstner Q is amplified and crest particles are *thrown* forward
  (with a slight drop) in proportion to break index, break shape and the
  Curl slider. The surface genuinely folds: the lip pitches over the face
  and a tube opens (measured at the surfer's branch: ~1.2 m of overhead on
  the default and Fun presets, ~3.6 m with full cover on Heavy Barrel — a
  hollow the surfer can ride inside). Spilling waves barely pitch; Heavy waves
  pitch hardest. Past the limit the lip collapses into the impact foam.
- **Breaking & foam**: where shoaled height reaches γ·depth the wave is
  flagged breaking; the shader paints crest streaks, lip-impact foam
  (where the folding surface compresses), dark tube interiors, break foam
  and a whitewash bore, all broken up procedurally.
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
scripts/wave_spectrum.gd JONSWAP spectrum, shoaling/breaking model (CPU)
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

The `--wave-self-test` flag checks surface normals against nearby heights,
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
