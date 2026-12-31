extends RefCounted
## Sole source of surface traction/resistance values. Tuned arcade
## parameters, not measured road coefficients. No movement or UI state.
enum Type { ASPHALT, GRAVEL, SNOW, MUD }
const ASPHALT:=0
const GRAVEL:=1
const SNOW:=2
const MUD:=3
const NAMES:=["Асфальт","Гравий","Снег","Грязь"]
# Units: accelerations / drag m/s²; grip values exponential decay in s^-1;
# speed-dependent coast/aero terms per speed (m/s). Asphalt exactly matches
# verified stage 1. Handbrake is a separate rear-grip/drag modifier.
const TABLE:Array[Dictionary] = [
	{"engine_accel":7.8, "brake_accel":13.2, "brake_lateral_accel":5.0,
	"coast_base":.80, "coast_speed":.025, "rolling_drag":.10, "aero_drag":.0013,
	"handbrake_drag":4.8, "lateral_grip":8.8, "braking_grip":9.8, "handbrake_grip":1.45,
	"yaw_scale":1.0, "handbrake_yaw":1.26},
	{"engine_accel":6.5, "brake_accel":9.4, "brake_lateral_accel":3.6,
	"coast_base":.96, "coast_speed":.034, "rolling_drag":.32, "aero_drag":.0021,
	"handbrake_drag":3.6, "lateral_grip":5.6, "braking_grip":6.2, "handbrake_grip":1.05,
	"yaw_scale":.95, "handbrake_yaw":1.23},
	{"engine_accel":4.8, "brake_accel":5.1, "brake_lateral_accel":1.8,
	"coast_base":.51, "coast_speed":.019, "rolling_drag":.17, "aero_drag":.0015,
	"handbrake_drag":1.8, "lateral_grip":2.6, "braking_grip":2.9, "handbrake_grip":.64,
	"yaw_scale":.80, "handbrake_yaw":1.17},
	{"engine_accel":4.3, "brake_accel":7.25, "brake_lateral_accel":2.5,
	"coast_base":1.50, "coast_speed":.068, "rolling_drag":.84, "aero_drag":.0042,
	"handbrake_drag":2.8, "lateral_grip":3.8, "braking_grip":4.2, "handbrake_grip":.83,
	"yaw_scale":.88, "handbrake_yaw":1.20},
]

static func valid_id(id:int)->int:
	return id if id>=ASPHALT and id<=MUD else ASPHALT

static func surface_name(id:int)->String:
	return NAMES[valid_id(id)]

static func properties(id:int)->Dictionary:
	# A defensive copy; clients may blend those coefficients without
	# modifying the authoritative values (which always remain floats).
	return TABLE[valid_id(id)].duplicate()
