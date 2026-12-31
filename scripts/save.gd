extends RefCounted
## Versioned local personal records. No network or run-state logic lives here.

const VERSION: int = 1
const DEFAULT_PATH: String = "user://snowline_records.cfg"
const MAX_TIME_SECONDS: float = 86400.0
# ConfigFile uses a text representation of real numbers. Account only
# for at-most-10-nanosecond serialization error, not any game-timing interval.
const STORAGE_EPSILON: float = 1e-8
const MODE_TIME_ATTACK: String = "time_attack"
const MODE_DELIVERY: String = "delivery"

var storage_ok: bool = true
var _path: String
var _time_attack_best: float = 0.0
var _delivery_best: float = 0.0
var _delivery_cargo: float = 0.0
var _newer_version: bool = false


func _init(path: String = DEFAULT_PATH) -> void:
	_path = path


func load_records() -> void:
	# Never erase a better session-only record after a failed write/reload.
	storage_ok = _persistence_available()
	if not FileAccess.file_exists(_path):
		_newer_version = false
		return

	var cfg := ConfigFile.new()
	if cfg.load(_path) != OK:
		storage_ok = false
		return

	var version: Variant = cfg.get_value("meta", "version", -1)
	_newer_version = typeof(version) == TYPE_INT and version > VERSION
	if typeof(version) != TYPE_INT or version != VERSION:
		storage_ok = false
		return

	var ta: Variant = cfg.get_value(MODE_TIME_ATTACK, "time", -1.0)
	if _valid_time(ta):
		_accept_best(MODE_TIME_ATTACK, float(ta), 0.0)
	elif not _zero(ta):
		storage_ok = false

	var delivery: Variant = cfg.get_value(MODE_DELIVERY, "time", -1.0)
	var cargo: Variant = cfg.get_value(MODE_DELIVERY, "cargo", -1.0)
	if _valid_time(delivery) and _valid_cargo(cargo):
		_accept_best(MODE_DELIVERY, float(delivery), float(cargo))
	elif not (_zero(delivery) and _zero(cargo)):
		storage_ok = false


func best_time(mode: String) -> float:
	match mode:
		MODE_TIME_ATTACK: return _time_attack_best
		MODE_DELIVERY: return _delivery_best
		_: return 0.0


func best_cargo() -> float:
	return _delivery_cargo


func record_result(mode: String, elapsed: float, cargo: float = 0.0) -> bool:
	if mode != MODE_TIME_ATTACK and mode != MODE_DELIVERY:
		return false
	if not _valid_time(elapsed):
		return false
	if mode == MODE_DELIVERY and not _valid_cargo(cargo):
		return false
	if not _accept_best(mode, elapsed, cargo):
		return false

	# A failed write doesn't undo the accepted result. UI may display
	# the session record normally and warn about persistence using storage_ok.
	storage_ok = _write_records()
	return true


func _accept_best(mode: String, elapsed: float, cargo: float) -> bool:
	var previous := best_time(mode)
	if previous > 0.0 and (elapsed >= previous or absf(elapsed - previous) <= STORAGE_EPSILON):
		return false
	if mode == MODE_TIME_ATTACK:
		_time_attack_best = elapsed
	else:
		_delivery_best = elapsed
		_delivery_cargo = cargo
	return true


func _valid_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT) and is_finite(float(value))


func _same_saved_number(value: Variant, expected: float) -> bool:
	return _valid_number(value) and absf(float(value) - expected) <= STORAGE_EPSILON


func _zero(value: Variant) -> bool:
	return _valid_number(value) and float(value) == 0.0


func _valid_time(value: Variant) -> bool:
	return _valid_number(value) and float(value) > 0.0 and float(value) <= MAX_TIME_SECONDS


func _valid_cargo(value: Variant) -> bool:
	return _valid_number(value) and float(value) > 0.0 and float(value) <= 100.0


func _temp_path(kind: String) -> String:
	return "%s.%s-%d-%d" % [_path, kind, get_instance_id(), Time.get_ticks_usec()]


func _persistence_available() -> bool:
	# Godot reports whether user:// is actually backed by persistent browser
	# storage (not only its virtual filesystem). No JavaScript or network needed.
	if OS.has_feature("web") and not OS.is_userfs_persistent():
		return false
	if not DirAccess.dir_exists_absolute(_path.get_base_dir()) or DirAccess.dir_exists_absolute(_path):
		return false

	# Detect a non-writable directory without replacing the real record.
	var probe := _temp_path("probe")
	var file := FileAccess.open(probe, FileAccess.WRITE)
	if file == null:
		return false
	file.store_8(0)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return DirAccess.remove_absolute(probe) == OK and ok


func _write_records() -> bool:
	# Leave an unsupported future version intact.
	if _newer_version or not _persistence_available():
		return false

	var cfg := ConfigFile.new()
	cfg.set_value("meta", "version", VERSION)
	cfg.set_value(MODE_TIME_ATTACK, "time", _time_attack_best)
	cfg.set_value(MODE_DELIVERY, "time", _delivery_best)
	cfg.set_value(MODE_DELIVERY, "cargo", _delivery_cargo)

	# Save in the same directory, confirm the new file is readable, then
	# atomically replace the old path. Never delete the previous record
	# first, including if rename is unavailable on this filesystem.
	var temp := _temp_path("tmp")
	if cfg.save(temp) != OK:
		DirAccess.remove_absolute(temp)
		return false
	var check := ConfigFile.new()
	if check.load(temp) != OK or check.get_value("meta", "version", 0) != VERSION \
			or not _same_saved_number(check.get_value(MODE_TIME_ATTACK, "time", -1.0), _time_attack_best) \
			or not _same_saved_number(check.get_value(MODE_DELIVERY, "time", -1.0), _delivery_best) \
			or not _same_saved_number(check.get_value(MODE_DELIVERY, "cargo", -1.0), _delivery_cargo):
		DirAccess.remove_absolute(temp)
		return false
	if DirAccess.rename_absolute(temp, _path) != OK:
		DirAccess.remove_absolute(temp)
		return false
	return true
