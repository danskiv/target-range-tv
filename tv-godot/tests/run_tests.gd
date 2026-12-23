extends SceneTree
## Headless unit test runner for PULSE STRIKE v3.0 (auto-discovers res://tests/unit/test_*.gd).

const UNIT_DIR: String = "res://tests/unit"


var _started: bool = false


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run_all_tests()
	return false


func _run_all_tests() -> void:
	var files: Array[String] = _discover_test_files()
	if files.is_empty():
		printerr("[FAIL] No unit test files found in %s" % UNIT_DIR)
		quit(1)
		return

	var total_passed: int = 0
	var total_failed: int = 0

	for path: String in files:
		var script_res: Resource = load(path)
		var gd_script: GDScript = script_res as GDScript
		if gd_script == null or not gd_script.can_instantiate():
			printerr("[FAIL] Could not load test script: %s" % path)
			total_failed += 1
			continue
		var suite: Object = (script_res as GDScript).new()
		var methods: Array[String] = _get_test_methods(suite)
		print("=== Suite: %s (%d tests) ===" % [path.get_file(), methods.size()])

		for method_name: String in methods:
			if suite.has_method("set_tree"):
				suite.call("set_tree", self)
			if suite.has_method("clear_failures"):
				suite.call("clear_failures")
			if suite.has_method("before_each"):
				suite.call("before_each")

			var ret: Variant = suite.call(method_name)

			if suite.has_method("after_each"):
				suite.call("after_each")

			var failures: Array = []
			if suite.has_method("get_failures"):
				failures = suite.call("get_failures")

			var ok: bool = failures.is_empty() and (typeof(ret) != TYPE_BOOL or bool(ret))
			if ok:
				total_passed += 1
				print("  [PASS] %s" % method_name)
			else:
				total_failed += 1
				printerr("  [FAIL] %s" % method_name)
				for msg: Variant in failures:
					printerr("         - %s" % str(msg))

	print("=== Summary: %d passed, %d failed ===" % [total_passed, total_failed])
	quit(0 if total_failed == 0 else 1)


func _discover_test_files() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(UNIT_DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir() and file_name.begins_with("test_") and file_name.ends_with(".gd"):
			out.append("%s/%s" % [UNIT_DIR, file_name])
		file_name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _get_test_methods(obj: Object) -> Array[String]:
	var names: Array[String] = []
	for info: Dictionary in obj.get_method_list():
		var m_name: String = str(info.get("name", ""))
		if m_name.begins_with("test_"):
			names.append(m_name)
	names.sort()
	return names
