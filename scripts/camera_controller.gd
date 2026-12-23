class_name CameraController
extends Camera2D
## 视图控制：滚轮缩放（以鼠标为中心）、中键拖拽平移、右键拖拽旋转。
## 变换只走相机属性，不自绘矩阵；鼠标→世界坐标统一由 get_global_mouse_position() 提供。

const ZOOM_MIN := 0.05
const ZOOM_MAX := 20.0
const ZOOM_STEP := 1.15
const ROTATE_SPEED := 0.005  # 弧度/像素
const EDGE_MARGIN := 2.0  # 拖拽时鼠标距视口边界多少像素触发环绕传送

var _panning := false
var _rotating := false
var _raw_rotation := 0.0  # 未吸附的累计旋转角（Shift 松开后从它继续）
## 鼠标悬停在编辑器面板上时由 editor 每帧同步；true 时滚轮不缩放视角
## （面板自身若有滚动区由它消费滚轮，面板空白处也不应带动视图）
var ui_hover_active := false
## 环绕边界（视口坐标）：editor 每帧同步为面板之间的画布可见区，
## 鼠标到面板边缘就传送到对侧；为空时回退到整个视口。
var drag_rect := Rect2()
var _has_last_mouse := false  # 拖拽采样基准是否有效
var _last_mouse := Vector2.ZERO
var _wrap_pending := false  # 刚环绕传送过：下一帧只重置基准，不产生位移

# 缩放过渡动画：滚轮只改目标值，_process 逐帧插值并保持锚点世界坐标不动
var _target_zoom := Vector2.ONE
var _zoom_anchor_screen := Vector2.ZERO
var _zoom_anchor_world := Vector2.ZERO
var _zoom_animating := false
const ZOOM_SMOOTHING := 14.0  # 越大越快收敛


func _ready() -> void:
	# Godot 默认 ignore_rotation=true，相机旋转会被视图计算忽略（实测 4.7.2）。
	# 必须关掉，右键旋转才生效；本类所有屏幕↔世界换算模型也已按旋转视图校准
	# （见 tests/camera_probe.gd：模型与实际 canvas transform 逐点一致）。
	ignore_rotation = false
	_target_zoom = zoom


func _process(delta: float) -> void:
	# 兜底：鼠标在 UI 面板上松开时，按键释放事件会被 Control 消费，
	# _unhandled_input 收不到，导致拖拽标志卡死、地图跟着鼠标走。
	# （预览模式下左键也参与平移，故一并检测）
	if _panning and not Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE) \
			and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_panning = false
	if _rotating and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_rotating = false
	# 拖拽平移：每帧按鼠标位置采样位移（不依赖 motion 事件——鼠标在面板上时
	# motion 被面板消费，_unhandled_input 收不到），并在到达面板边缘时环绕传送
	if _panning:
		var cur := get_viewport().get_mouse_position()
		_pan_step(cur)
		if _wrap_mouse_if_at_edge(cur) != Vector2.INF:
			_wrap_pending = true  # 下一帧以传送后的位置为新基准，跳过 warp 跳变
	else:
		_has_last_mouse = false
	# 缩放过渡：逐帧插值到目标缩放，并保持锚点世界坐标钉在锚点屏幕位置
	if _zoom_animating:
		var center := get_viewport().get_visible_rect().size * 0.5
		var k := 1.0 - exp(-ZOOM_SMOOTHING * delta)
		zoom = zoom.lerp(_target_zoom, k)
		global_position = _zoom_anchor_world - ((_zoom_anchor_screen - center) / zoom).rotated(rotation)
		if zoom.distance_to(_target_zoom) < maxf(_target_zoom.x, 0.01) * 0.002:
			zoom = _target_zoom
			global_position = _zoom_anchor_world - ((_zoom_anchor_screen - center) / zoom).rotated(rotation)
			_zoom_animating = false


## 平移/旋转开始时立刻落到目标缩放，避免锚点修正与拖拽互相拉扯
func _finish_zoom_anim() -> void:
	if _zoom_animating:
		zoom = _target_zoom
		_zoom_animating = false


## 由编辑器驱动的左键平移（预览模式专用）：命中跳转标记时不启动
func set_left_pan(active: bool) -> void:
	_panning = active


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if ui_hover_active and (mb.button_index == MOUSE_BUTTON_WHEEL_UP \
				or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			return  # 鼠标在面板上：屏蔽滚轮视角缩放
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_at(ZOOM_STEP, get_viewport().get_mouse_position())
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_at(1.0 / ZOOM_STEP, get_viewport().get_mouse_position())
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_finish_zoom_anim()
			_panning = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_finish_zoom_anim()
			_rotating = mb.pressed
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		# 平移不在这里做：改由 _process 按鼠标位置采样（见 _pan_step），
		# 这样鼠标在面板上（motion 被面板消费）也能继续拖拽并触发边缘环绕
		if _rotating:
			# 按住 Shift：吸附到 45° 整数倍（累计原始角，跨过 22.5° 边界跳变）
			_raw_rotation += mm.relative.x * ROTATE_SPEED
			if mm.shift_pressed:
				rotation = snappedf(_raw_rotation, PI / 4.0)
			else:
				rotation = _raw_rotation


## 拖拽平移：按鼠标位置采样位移。环绕传送后的第一帧只重置基准、不产生位移，
## 因此不需要相机补偿——画面连续，补偿距离也不会有误差。
func _pan_step(cur: Vector2) -> void:
	if _wrap_pending or not _has_last_mouse:
		_last_mouse = cur
		_has_last_mouse = true
		_wrap_pending = false
		return
	global_position -= ((cur - _last_mouse) / zoom).rotated(rotation)
	_last_mouse = cur


## 拖拽平移时鼠标到达边缘 → 传送到对侧（像 Godot 2D 视图）。
## 边缘 = 面板之间的画布可见区（editor 每帧同步到 drag_rect）；鼠标越过边缘
## 爬到面板上也算触发，把它拉回可见区对侧，拖拽不会中断。
## 返回传送目标位置；未环绕返回 Vector2.INF。
func _wrap_mouse_if_at_edge(mouse_pos: Vector2) -> Vector2:
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return Vector2.INF
	var rect := drag_rect
	if rect.size.x <= 1.0 or rect.size.y <= 1.0:
		rect = Rect2(Vector2.ZERO, vp)
	var target := mouse_pos
	var wrapped := false
	if mouse_pos.x <= rect.position.x + EDGE_MARGIN:
		target.x = rect.end.x - EDGE_MARGIN - 1.0
		wrapped = true
	elif mouse_pos.x >= rect.end.x - EDGE_MARGIN:
		target.x = rect.position.x + EDGE_MARGIN + 1.0
		wrapped = true
	if mouse_pos.y <= rect.position.y + EDGE_MARGIN:
		target.y = rect.end.y - EDGE_MARGIN - 1.0
		wrapped = true
	elif mouse_pos.y >= rect.end.y - EDGE_MARGIN:
		target.y = rect.position.y + EDGE_MARGIN + 1.0
		wrapped = true
	if not wrapped:
		return Vector2.INF
	# warp_mouse 用窗口像素坐标，项目是 canvas_items 拉伸，需按窗口/视口比例换算
	var win := get_window()
	if win != null:
		var win_size := win.size
		Input.warp_mouse(Vector2(target.x * win_size.x / vp.x, target.y * win_size.y / vp.y))
	else:
		Input.warp_mouse(target)
	return target


## 以 screen_pos（屏幕坐标）为不动点设定缩放目标，实际缩放由 _process 逐帧过渡
func _zoom_at(factor: float, screen_pos: Vector2) -> void:
	var center := get_viewport().get_visible_rect().size * 0.5
	var offset := screen_pos - center
	# 动画期间再次滚轮：用当前缩放重取锚点世界坐标，保证锚点连续不动
	_zoom_anchor_world = _screen_offset_to_world(offset)
	_zoom_anchor_screen = screen_pos
	_target_zoom = (_target_zoom * factor).clamp(Vector2.ONE * ZOOM_MIN, Vector2.ONE * ZOOM_MAX)
	_zoom_animating = true


## 屏幕偏移（相对视口中心）→ 世界坐标；与相机 canvas 变换互逆
func _screen_offset_to_world(screen_offset: Vector2) -> Vector2:
	return global_position + (screen_offset / zoom).rotated(rotation)
