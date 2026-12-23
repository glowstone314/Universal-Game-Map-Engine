class_name PanelSystem
extends Control
## 全屏五区面板系统（重做版，独立模块）。
##
## ┌──────────────────────────────┐
## │ 顶部导航栏（TOP_H，不可收起）  │
## ├──────┬───────────────┬───────┤
## │ 左   │   中间（空）   │  右   │
## │ 子面板│               │ 子面板 │
## ├──────┴───────────────┴───────┤ ← 占角关：底部子面板占用左下/右下角
## │ 底部子面板                    │    占角开：左/右子面板向下延伸
## ├──────────────────────────────┤
## │ 状态栏（STATUS_H，固定）       │
## └──────────────────────────────┘
##
## 职责边界：本模块只管"面板框架"——五区容器、布局计算、宽度/高度拖拽、
## 收起把手、占角开关、折叠。面板里"装什么内容"由外部往各区内容容器里填。
## 底部子面板内部区域的分隔条（ratio 拖拽）属于内容职责，不在本模块。

signal changed  # 布局或状态变化（外部据此刷新内容与持久化）

const TOP_H := 56.0
const STATUS_H := 32.0
const LEFT_MIN := 160.0
const LEFT_MAX := 500.0
const RIGHT_MIN := 200.0
const RIGHT_MAX := 520.0
const BOTTOM_MIN := 120.0
const BOTTOM_MAX := 520.0
const BOTTOM_COLLAPSED := 30.0
const HANDLE_W := 8.0
## 面板背景不透明度（<1 即半透明）：透过面板能看到地图，
## 拖拽环绕时面板区域同样算可见区
const PANEL_ALPHA := 0.5


## 把面板背景改为半透明（只改背景 stylebox，文字/控件不受影响）
static func make_translucent(panel: PanelContainer) -> void:
	if panel == null:
		return
	var base := panel.get_theme_stylebox("panel")
	if base is StyleBoxFlat:
		var flat := (base as StyleBoxFlat).duplicate() as StyleBoxFlat
		var c := flat.bg_color
		c.a = PANEL_ALPHA
		flat.bg_color = c
		panel.add_theme_stylebox_override("panel", flat)
	else:
		var flat2 := StyleBoxFlat.new()
		flat2.bg_color = Color(0.1, 0.1, 0.13, PANEL_ALPHA)
		flat2.set_content_margin_all(6.0)
		panel.add_theme_stylebox_override("panel", flat2)

# ---------- 状态 ----------
var left_width := 230.0
var right_width := 300.0
var bottom_height := 190.0
var left_collapsed := false
var right_collapsed := false
var bottom_collapsed := false
var left_occupy := false   # 左子面板向下延伸占用左下角
var right_occupy := false  # 右子面板向下延伸占用右下角

var _preview := false
var _left_collapsed_before_preview := false

# ---------- 五区容器 ----------
var top_bar: Control
var left_panel: PanelContainer
var right_panel: PanelContainer
var bottom_panel: PanelContainer
var status_bar: Control
## 各区内容容器（外部填充）
var left_content: VBoxContainer
var right_content: VBoxContainer
var bottom_content: VBoxContainer

var _left_occupy_btn: Button
var _right_occupy_btn: Button
var _left_handle: ColorRect
var _right_handle: ColorRect
var _bottom_handle: ColorRect
var _left_toggle: Button
var _right_toggle: Button

# ---------- 拖拽状态 ----------
var _drag_kind := ""  # "" / "left" / "right" / "bottom"
var _drag_offset := 0.0
var _drag_start := 0.0
var _drag_start_h := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # 中间空区不挡画布
	_build_regions()
	_build_handles()
	refresh()


func _process(_delta: float) -> void:
	# 拖拽中在面板外松开时 release 不送达拖拽条 → 兜底收尾
	if _drag_kind != "" and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_end_drag()


# ---------- 构建 ----------

func _build_regions() -> void:
	top_bar = Control.new()
	top_bar.name = "TopBar"
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top_bar)

	status_bar = Control.new()
	status_bar.name = "StatusBar"
	status_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(status_bar)

	var lr := _make_side_panel("Left")
	left_panel = lr["panel"]
	left_content = lr["content"]
	_left_occupy_btn = lr["occupy_btn"]
	left_content.add_child(_left_occupy_btn)

	var rr := _make_side_panel("Right")
	right_panel = rr["panel"]
	right_content = rr["content"]
	_right_occupy_btn = rr["occupy_btn"]
	right_content.add_child(_right_occupy_btn)

	bottom_panel = PanelContainer.new()
	bottom_panel.name = "Bottom"
	add_child(bottom_panel)
	bottom_content = VBoxContainer.new()
	bottom_content.add_theme_constant_override("separation", 4)
	bottom_panel.add_child(bottom_content)


func _make_side_panel(side: String) -> Dictionary:
	var panel := PanelContainer.new()
	panel.name = side
	add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	panel.add_child(col)
	var btn := Button.new()
	btn.toggle_mode = true
	btn.text = "占用左下角" if side == "Left" else "占用右下角"
	btn.tooltip_text = "开启：%s子面板向下延伸占用%s角；关闭：该角由底部子面板占用" % [
		"左" if side == "Left" else "右", "左下" if side == "Left" else "右下"]
	# 必须用 toggled（pressed 无参数）；toggled 先传 bool，bind 附加的参数在后面，
	# 所以用 lambda 显式转发到 set_occupy(side, on)
	var side_key := side.to_lower()
	btn.toggled.connect(func(on: bool) -> void: set_occupy(side_key, on))
	return {"panel": panel, "content": col, "occupy_btn": btn}


func _build_handles() -> void:
	_left_handle = _make_handle(Control.CURSOR_HSIZE, "left")
	_right_handle = _make_handle(Control.CURSOR_HSIZE, "right")
	_bottom_handle = _make_handle(Control.CURSOR_VSIZE, "bottom")
	_left_toggle = _make_toggle("left")
	_right_toggle = _make_toggle("right")


func _make_handle(cursor: int, kind: String) -> ColorRect:
	var h := ColorRect.new()
	h.color = Color(1.0, 1.0, 1.0, 0.12)
	h.mouse_default_cursor_shape = cursor
	h.gui_input.connect(_on_handle_input.bind(kind))
	add_child(h)
	return h


func _make_toggle(side: String) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(20, 44)
	b.pressed.connect(toggle_side.bind(side))
	add_child(b)
	return b


# ---------- 度量（唯一事实来源） ----------

## 侧面板有效宽度：设置值与内容 min 宽取大者（锚定控件会被 min 宽撑大，
## 所有边界统一走这里，避免出现两条错开的边）
func left_width_eff() -> float:
	if left_collapsed:
		return 0.0
	return maxf(left_width, left_panel.get_combined_minimum_size().x)


func right_width_eff() -> float:
	if right_collapsed:
		return 0.0
	return maxf(right_width, right_panel.get_combined_minimum_size().x)


func bottom_height_eff() -> float:
	return BOTTOM_COLLAPSED if bottom_collapsed else bottom_height


## 底部子面板左右被侧面板占用的宽度（占角开或侧面板收起时为 0）
func bottom_left_inset() -> float:
	return left_width_eff() if left_occupy else 0.0


func bottom_right_inset() -> float:
	return right_width_eff() if right_occupy else 0.0


## 未被面板遮挡的可见区域（屏幕坐标）——跳转定位等用
func visible_rect() -> Rect2:
	var vp := get_viewport_rect().size
	var x0 := left_width_eff()
	var x1 := vp.x - right_width_eff()
	var y0 := TOP_H
	var y1 := vp.y - STATUS_H - bottom_height_eff()
	return Rect2(Vector2(x0, y0), Vector2(maxf(x1 - x0, 0.0), maxf(y1 - y0, 0.0)))


# ---------- 布局 ----------

func refresh(emit_changed := true) -> void:
	var vp := get_viewport_rect().size
	var lw := left_width_eff()
	var rw := right_width_eff()
	var bh := bottom_height_eff()
	var bl := bottom_left_inset()
	var br := bottom_right_inset()

	top_bar.position = Vector2.ZERO
	top_bar.size = Vector2(vp.x, TOP_H)
	status_bar.position = Vector2(0.0, vp.y - STATUS_H)
	status_bar.size = Vector2(vp.x, STATUS_H)

	# 侧面板：占角开 → 延伸到状态栏上缘；关 → 止于底部子面板上缘
	var side_bottom_l := vp.y - STATUS_H - (0.0 if left_occupy else bh)
	var side_bottom_r := vp.y - STATUS_H - (0.0 if right_occupy else bh)
	left_panel.visible = not left_collapsed
	left_panel.position = Vector2(0.0, TOP_H)
	left_panel.size = Vector2(lw, maxf(side_bottom_l - TOP_H, 0.0))
	right_panel.visible = not right_collapsed
	right_panel.position = Vector2(vp.x - rw, TOP_H)
	right_panel.size = Vector2(rw, maxf(side_bottom_r - TOP_H, 0.0))

	bottom_panel.position = Vector2(bl, vp.y - STATUS_H - bh)
	bottom_panel.size = Vector2(maxf(vp.x - bl - br, 0.0), bh)

	# 拖拽条：占角开时贯穿到状态栏上缘（与下面板边界同一条可拖边）；
	# 占角关时止于下面板上缘（下面板占用下角，不伸进去）
	_left_handle.visible = not left_collapsed
	_left_handle.position = Vector2(lw - HANDLE_W * 0.5 + 1.0, TOP_H)
	_left_handle.size = Vector2(HANDLE_W, maxf(side_bottom_l - TOP_H, 0.0))
	_right_handle.visible = not right_collapsed
	_right_handle.position = Vector2(vp.x - rw - HANDLE_W * 0.5 + 1.0, TOP_H)
	_right_handle.size = Vector2(HANDLE_W, maxf(side_bottom_r - TOP_H, 0.0))
	_bottom_handle.visible = not bottom_collapsed
	_bottom_handle.position = Vector2(bl, vp.y - STATUS_H - bh - 3.0)
	_bottom_handle.size = Vector2(maxf(vp.x - bl - br, 0.0), 6.0)

	_layout_toggles(vp, lw, rw)
	if emit_changed:
		changed.emit()


func _layout_toggles(vp: Vector2, lw: float, rw: float) -> void:
	# 预览下左面板始终收起（无把手）；右面板预览下可展开（图例组件列表需要）
	_left_toggle.visible = not _preview
	_right_toggle.visible = not _preview or not right_collapsed
	_left_toggle.text = "›" if left_collapsed else "‹"
	_right_toggle.text = "‹" if right_collapsed else "›"
	_left_toggle.tooltip_text = "展开左子面板" if left_collapsed else "收起左子面板"
	_right_toggle.tooltip_text = "展开右子面板" if right_collapsed else "收起右子面板"
	var y := vp.y * 0.4
	_left_toggle.position = Vector2(2.0 if left_collapsed else lw - 22.0, y)
	_right_toggle.position = Vector2(vp.x - 22.0 if right_collapsed else vp.x - rw + 2.0, y)


# ---------- 状态操作 ----------

func toggle_side(side: String) -> void:
	if side == "left":
		left_collapsed = not left_collapsed
	else:
		right_collapsed = not right_collapsed
	refresh()


func toggle_bottom() -> void:
	bottom_collapsed = not bottom_collapsed
	refresh()


func set_occupy(side: String, on: bool) -> void:
	if side == "left":
		left_occupy = on
		_left_occupy_btn.set_pressed_no_signal(on)
	else:
		right_occupy = on
		_right_occupy_btn.set_pressed_no_signal(on)
	refresh()


## 预览模式：左子面板强制收起（退出恢复），右子面板可展开
func set_preview(on: bool) -> void:
	if on == _preview:
		return
	_preview = on
	if on:
		_left_collapsed_before_preview = left_collapsed
		left_collapsed = true
	else:
		left_collapsed = _left_collapsed_before_preview
	refresh()


# ---------- 拖拽 ----------

func _on_handle_input(event: InputEvent, kind: String) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		get_viewport().set_input_as_handled()  # 拖拽条上的按下/松开不穿透画布
		if mb.pressed:
			_drag_kind = kind
			match kind:
				"left":
					_drag_offset = mb.global_position.x - left_width
				"right":
					_drag_offset = mb.global_position.x - (get_viewport_rect().size.x - right_width)
				"bottom":
					_drag_start = mb.global_position.y
					_drag_start_h = bottom_height
		else:
			_end_drag()
	elif event is InputEventMouseMotion and _drag_kind == kind:
		_apply_drag((event as InputEventMouseMotion).global_position)


func _apply_drag(gp: Vector2) -> void:
	match _drag_kind:
		"left":
			left_width = clampf(gp.x - _drag_offset, LEFT_MIN, LEFT_MAX)
		"right":
			right_width = clampf(get_viewport_rect().size.x - (gp.x - _drag_offset), RIGHT_MIN, RIGHT_MAX)
		"bottom":
			bottom_height = clampf(_drag_start_h - (gp.y - _drag_start), BOTTOM_MIN, BOTTOM_MAX)
	refresh(false)  # 拖拽中不发 changed（每帧通知会触发外部写盘/重建）


func _end_drag() -> void:
	_drag_kind = ""
	refresh()
