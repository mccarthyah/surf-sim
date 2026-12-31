# Surf Sim

A cartoon surfing sim built in Godot 4.8. **Milestone 2 — Wave Lab 3D:** a
real-time 3D ocean and beach physics sandbox. A JONSWAP wave spectrum rolls
in over procedural bathymetry (beach slope, sandbar, rip channel), shoals
and breaks with depth-limited physics, and a little surfer rides the exact
same surface math the water shader draws — so what you tweak is what you ride.

**Play it:** https://mccarthyah.github.io/surf-sim/

## Controls

| Input | Action |
|---|---|
| `W A S D` / arrows | Paddle & steer the surfer |
| `Space` | Hop (small pop off the lip) |
| `C` | Toggle overview / follow camera |
| Right-mouse drag | Orbit camera |
| Mouse wheel | Zoom camera |
| `H` | Hide/show the control panel |
| `G` | Toggle break-line guide |
| `P` | Pause |

The **WAVE LAB 3D** panel (top right) drives the ocean live:

- **Wave spectrum** — significant height Hs, peak period Tp, swell direction,
  steepness / crest sharpness, set-wave punch, wind chop.
- **Breaking** — break depth & intensity, break shape
  (Spilling / Plunging / Heavy — sets the breaker index γ), curl/lip pitch,
  sandbar height.
- **Beach & sky** — offshore depth, bar position, tide, beach slope,
  time of day (sun arc + 3 lighting palettes), sim speed.
- **Presets** — Glassy Offshore, Beginner Whitewash, Fun Beach Break,
  Heavy Barrel, Storm Surge, Sunset Session. Plus **Random ocean** for a
  fresh seed, and a hillside **Pause**.

## How the water physics works

Everything is one shared model, implemented twice — in GDScript for gameplay
and mirrored in the water shader — so the surfer, the foam and the surface
you see can never disagree:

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
  stall and the lip clamps you). Paddles with stroke animation and
  directional wander, slides down the face under gravity, gets carried by
  the surf-zone current, hops, wipes out in heavy foam, and can beach
  itself on the swash tongue.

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
scripts/surfer.gd        Board + rider, rides WaveSpectrum3D.height_at()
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

The `--wave-self-test` flag runs a headless pass over every preset
(spectrum builds, break solver sane, surfer physics stable, surface never
below the seabed, curl producing real tube clearance on Heavy Barrel)
and prints `WAVE3D_SELF_TEST PASS`. CI runs it as a gate before deploying.

## Deployment

Pushing to `main` (or the `arena/391f6393-surf-sim` branch) triggers
`.github/workflows/pages.yml`: it downloads the Godot 4.8 editor, installs
the committed web template, runs the self-test, exports Web, and deploys
to GitHub Pages. The template is committed (`web_nothreads_release.zip`,
9.3 MB) because the sandbox/CI-friendly full template download is 1.3 GB.

## History

- **Milestone 1** was a 2D side-view wave lab (since replaced): analytic
  wave profile over a beach profile with depth-limited breaking.
- **Milestone 2** (this) rebuilds it in 3D with a directional spectrum,
  Gerstner crests, finite-depth shoaling/breaking and a rideable surfer.

Next up: real scoring/session play (`README` roadmap) — catching waves for
points, maneuver scoring, and a longer session loop. Visual realism pass
comes after gameplay, per project plan.
