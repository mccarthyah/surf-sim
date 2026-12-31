class_name WaveParams
extends Resource
## Every user-facing knob for the beach / wave generator.
## WaveSim reads this; the UI panel writes this. Keep names stable:
## the panel builds sliders generically from these keys.

const BREAK_SPILLING := 0
const BREAK_PLUNGING := 1
const BREAK_HEAVY := 2

# -- generation ------------------------------------------------------------
var wave_seed: int = 7

# -- wave ------------------------------------------------------------------
var wave_height_m: float = 1.6 ## displayed height, also scales pixels
var wave_length_m: float = 110.0 ## wavelength, drives back-slope width
var swell_period_s: float = 8.0 ## sets travel time + cadence between waves
var steepness: float = 0.95 ## 0.55 (soft shoulder) .. 1.35 (steep face)
var set_punch: float = 1.35 ## every 3rd wave is this much bigger

# -- breaking ---------------------------------------------------------------
var break_position: float = 0.62 ## 0 = breaks far out .. 1 = breaks on the sand
var break_intensity: float = 0.65 ## foam, spray, lip throw
var break_shape: int = BREAK_PLUNGING ## spilling / plunging / heavy closeout
var water_depth_m: float = 3.0 ## shallower -> breaks earlier + foamier

# -- beach & weather ---------------------------------------------------------
var wind: float = -0.25 ## -1 offshore .. 0 calm .. +1 onshore
var tide: float = 0.15 ## -1 low .. +1 high
var beach_slope: float = 0.5 ## 0 gentle .. 1 steep
var sun_time: float = 0.35 ## 0 morning .. 0.45 midday .. 1 sunset

# -- sim ---------------------------------------------------------------------
var sim_speed: float = 1.0
var show_guides: bool = false
var paused: bool = false


func break_shape_name() -> String:
	match break_shape:
		BREAK_SPILLING:
			return "Spilling"
		BREAK_HEAVY:
			return "Heavy closeout"
		_:
			return "Plunging"


## Soft faces spill even if you asked for a barrel; gentle-but-intense
## plungers read as heavy. Shown in the read-out so the sim explains itself.
func effective_break_name() -> String:
	if break_shape == BREAK_SPILLING or steepness < 0.72:
		return "Spilling"
	if break_shape == BREAK_HEAVY and break_intensity > 0.55:
		return "Heavy closeout"
	if steepness > 1.18 and break_intensity > 0.7:
		return "Heavy closeout"
	return "Plunging"


## Where along the run to the beach the wave actually breaks.
## Shallower water makes it trip earlier (further from shore).
func effective_break_t() -> float:
	var depth_factor := 0.82 + water_depth_m * 0.04
	return clampf(break_position * depth_factor, 0.05, 0.97)


## Max lip overhang, dimensionless (~0.3 spill .. ~1.3 heavy).
func lip_curl_max() -> float:
	var base := 0.35
	match break_shape:
		BREAK_PLUNGING:
			base = 1.0
		BREAK_HEAVY:
			base = 1.3
	return base * (0.4 + 0.6 * break_intensity) * lerpf(0.75, 1.2, clampf((steepness - 0.55) / 0.8, 0.0, 1.0))


func break_duration_s() -> float:
	match break_shape:
		BREAK_SPILLING:
			return 2.6
		BREAK_HEAVY:
			return 1.15
		_:
			return 1.6


## Seconds for a wave to travel from deep water to the break point.
## Real periods (4-14 s) are compressed a little so the lab stays snappy.
func travel_duration_s() -> float:
	return clampf(3.2 + swell_period_s * 0.55, 4.5, 10.0)


func gap_duration_s() -> float:
	return 1.2 + swell_period_s * 0.22


func whitewash_duration_s() -> float:
	var len_t := clampf((wave_length_m - 60.0) / 120.0, 0.0, 1.0)
	return 3.0 + len_t * 1.8 + break_intensity * 0.8


func length_t() -> float:
	return clampf((wave_length_m - 60.0) / 120.0, 0.0, 1.0)


func steepness_t() -> float:
	return clampf((steepness - 0.55) / 0.8, 0.0, 1.0)


func wind_name() -> String:
	if absf(wind) < 0.12:
		return "Calm"
	if wind < 0.0:
		return "Offshore %d%%" % int(round(-wind * 100.0))
	return "Onshore %d%%" % int(round(wind * 100.0))


func tide_name() -> String:
	if tide < -0.45:
		return "Low tide"
	if tide > 0.45:
		return "High tide"
	return "Mid tide"


func slope_name() -> String:
	if beach_slope < 0.33:
		return "Gentle"
	if beach_slope > 0.66:
		return "Steep"
	return "Medium"


func sun_name() -> String:
	if sun_time < 0.22:
		return "Morning"
	if sun_time < 0.6:
		return "Midday"
	if sun_time < 0.85:
		return "Afternoon"
	return "Sunset"


static func preset_names() -> Array:
	return ["Glassy Morning", "Beginner Peel", "Fun Beach Break", "Heavy Barrel", "Storm Surge", "Sunset Session"]


static func presets() -> Dictionary:
	return {
		"Glassy Morning": {
			"wave_height_m": 1.2, "wave_length_m": 120.0, "swell_period_s": 10.0,
			"steepness": 0.8, "set_punch": 1.2, "break_position": 0.6,
			"break_intensity": 0.35, "break_shape": BREAK_SPILLING, "water_depth_m": 3.5,
			"wind": -0.6, "tide": 0.1, "beach_slope": 0.5, "sun_time": 0.12,
		},
		"Beginner Peel": {
			"wave_height_m": 0.9, "wave_length_m": 90.0, "swell_period_s": 7.0,
			"steepness": 0.65, "set_punch": 1.15, "break_position": 0.55,
			"break_intensity": 0.45, "break_shape": BREAK_SPILLING, "water_depth_m": 2.5,
			"wind": 0.1, "tide": 0.3, "beach_slope": 0.35, "sun_time": 0.4,
		},
		"Fun Beach Break": {
			"wave_height_m": 1.6, "wave_length_m": 110.0, "swell_period_s": 8.0,
			"steepness": 0.95, "set_punch": 1.35, "break_position": 0.62,
			"break_intensity": 0.65, "break_shape": BREAK_PLUNGING, "water_depth_m": 3.0,
			"wind": -0.25, "tide": 0.15, "beach_slope": 0.5, "sun_time": 0.35,
		},
		"Heavy Barrel": {
			"wave_height_m": 2.8, "wave_length_m": 140.0, "swell_period_s": 11.0,
			"steepness": 1.25, "set_punch": 1.25, "break_position": 0.8,
			"break_intensity": 0.95, "break_shape": BREAK_HEAVY, "water_depth_m": 4.5,
			"wind": -0.5, "tide": 0.0, "beach_slope": 0.65, "sun_time": 0.55,
		},
		"Storm Surge": {
			"wave_height_m": 3.1, "wave_length_m": 165.0, "swell_period_s": 12.0,
			"steepness": 1.15, "set_punch": 1.45, "break_position": 0.7,
			"break_intensity": 0.9, "break_shape": BREAK_HEAVY, "water_depth_m": 2.0,
			"wind": 0.85, "tide": 0.7, "beach_slope": 0.85, "sun_time": 0.9,
		},
		"Sunset Session": {
			"wave_height_m": 1.4, "wave_length_m": 105.0, "swell_period_s": 9.0,
			"steepness": 0.9, "set_punch": 1.3, "break_position": 0.6,
			"break_intensity": 0.55, "break_shape": BREAK_PLUNGING, "water_depth_m": 3.2,
			"wind": -0.35, "tide": 0.45, "beach_slope": 0.45, "sun_time": 0.95,
		},
	}


func apply_preset(preset_name: String) -> void:
	var all: Dictionary = presets()
	if not all.has(preset_name):
		return
	var data: Dictionary = all[preset_name]
	for key in data.keys():
		set(key, data[key])
