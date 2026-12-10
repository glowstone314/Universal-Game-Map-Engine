class_name CameraController
extends Camera2D
## 视图控制：滚轮缩放（以鼠标为中心）、中键拖拽平移、右键拖拽旋转。
## 变换只走相机属性，不自绘矩阵；鼠标→世界坐标统一由 get_global_mouse_position() 提供。

const ZOOM_MIN := 0.05
const ZOOM_MAX := 20.0
const ZOOM_STEP := 1.15
const ROTATE_SPEED := 0.005  # 弧度/像素

var _panning := false
var _rotating := false
var _raw_rotation := 0.0  # 未吸附的累计旋转角（Shift 松开后从它继续）


func _ready() -> void:
	# Godot 默认 ignore_rotation=true，相机旋转会被视图计算忽略（实测 4.7.2）。
	# 必须关掉，右键旋转才生效；本类所有屏幕↔世界换算模型也已按旋转视图校准
	# （见 tests/camera_probe.gd：模型与实际 canvas transform 逐点一致）。
	ignore_rotation = false


func _process(_delta: float) -> void:
	# 兜底：鼠标在 UI 面板上松开时，按键释放事件会被 Control 消费，
	# _unhandled_input 收不到，导致拖拽标志卡死、地图跟着鼠标走。
	# （预览模式下左键也参与平移，故一并检测）
	if _panning and not Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE) \
			and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_panning = false
	if _rotating and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_rotating = false


## 由编辑器驱动的左键平移（预览模式专用）：命中跳转标记时不启动
func set_left_pan(active: bool) -> void:
	_panning = active


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_at(ZOOM_STEP, get_viewport().get_mouse_position())
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_at(1.0 / ZOOM_STEP, get_viewport().get_mouse_position())
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_rotating = mb.pressed
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _panning:
			global_position -= (mm.relative / zoom).rotated(rotation)
		elif _rotating:
			# 按住 Shift：吸附到 45° 整数倍（累计原始角，跨过 22.5° 边界跳变）
			_raw_rotation += mm.relative.x * ROTATE_SPEED
			if mm.shift_pressed:
				rotation = snappedf(_raw_rotation, PI / 4.0)
			else:
				rotation = _raw_rotation


## 以 screen_pos（屏幕坐标）为不动点缩放视图
func _zoom_at(factor: float, screen_pos: Vector2) -> void:
	var center := get_viewport().get_visible_rect().size * 0.5
	var offset := screen_pos - center
	var world_before := _screen_offset_to_world(offset)
	zoom = (zoom * factor).clamp(Vector2.ONE * ZOOM_MIN, Vector2.ONE * ZOOM_MAX)
	var world_after := _screen_offset_to_world(offset)
	global_position += world_before - world_after


## 屏幕偏移（相对视口中心）→ 世界坐标；与相机 canvas 变换互逆
func _screen_offset_to_world(screen_offset: Vector2) -> Vector2:
	return global_position + (screen_offset / zoom).rotated(rotation)
