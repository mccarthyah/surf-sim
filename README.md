# Surf Sim

A cartoon surfing sim built in Godot 4.8. **Milestone 1 — Wave Lab:** a
procedural beach + wave generator with live controls, before any surfing
gameplay. Realism comes later; this pass is about legible, juicy cartoon
waves you can tune.

Open it in a browser via the web export (served alongside this repo) or run
it locally — see "Run / export" below.

## What's in the scene

A side-profile beach diorama (1280×720, Godot `Node2D` immediate-mode
drawing) with:

- Gradient sky, animated sun, drifting clouds, birds, a distant headland
  with lighthouse, and sunset stars.
- Layered ocean (deep/shallow bands, contour lines, sparkles) over a
  procedural seabed/beach profile anchored to the solved shoreline.
- One **hero wave** per cycle travelling in from deep water, shoaling as the
  water shallows, standing up, feathering, then **breaking** with a curling
  lip, spray particles, mist and foam streaks — collapsing to whitewash
  that runs up the beach. Every 3rd wave is a bigger "set wave".
- A dressed beach: swaying palms, grass tufts, umbrella, striped towel,
  shells, starfish, sand grains — all re-seeded by the "Random beach" button.
- A buoy and a waiting surfer as scale references (the surfer is scenery
  for now; riding comes in a later milestone).

## Controls (Wave Lab panel, right side)

**Presets:** Glassy Morning · Beginner Peel · Fun Beach Break · Heavy
Barrel · Storm Surge · Sunset Session.

**Wave**

| Control | Effect |
|---|---|
| Wave height | Peak height of the wave (and the read-out) |
| Wave length | Back-slope width — long waves travel as rolling hills |
| Swell period | Travel time across the scene + cadence between waves |
| Face steepness | Narrow, steep face vs. soft shoulder |
| Set-wave punch | How much bigger every 3rd wave is |

**Breaking**

| Control | Effect |
|---|---|
| Break position | How far in (out to sea ↔ on the sand) the wave trips |
| Break intensity | Foam, spray, mist, lip throw |
| Break shape | Spilling / Plunging / Heavy closeout (lip curl + break duration) |
| Water depth at break | Shallower ⇒ breaks earlier and foamier |

**Beach & weather**

| Control | Effect |
|---|---|
| Wind | Offshore (−) grooms the face; onshore (+) adds surface chop and pushes spray/palms |
| Tide | Moves the waterline and shoreline up/down the beach |
| Beach slope | Gentle vs. steep shore — moves the shoreline and the wash-up reach |
| Time of day | Morning → midday → sunset palettes, sun path, lighthouse beam |
| Sim speed | 0.25×–2× |

Footer: **Show sim guides** (break line, crest line, shoreline, depth
ticks), **Pause**, **Random beach** (new seed for decor/grains/clouds).
Keyboard: `Space` pause · `G` guides · `H` hide/show panel · `R` random
beach. The read-out at the top of the panel shows the current wave number,
phase (Approaching / BREAKING / Whitewash / Lull), peak height, effective
break type and steepness ratio.

## Project structure

```
project.godot            Godot 4.8, GL Compatibility (web-friendly), 1280×720
export_presets.cfg       "Linux" and "Web" (no-threads) presets
scenes/main.tscn         one-node scene; everything else is code
scripts/wave_params.gd   WaveParams — every knob, presets, derived values
scripts/wave_sim.gd      WaveSim — pure model: wave life cycle, hero-wave
                         geometry, beach profile, shoreline solving
scripts/main.gd          renderer (_draw cartoon diorama) + particles,
                         decor seeding, keyboard, headless self-test
scripts/ui_panel.gd      Wave Lab panel (built in code)
scripts/export_web.sh    web export helper
icon.svg
```

The model/renderer split is deliberate: `WaveSim` knows nothing about
drawing, so the next milestone (surfer physics on the face) can query the
same surface height / lip / break state the renderer uses.

## Godot pull (from Google Drive)

Pulled from the Drive folder **`Godot_v4.8-linux`**, which contains exactly
the three files needed:

| File | Size | Used as |
|---|---|---|
| `Godot_v4.8-stable_linux.zip.001` | 50 MB | split-part 1 of the Linux engine zip |
| `Godot_v4.8-stable_linux.zip.002` | 16 MB | split-part 2 of the Linux engine zip |
| `godot_4.8_web_export_nothreads_release.zip` | 9.3 MB | no-threads web export template |

Reassembled and verified locally (kept out of git — see `.gitignore`):

```bash
cat Godot_v4.8-stable_linux.zip.001 Godot_v4.8-stable_linux.zip.002 > godot_linux.zip
unzip godot_linux.zip -d tools/godot-4.8
chmod +x tools/godot-4.8/Godot_v4.8-stable_linux.x86_64
tools/godot-4.8/Godot_v4.8-stable_linux.x86_64 --version
# -> 4.8.stable.official.6b1d9928d
```

The web zip is the template skeleton (`godot.html` still contains the
`$GODOT_*` placeholders), installed as the 4.8 export template:

```bash
mkdir -p ~/.local/share/godot/export_templates/4.8.stable
# zip the seven template files as web_nothreads_release.zip in that folder
# (a web_nothreads_debug.zip copy is also placed there; the verified export
# below is --export-release, which uses the release template)
```

## Run / export

```bash
GODOT=tools/godot-4.8/Godot_v4.8-stable_linux.x86_64

$GODOT --headless --path . --import            # first-run import
$GODOT --headless --path . -- --wave-self-test # sim logic check (prints PASS)
$GODOT --path .                                # play in the editor binary

scripts/export_web.sh                          # -> build/web/index.html …
python3 -m http.server 8000 --bind 0.0.0.0 -d build/web   # serve + open :8000
```

The web preset uses the **no-threads** template variant, so it runs in any
modern browser without COOP/COEP headers. The Linux preset is included;
exporting it needs the Linux export template installed the same way
(from the full 4.8 templates package).

### GitHub Pages deployment

`.github/workflows/pages.yml` builds the same Web export in GitHub Actions
(downloads the official Godot 4.8 editor, runs the wave self-test as a
gate, then `--export-release "Web"`) and deploys `build/web/` to GitHub
Pages: **https://mccarthyah.github.io/surf-sim/**

The no-threads web template is only ~9 MB (the file pulled from Drive),
so it is committed at `.github/godot-templates/web_nothreads_release.zip`
instead of downloading the full 1.35 GB export-templates pack in CI.

It triggers on pushes to `main` and `arena/391f6393-surf-sim` (both are
allow-listed in the `github-pages` environment's deployment branch
policy), or manually via *Actions → Deploy web export to Pages → Run
workflow*. Pages source must remain set to **GitHub Actions**.

## Verification (this milestone)

- `Godot_v4.8-stable_linux.x86_64 --version` → `4.8.stable.official.6b1d9928d`
- Headless self-test: **PASS** — 15 waves over 240 s of sim time, all four
  lifecycle phases seen, crest monotonic during approach, shoreline solved
  at x≈784 for the default beach.
- 300-frame headless run of the full scene: no script errors.
- Web export: `--export-release "Web"` → `build/web/index.html` (+ `.js`,
  `.wasm`, `.pck`) built successfully with the Drive template.

## Next milestones (not yet built)

1. Surfer on the wave: paddle/takeoff, riding the face using `WaveSim`
   surface queries, wipeouts in the whitewash.
2. Camera that follows the surfer along the face; panel becomes a
   hideable "lab mode" instead of the default view.
3. Realism pass: proper shoaling/breaking criteria feedback, 3D ocean
   heightfield option reusing the same `WaveParams`.
