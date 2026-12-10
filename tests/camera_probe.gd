extends SceneTree
## 相机探针（headless）：
##   godot --headless --script res://tests/camera_probe.gd
## 验证：
##   1. Camera2D.ignore_rotation 的默认值（怀疑默认 true 导致右键旋转无效）
##   2. ignore_rotation=false 后，camera_controller 的屏幕→世界换算模型
##      与实际 viewport canvas transform 是否一致（决定缩放/平移数学是否成立）

var _failures := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var world := Node2D.new()
	root.add_child(world)
	var cam := CameraController.new()
	world.add_child(cam)
	cam.make_current()
	await process_frame
	await process_frame

	print("1. ignore_rotation (入树后，应被 _ready 设为 false) = %s" % cam.ignore_rotation)
	if cam.ignore_rotation:
		_failures += 1
		print("FAIL: ignore_rotation 仍为 true，右键旋转不会生效")

	# 关掉 ignore_rotation，检查换算模型
	cam.ignore_rotation = false
	cam.global_position = Vector2(500, 300)
	cam.zoom = Vector2(2.0, 2.0)
	cam.rotation = 0.7
	await process_frame
	await process_frame

	var center: Vector2 = cam.get_viewport().get_visible_rect().size * 0.5
	var inv: Transform2D = root.get_canvas_transform().affine_inverse()

	for offset: Vector2 in [Vector2(100, -50), Vector2(-200, 80), Vector2.ZERO]:
		var model: Vector2 = cam._screen_offset_to_world(offset)
		var actual: Vector2 = inv * (center + offset)
		var ok := model.distance_to(actual) < 0.01
		print("2. offset=%s  model=%s  actual=%s  match=%s" % [offset, model, actual, ok])
		if not ok:
			_failures += 1

	# 3. 右键旋转：无 Shift 精确累计
	var rmb := InputEventMouseButton.new()
	rmb.button_index = MOUSE_BUTTON_RIGHT
	rmb.pressed = true
	cam._unhandled_input(rmb)
	for i in 5:
		var mm := InputEventMouseMotion.new()
		mm.relative = Vector2(40, 0)  # 5 × 40px × 0.005 = 1.0 rad
		mm.shift_pressed = false
		cam._unhandled_input(mm)
	var unshifted_ok := absf(cam.rotation - 1.0) < 0.0001
	print("3. 无 Shift 旋转 5×40px → %f（期望 1.0，精确: %s）" % [cam.rotation, unshifted_ok])
	if not unshifted_ok:
		_failures += 1
	# 4. Shift 吸附 45° 整数倍
	for i in 8:
		var mm2 := InputEventMouseMotion.new()
		mm2.relative = Vector2(40, 0)
		mm2.shift_pressed = true
		cam._unhandled_input(mm2)
	var snap_ok := absf(cam.rotation - snappedf(cam.rotation, PI / 4.0)) < 0.0001
	print("4. Shift 下旋转角 = %f（45° 倍数: %s）" % [cam.rotation, snap_ok])
	if not snap_ok:
		_failures += 1
	# 5. 松开 Shift：从原始累计角继续，不再吸附
	var mm3 := InputEventMouseMotion.new()
	mm3.relative = Vector2(10, 0)
	mm3.shift_pressed = false
	cam._unhandled_input(mm3)
	var resume_ok := absf(cam.rotation - snappedf(cam.rotation, PI / 4.0)) > 0.0001
	print("5. 松开 Shift 后脱离吸附（脱离: %s）" % resume_ok)
	if not resume_ok:
		_failures += 1

	if _failures == 0:
		print("CAMERA PROBE: ALL PASS")
		quit(0)
	else:
		print("CAMERA PROBE: %d FAILURES" % _failures)
		quit(1)


func _fail(msg: String) -> void:
	print("FAIL: %s" % msg)
