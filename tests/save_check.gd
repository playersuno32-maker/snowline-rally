extends SceneTree

const Save = preload("res://scripts/save.gd")
var _checks: int = 0
var _failures: int = 0
var _dir: String


func _initialize() -> void:
	_dir = "user://save_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if DirAccess.make_dir_recursive_absolute(_dir) != OK:
		push_error("Could not create isolated test directory.")
		quit(1)
		return
	_run()
	DirAccess.remove_absolute(_dir)
	print("SAVE_QA_RESULT checks=%d failures=%d" % [_checks, _failures])
	quit(0 if _failures == 0 else 1)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	print("SAVE_QA %s %s" % ["PASS" if condition else "FAIL", label])
	if not condition:
		_failures += 1


func _write_text(path: String, value: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_check(false, "fixture writable: " + path.get_file())
		return
	file.store_string(value)
	file.close()


func _run() -> void:
	var path := _dir.path_join("records.cfg")
	var save := Save.new(path)
	save.load_records()
	_check(save.storage_ok, "missing local record is healthy")
	_check(save.best_time("time_attack") == 0.0 and save.best_time("delivery") == 0.0 and save.best_cargo() == 0.0, "missing defaults")
	_check(save.best_time("not-a-mode") == 0.0, "unknown best lookup")
	_check(not save.record_result("nope", 20.0, 50.0), "unknown mode ignored")
	for invalid: float in [0.0, -1.0, INF, -INF, NAN, Save.MAX_TIME_SECONDS + 1.0]:
		_check(not save.record_result("time_attack", invalid, 0.0), "invalid time: %s" % str(invalid))
	for invalid: float in [-1.0, 0.0, 101.0, INF, NAN]:
		_check(not save.record_result("delivery", 15.0, invalid), "invalid cargo: %s" % str(invalid))
	_check(not FileAccess.file_exists(path), "no record file created on invalid results")
	_check(save.record_result("time_attack", 64.25, 0.0), "initial time attack")
	_check(save.storage_ok and FileAccess.file_exists(path), "first record is persistent")
	_check(save.record_result("delivery", 75.5, 73.0), "initial delivery")
	_check(save.best_time("time_attack") == 64.25 and save.best_time("delivery") == 75.5 and save.best_cargo() == 73.0, "records independent")
	var old := FileAccess.get_file_as_string(path)
	_check(not save.record_result("time_attack", 70.0, 0.0), "slower time attack ignored")
	_check(not save.record_result("delivery", 78.0, 99.0), "slower delivery with better cargo ignored")
	_check(not save.record_result("delivery", 75.5, 100.0), "equal delivery ignored")
	_check(FileAccess.get_file_as_string(path) == old, "worse and equal do not rewrite disk")
	# Exercise arbitrary actual timer precision, not only exact quarters.
	var precise := 38.0 + 17.0 / 60.0
	_check(save.record_result("time_attack", precise, 0.0), "faster time attack")
	_check(save.record_result("delivery", 52.0 + 11.0 / 60.0, 45.75), "faster delivery updates associated cargo")
	_check(save.storage_ok, "arbitrary timer precision safely saved")
	var reopened := Save.new(path)
	reopened.load_records()
	_check(reopened.storage_ok and is_equal_approx(reopened.best_time("time_attack"), precise) and is_equal_approx(reopened.best_time("delivery"), 52.0 + 11.0 / 60.0) and reopened.best_cargo() == 45.75, "new instance reloads complete record")

	# Actual integrated 1000m run clocks accumulated from 60Hz physics,
	# not artificial exact fractions. ConfigFile serializes doubles textually.
	var route_path := _dir.path_join("actual_route.cfg")
	var route := Save.new(route_path)
	route.load_records()
	var actual_ta: float = 0.0
	for j in 4824:
		actual_ta += 1.0 / 60.0
	var actual_delivery: float = 0.0
	for j in 6224:
		actual_delivery += 1.0 / 60.0
	_check(route.record_result("time_attack", actual_ta) and route.storage_ok, "actual 4824-tick TA saves")
	_check(route.record_result("delivery", actual_delivery, 100.0) and route.storage_ok, "actual 6224-tick delivery saves after TA")
	var route_reopen := Save.new(route_path)
	route_reopen.load_records()
	_check(route_reopen.storage_ok and absf(route_reopen.best_time("time_attack") - actual_ta) < 1e-8 and absf(route_reopen.best_time("delivery") - actual_delivery) < 1e-8 and route_reopen.best_cargo() == 100.0, "actual route both scores/cargo survive reopen")
	_check(not route_reopen.record_result("delivery", actual_delivery, 99.0), "same actual 6224-tick time does not overwrite cargo after reload")
	_check(not route_reopen.record_result("delivery", actual_delivery + 1.0 / 60.0, 100.0), "one tick slower never replaces best")
	_check(route_reopen.record_result("delivery", actual_delivery - 1.0 / 60.0, 86.0) and route_reopen.storage_ok, "one tick faster replaces best")
	DirAccess.remove_absolute(route_path)

	var corrupted := _dir.path_join("corrupt.cfg")
	_write_text(corrupted, "[meta]\nversion=89\n[time_attack]\ntime=11.0\n")
	var snapshot := FileAccess.get_file_as_string(corrupted)
	var future := Save.new(corrupted)
	future.load_records()
	_check(not future.storage_ok and future.best_time("time_attack") == 0.0, "future schema warns without reading incompatible record")
	_check(future.record_result("time_attack", 59.0), "future schema accepts session result")
	_check(not future.storage_ok and FileAccess.get_file_as_string(corrupted) == snapshot, "future schema never overwritten")
	_write_text(corrupted, "this isn't a ConfigFile!\nnot_even_a_section")
	var bad := Save.new(corrupted)
	bad.load_records()
	_check(not bad.storage_ok and bad.best_time("delivery") == 0.0, "malformed file warns and defaults")
	_check(bad.record_result("delivery", 88.0, 65.0) and bad.storage_ok, "new valid result recovers malformed record")
	_write_text(corrupted, "[meta]\nversion=1\n[time_attack]\ntime=45.0\n[delivery]\ntime=52.0\ncargo=-2.0\n")
	var partial := Save.new(corrupted)
	partial.load_records()
	_check(not partial.storage_ok and partial.best_time("time_attack") == 45.0 and partial.best_time("delivery") == 0.0 and partial.best_cargo() == 0.0, "corrupt mode rejected, healthy mode retained")
	_check(partial.record_result("delivery", 70.0, 50.0) and partial.storage_ok, "partial record recovery preserves good time")
	_write_text(corrupted, "[meta]\nversion=1\n[time_attack]\ntime=\"FAST\"\n[delivery]\ntime=true\ncargo=50.0\n")
	var invalid_types := Save.new(corrupted)
	invalid_types.load_records()
	_check(not invalid_types.storage_ok and invalid_types.best_time("time_attack") == 0.0 and invalid_types.best_time("delivery") == 0.0, "reject string and bool types")
	_write_text(corrupted, "[meta]\nversion=1\n[time_attack]\ntime=0.0\n[delivery]\ntime=0.0\ncargo=100.0\n")
	var inconsistent := Save.new(corrupted)
	inconsistent.load_records()
	_check(not inconsistent.storage_ok and inconsistent.best_cargo() == 0.0, "cargo without associated delivery rejected")

	_write_text(corrupted, "[meta]\nversion=1\n[time_attack]\ntime=28.0\n")
	var missing_keys := Save.new(corrupted)
	missing_keys.load_records()
	_check(not missing_keys.storage_ok and missing_keys.best_time("time_attack") == 28.0 and missing_keys.best_time("delivery") == 0.0, "missing v1 keys warn but preserve healthy mode")

	var missing_parent := _dir.path_join("not_a_directory/records.cfg")
	var unavailable := Save.new(missing_parent)
	unavailable.load_records()
	_check(not unavailable.storage_ok, "missing storage directory warns")
	_check(unavailable.record_result("time_attack", 62.0) and unavailable.best_time("time_attack") == 62.0 and not unavailable.storage_ok, "failed write retains in-memory best")
	_check(not unavailable.record_result("time_attack", 63.0), "worse session score ignored")
	unavailable.load_records()
	_check(unavailable.best_time("time_attack") == 62.0 and not unavailable.storage_ok, "re-read unavailable preserves session best")
	DirAccess.make_dir_recursive_absolute(missing_parent.get_base_dir())
	_check(unavailable.record_result("delivery", 71.0, 16.0) and unavailable.storage_ok, "restored storage writes session bests")
	var restored := Save.new(missing_parent)
	restored.load_records()
	_check(restored.storage_ok and restored.best_time("time_attack") == 62.0 and restored.best_cargo() == 16.0, "reopened recovered records")
	DirAccess.remove_absolute(missing_parent)
	DirAccess.remove_absolute(missing_parent.get_base_dir())
	var directory_target := _dir.path_join("is_directory")
	DirAccess.make_dir_absolute(directory_target)
	var wrong_path := Save.new(directory_target)
	wrong_path.load_records()
	_check(not wrong_path.storage_ok and wrong_path.record_result("delivery", 31.0, 99.0) and not wrong_path.storage_ok, "directory cannot be overwritten")
	_check(DirAccess.dir_exists_absolute(directory_target), "failed save leaves destination untouched")
	DirAccess.remove_absolute(directory_target)
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(corrupted)
	_check(DirAccess.get_files_at(_dir).is_empty() and DirAccess.get_directories_at(_dir).is_empty(), "no temporary files left after writes")
