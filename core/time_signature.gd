class_name TimeSignature
extends RefCounted

## One time-signature keyframe. `beat` is the first beat of the new measure.
## The denominator is the note value that gets one beat line; four denominator
## units fill one quarter-note beat, so 6/8 = 6 × 1/2 = 3 chart beats per bar.

const DEFAULT_NUMERATOR := 4
const DEFAULT_DENOMINATOR := 4
const MAX_NUMERATOR := 32
const VALID_DENOMINATORS := [1, 2, 4, 8, 16, 32, 64]

var beat: float = 0.0
var numerator: int = DEFAULT_NUMERATOR
var denominator: int = DEFAULT_DENOMINATOR


func _init(p_beat: float = 0.0, p_numerator: int = DEFAULT_NUMERATOR, p_denominator: int = DEFAULT_DENOMINATOR) -> void:
	beat = p_beat
	numerator = p_numerator
	denominator = p_denominator


## Chart beats covered by one denominator unit (4/4 → 1, 6/8 → 0.5).
func unit_beats() -> float:
	return 4.0 / float(maxi(1, denominator))


## Chart beats covered by one full measure (4/4 → 4, 3/4 → 3, 6/8 → 3).
func bar_beats() -> float:
	return float(maxi(1, numerator)) * unit_beats()


func label() -> String:
	return "%d/%d" % [numerator, denominator]


func is_valid() -> bool:
	return numerator >= 1 and numerator <= MAX_NUMERATOR \
		and denominator in VALID_DENOMINATORS and beat >= -0.0001


func to_dict() -> Dictionary:
	return {
		"beat": snappedf(beat, 0.001),
		"numerator": numerator,
		"denominator": denominator,
	}


static func from_dict(data: Dictionary) -> TimeSignature:
	return TimeSignature.new(
		float(data.get("beat", 0.0)),
		int(data.get("numerator", data.get("beats_per_bar", DEFAULT_NUMERATOR))),
		int(data.get("denominator", DEFAULT_DENOMINATOR))
	)
