class_name OceanParams
extends Resource
## Every user-facing knob for the 3D ocean / beach generator.
## TerrainProfile reads the bathymetry knobs, WaveSpectrum3D reads the
## wave knobs, the surf shader mirrors both. Keep names stable: the panel
## builds sliders generically from these keys.

const BREAK_SPILLING := 0
const BREAK_PLUNGING := 1
const BREAK_HEAVY := 2

# -- generation --------------------------------------------------------------
var wave_seed: int = 11

# -- wave spectrum -------------------------------------------------------------
var wave_height_m: float = 1.9 ## significant wave height Hs
var swell_period_s: float = 8.5 ## peak period Tp (wavelength via dispersion)
var wave_direction_deg: float = 0.0 ## 0 = straight toward shore, +/- toward sides
var steepness: float = 1.0 ## spectrum steepness + Gerstner crest sharpness
var set_punch: float = 1.5 ## wave-group envelope makes some waves bigger

# -- breaking & bathymetry ------------------------------------------------------
var break_intensity: float = 0.65 ## foam amount + rip-channel strength
var break_shape: int = BREAK_PLUNGING ## sets breaker index gamma
var curl_pitch: float = 1.15 ## lip-pitch multiplier (0 = no curl, 1.6 = very hollow)
var bar_position_m: float = 78.0 ## how far offshore the sandbar sits
var sandbar_height: float = 1.3 ## how much the bar shallows the bottom
var deep_depth_m: float = 18.0 ## effective offshore depth cap (physics)

# -- weather, tide, beach --------------------------------------------------------
var wind: float = -0.3 ## -1 offshore .. 0 calm .. +1 onshore
var tide: float = 0.1 ## -1 low .. +1 high (moves the waterline)
var beach_slope: float = 0.5 ## 0 gentle .. 1 steep
var sun_time: float = 0.38 ## 0 morning .. 0.45 midday .. 1 sunset

# -- sim -------------------------------------------------------------------------
var sim_speed: float = 1.0
var show_guides: bool = false
var paused: bool = false
var single_wave: bool = false ## one envelope-locked packet wave (Single Wave ride mode)


func break_shape_name() -> String:
	match break_shape:
		BREAK_SPILLING:
			return "Spilling"
		BREAK_HEAVY:
			return "Heavy closeout"
		_:
			return "Plunging"


## Depth-limited breaker index gamma = Hb/hb. Spilling breakers trip at
## low gamma, plunging/heavy ones let the wave stand up taller before it
## collapses. Intensity nudges it up (more energy held, harder break).
func gamma() -> float:
	var base := 0.5
	match break_shape:
		BREAK_PLUNGING:
			base = 0.78
		BREAK_HEAVY:
			base = 1.02
	return clampf(base * (0.82 + 0.36 * break_intensity), 0.3, 1.25)


## Lip-pitch gains for the curling breaker. Spilling waves just steepen
## and spill foam; plunging waves pitch the lip forward into a tube;
## heavy waves pitch harder and throw further. Scaled by the curl knob,
## break intensity and steepness.
func pitch_gain() -> float:
	var base := 1.2
	match break_shape:
		BREAK_PLUNGING:
			base = 6.0
		BREAK_HEAVY:
			base = 7.5
	return base * curl_pitch * (0.55 + 0.45 * break_intensity)


func throw_gain() -> float:
	var base := 1.1
	match break_shape:
		BREAK_PLUNGING:
			base = 11.5
		BREAK_HEAVY:
			base = 13.5
	return base * curl_pitch * (0.7 + 0.3 * steepness_t())


func steepness_t() -> float:
	return clampf((steepness - 0.6) / 0.9, 0.0, 1.0)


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
	return ["Glassy Offshore", "Beginner Whitewash", "Fun Beach Break", "Heavy Barrel", "Storm Surge", "Sunset Session"]


static func presets() -> Dictionary:
	return {
		"Glassy Offshore": {
			"wave_height_m": 1.1, "swell_period_s": 11.0, "wave_direction_deg": -8.0,
			"steepness": 0.75, "set_punch": 1.15, "wind": -0.75, "break_intensity": 0.3,
			"break_shape": BREAK_SPILLING, "curl_pitch": 0.5, "bar_position_m": 95.0, "sandbar_height": 1.0,
			"deep_depth_m": 22.0, "tide": 0.0, "beach_slope": 0.45, "sun_time": 0.12,
		},
		"Beginner Whitewash": {
			"wave_height_m": 0.9, "swell_period_s": 6.0, "wave_direction_deg": 4.0,
			"steepness": 0.7, "set_punch": 1.1, "wind": 0.15, "break_intensity": 0.55,
			"break_shape": BREAK_SPILLING, "curl_pitch": 0.35, "bar_position_m": 55.0, "sandbar_height": 1.6,
			"deep_depth_m": 10.0, "tide": 0.35, "beach_slope": 0.3, "sun_time": 0.4,
		},
		"Fun Beach Break": {
			"wave_height_m": 1.9, "swell_period_s": 8.5, "wave_direction_deg": 0.0,
			"steepness": 1.0, "set_punch": 1.5, "wind": -0.25, "break_intensity": 0.65,
			"break_shape": BREAK_PLUNGING, "curl_pitch": 1.25, "bar_position_m": 78.0, "sandbar_height": 1.3,
			"deep_depth_m": 18.0, "tide": 0.1, "beach_slope": 0.5, "sun_time": 0.35,
		},
		"Heavy Barrel": {
			"wave_height_m": 3.2, "swell_period_s": 11.0, "wave_direction_deg": -5.0,
			"steepness": 1.3, "set_punch": 1.2, "wind": -0.5, "break_intensity": 0.95,
			"break_shape": BREAK_HEAVY, "curl_pitch": 1.3, "bar_position_m": 62.0, "sandbar_height": 2.0,
			"deep_depth_m": 26.0, "tide": -0.1, "beach_slope": 0.68, "sun_time": 0.55,
		},
		"Storm Surge": {
			"wave_height_m": 4.5, "swell_period_s": 13.0, "wave_direction_deg": 10.0,
			"steepness": 1.2, "set_punch": 1.45, "wind": 0.85, "break_intensity": 0.9,
			"break_shape": BREAK_HEAVY, "curl_pitch": 1.1, "bar_position_m": 85.0, "sandbar_height": 2.2,
			"deep_depth_m": 14.0, "tide": 0.7, "beach_slope": 0.85, "sun_time": 0.92,
		},
		"Sunset Session": {
			"wave_height_m": 1.6, "swell_period_s": 9.5, "wave_direction_deg": -12.0,
			"steepness": 0.95, "set_punch": 1.3, "wind": -0.35, "break_intensity": 0.55,
			"break_shape": BREAK_PLUNGING, "curl_pitch": 1.0, "bar_position_m": 70.0, "sandbar_height": 1.1,
			"deep_depth_m": 18.0, "tide": 0.45, "beach_slope": 0.45, "sun_time": 0.97,
		},
		"Single Wave": {
			"wave_height_m": 2.3, "swell_period_s": 7.5, "wave_direction_deg": 58.0,
			"steepness": 1.15, "set_punch": 1.0, "wind": -0.2, "break_intensity": 0.7,
			"break_shape": BREAK_HEAVY, "curl_pitch": 1.15, "bar_position_m": 70.0, "sandbar_height": 1.6,
			"deep_depth_m": 20.0, "tide": 0.1, "beach_slope": 0.55, "sun_time": 0.45,
			"single_wave": true,
		},
	}


func apply_preset(preset_name: String) -> void:
	var all: Dictionary = presets()
	if not all.has(preset_name):
		return
	var data: Dictionary = all[preset_name]
	for key in data.keys():
		set(key, data[key])
