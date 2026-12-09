extends Node2D
## 地图编辑器（M2）：单地图编辑闭环 + 组件模板 + 区域填色 + 坐标系统
##
## 工具状态机：选择 / 添加组件（含从模板）/ 矩形填色 / 多边形填色 / 画笔填色 / 吸管
## 所有增删改走快照式 UndoRedo；位置与颜色拖动为实时应用（不进历史，见设计稿风险）

const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"
const SELECT_THRESHOLD := 24.0  # 屏幕像素基准，实际按相机缩放换算
const BRUSH_WIDTH := 24.0
const BRUSH_MIN_STEP := 4.0     # 画笔采点最小间距（地图本地像素）

enum Tool { SELECT, PLACE, FILL_RECT, FILL_POLY, FILL_BRUSH, PICKER, CALIBRATE }

var project_id := ""
var project_data := {}
var history := UndoRedo.new()

var camera: CameraController
var dimension_root: Node2D
var map_nodes: Array[MapNode] = []
var selected_node: ComponentNode = null
var selected_region: Dictionary = {}  # 指向 regions 数组元素的引用

# 工具状态
var active_tool: Tool = Tool.SELECT
var tool_buttons: Array[Button] = []
var _pending_template := {}          # PLACE 时使用的模板数据（空 = 普通组件）
var _fill_color := Color("#3a7bd5")
var _fill_tag := "walkable"
var _rect_has_corner := false
var _rect_corner := Vector2.ZERO
var _poly_points: PackedVector2Array = []
var _poly_cursor := Vector2.ZERO
var _brush_drawing := false
var _brush_stroke: PackedVector2Array = []

var ui_layer: CanvasLayer
var title_label: Label
var _status_label: Label
var _inspector_box: VBoxContainer
var _template_box: VBoxContainer
var _fill_color_btn: ColorPickerButton
var _fill_tag_edit: LineEdit
var _new_template_dialog: AcceptDialog
var _template_name_input: LineEdit
var _calib_dialog: AcceptDialog
var _calib_gx: SpinBox
var _calib_gy: SpinBox
var _calib_pending_pixel := Vector2.ZERO
var _calib_box: VBoxContainer
var _coord_spins := {}  # "origin_0"/"step_1"/... → SpinBox
var _axis_x_check: CheckBox
var _axis_y_check: CheckBox
var _axis_swap_check: CheckBox
var _file_dialog: FileDialog

var _view_initialized := false
var _mutation_name := ""
var _snapshot_before := {}
var _file_purpose := ""  # "background" / "icon_add" / "icon_replace"
var _icon_replace_comp: Dictionary = {}
var _icon_replace_index := -1


func _ready() -> void:
	project_id = Store.current_project_id
	if project_id == "":
		get_tree().change_scene_to_file.call_deferred(MAIN_MENU_SCENE)
		return
	project_data = Store.load_project(project_id)
	if project_data.is_empty():
		push_error("项目加载失败：%s" % project_id)
		Store.current_project_id = ""
		get_tree().change_scene_to_file.call_deferred(MAIN_MENU_SCENE)
		return
	_build_world()
	_build_ui()
	_refresh_all()


func _exit_tree() -> void:
	# 离开场景前自动落盘，保证"关了再开能接着干"
	if not project_data.is_empty():
		Store.save_project(project_id, project_data)


func _process(_delta: float) -> void:
	# 坐标读数每帧轮询，不依赖鼠标事件路由（UI 上方也能持续刷新）
	_update_coord_readout(get_global_mouse_position())


# ---------- 世界 ----------

func _build_world() -> void:
	dimension_root = Node2D.new()
	dimension_root.name = "DimensionRoot"
	add_child(dimension_root)

	camera = CameraController.new()
	camera.name = "Camera"
	add_child(camera)
	camera.make_current()


func _refresh_all() -> void:
	_clear_selection()
	for child in dimension_root.get_children():
		child.queue_free()
	map_nodes.clear()

	var dims: Array = project_data.get("dimensions", [])
	if not dims.is_empty():
		var dim: Dictionary = dims[0]
		var bg_info: Dictionary = dim.get("background", {})
		var dim_bg := Polygon2D.new()
		var s := 10000.0
		dim_bg.polygon = PackedVector2Array([
			Vector2(-s, -s), Vector2(s, -s), Vector2(s, s), Vector2(-s, s),
		])
		dim_bg.color = Color(String(bg_info.get("color", "#1c1c26")))
		dimension_root.add_child(dim_bg)

		for map_data: Dictionary in dim.get("maps", []):
			var node := MapNode.new()
			dimension_root.add_child(node)
			node.setup(map_data, project_id)
			node.rebuild_components()
			map_nodes.append(node)

	if not _view_initialized and not map_nodes.is_empty():
		camera.global_position = map_nodes[0].center_world()
		_view_initialized = true
	var map_node := _first_map_node()
	if map_node != null:
		var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
		if _coord_spins.size() > 0:
			_refresh_coord_ui(map_node, cs)
		_refresh_calib_list()
	_rebuild_inspector()
	_refresh_templates()


# ---------- UI ----------

func _build_ui() -> void:
	ui_layer = CanvasLayer.new()
	add_child(ui_layer)
	_build_topbar()
	_build_left_panel()
	_build_right_panel()
	_build_statusbar()


func _build_topbar() -> void:
	var top := PanelContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size = Vector2(0, 48)
	var top_box := HBoxContainer.new()
	top_box.add_theme_constant_override("separation", 12)
	top.add_child(top_box)
	title_label = Label.new()
	title_label.text = String(project_data["meta"].get("name", "项目"))
	title_label.add_theme_font_size_override("font_size", 18)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_box.add_child(title_label)
	var save_btn := Button.new()
	save_btn.text = "保存 (Ctrl+S)"
	save_btn.pressed.connect(_save_now)
	top_box.add_child(save_btn)
	var back_btn := Button.new()
	back_btn.text = "回主菜单"
	back_btn.pressed.connect(_back_to_menu)
	top_box.add_child(back_btn)
	ui_layer.add_child(top)


func _build_left_panel() -> void:
	var left := PanelContainer.new()
	left.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	left.offset_top = 56.0
	left.offset_right = 230.0
	left.offset_bottom = -40.0
	var left_scroll := ScrollContainer.new()
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(left_scroll)
	var left_box := VBoxContainer.new()
	left_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_box.add_theme_constant_override("separation", 8)
	left_scroll.add_child(left_box)

	# —— 工具 ——
	_section_header_into(left_box, "工具")
	var tool_group := ButtonGroup.new()
	var tool_names := ["选择", "添加组件", "矩形填色", "多边形填色", "画笔填色", "吸管取色", "标定坐标点"]
	tool_buttons.clear()
	for i in tool_names.size():
		var btn := Button.new()
		btn.text = tool_names[i]
		btn.toggle_mode = true
		btn.button_group = tool_group
		btn.button_pressed = i == Tool.SELECT
		btn.toggled.connect(_on_tool_toggled.bind(i as Tool))
		left_box.add_child(btn)
		tool_buttons.append(btn)

	# —— 填色 ——
	_section_header_into(left_box, "填色")
	var color_row := HBoxContainer.new()
	var color_label := Label.new()
	color_label.text = "颜色"
	color_row.add_child(color_label)
	_fill_color_btn = ColorPickerButton.new()
	_fill_color_btn.color = _fill_color
	_fill_color_btn.custom_minimum_size = Vector2(48, 28)
	_fill_color_btn.color_changed.connect(_on_fill_color_changed)
	color_row.add_child(_fill_color_btn)
	left_box.add_child(color_row)

	var tag_row := HBoxContainer.new()
	var tag_label := Label.new()
	tag_label.text = "标签"
	tag_row.add_child(tag_label)
	_fill_tag_edit = LineEdit.new()
	_fill_tag_edit.text = _fill_tag
	_fill_tag_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fill_tag_edit.text_submitted.connect(_on_fill_tag_submitted)
	tag_row.add_child(_fill_tag_edit)
	left_box.add_child(tag_row)

	var preset_row := HBoxContainer.new()
	for preset: String in ["walkable", "blocked", "water"]:
		var preset_btn := Button.new()
		preset_btn.text = preset
		preset_btn.pressed.connect(_on_tag_preset.bind(preset))
		preset_row.add_child(preset_btn)
	left_box.add_child(preset_row)

	# —— 模板 ——
	_section_header_into(left_box, "组件模板")
	var save_tpl_btn := Button.new()
	save_tpl_btn.text = "选中组件存为模板"
	save_tpl_btn.pressed.connect(_on_save_as_template)
	left_box.add_child(save_tpl_btn)
	_template_box = VBoxContainer.new()
	_template_box.add_theme_constant_override("separation", 4)
	left_box.add_child(_template_box)

	# 存为模板对话框
	_new_template_dialog = AcceptDialog.new()
	_new_template_dialog.title = "存为模板"
	_new_template_dialog.ok_button_text = "保存"
	var tpl_dialog_box := VBoxContainer.new()
	var tpl_dialog_label := Label.new()
	tpl_dialog_label.text = "模板名称："
	tpl_dialog_box.add_child(tpl_dialog_label)
	_template_name_input = LineEdit.new()
	_template_name_input.placeholder_text = "物资点 / 传送点 / BOSS 房间…"
	_template_name_input.custom_minimum_size = Vector2(320, 0)
	tpl_dialog_box.add_child(_template_name_input)
	_new_template_dialog.add_child(tpl_dialog_box)
	_new_template_dialog.confirmed.connect(_on_create_template_confirmed)
	add_child(_new_template_dialog)

	# —— 坐标系统 ——
	_section_header_into(left_box, "坐标系统")
	var map_data := _first_map_data()
	var cs: Dictionary = map_data.get("coordinate_system", {})

	var coord_check := CheckBox.new()
	coord_check.text = "启用"
	coord_check.button_pressed = bool(cs.get("enabled", false))
	coord_check.toggled.connect(_on_coord_enabled)
	left_box.add_child(coord_check)

	_add_coord_row(left_box, "原点", cs.get("origin", [0.0, 0.0]), "origin")
	_add_coord_row(left_box, "步长", cs.get("step", [100.0, 100.0]), "step")

	# 轴方向
	var axis_row := HBoxContainer.new()
	axis_row.add_theme_constant_override("separation", 8)
	_axis_swap_check = CheckBox.new()
	_axis_swap_check.text = "XY 互换"
	_axis_swap_check.tooltip_text = "互换后：游戏 X 沿屏幕纵向、游戏 Y 沿屏幕横向"
	_axis_swap_check.toggled.connect(_on_axis_swap_toggled)
	axis_row.add_child(_axis_swap_check)
	_axis_x_check = CheckBox.new()
	_axis_x_check.text = "X 反向(左)"
	_axis_x_check.tooltip_text = "勾选后 X 轴正方向朝左（默认朝右）"
	_axis_x_check.toggled.connect(_on_axis_toggled.bind("x"))
	axis_row.add_child(_axis_x_check)
	_axis_y_check = CheckBox.new()
	_axis_y_check.text = "Y 反向(上)"
	_axis_y_check.tooltip_text = "勾选后 Y 轴正方向朝上（默认朝下），适配 Y 轴向上的游戏世界"
	_axis_y_check.toggled.connect(_on_axis_toggled.bind("y"))
	axis_row.add_child(_axis_y_check)
	left_box.add_child(axis_row)
	_sync_axis_checks(cs)

	# 标定点列表
	var calib_hint := Label.new()
	calib_hint.text = "标定点（与原点两点定步长）"
	calib_hint.modulate = Color(1, 1, 1, 0.7)
	left_box.add_child(calib_hint)
	_calib_box = VBoxContainer.new()
	_calib_box.add_theme_constant_override("separation", 4)
	left_box.add_child(_calib_box)

	# 标定对话框
	_calib_dialog = AcceptDialog.new()
	_calib_dialog.title = "标定坐标点"
	_calib_dialog.ok_button_text = "标定"
	var calib_dialog_box := VBoxContainer.new()
	var calib_dialog_label := Label.new()
	calib_dialog_label.text = "该点在游戏中的坐标："
	calib_dialog_box.add_child(calib_dialog_label)
	var calib_dialog_row := HBoxContainer.new()
	calib_dialog_row.add_theme_constant_override("separation", 8)
	var gx_label := Label.new()
	gx_label.text = "X"
	calib_dialog_row.add_child(gx_label)
	_calib_gx = SpinBox.new()
	_calib_gx.min_value = -1000000.0
	_calib_gx.max_value = 1000000.0
	_calib_gx.custom_minimum_size = Vector2(110, 0)
	calib_dialog_row.add_child(_calib_gx)
	var gy_label := Label.new()
	gy_label.text = "Y"
	calib_dialog_row.add_child(gy_label)
	_calib_gy = SpinBox.new()
	_calib_gy.min_value = -1000000.0
	_calib_gy.max_value = 1000000.0
	_calib_gy.custom_minimum_size = Vector2(110, 0)
	calib_dialog_row.add_child(_calib_gy)
	calib_dialog_box.add_child(calib_dialog_row)
	_calib_dialog.add_child(calib_dialog_box)
	_calib_dialog.confirmed.connect(_on_calib_confirmed)
	add_child(_calib_dialog)

	left_box.add_child(_hint_label(
		"操作说明\n\n滚轮：缩放\n中键拖拽：平移\n右键拖拽：旋转\n左键：按当前工具操作\nEnter/双击：结束多边形\nDelete：删除选中\nCtrl+S：保存\nCtrl+Z / Ctrl+Shift+Z：撤销 / 重做\nEsc：回到选择工具"))
	ui_layer.add_child(left)


func _build_right_panel() -> void:
	var right := PanelContainer.new()
	right.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	right.offset_top = 56.0
	right.offset_left = -300.0
	right.offset_bottom = -40.0
	var right_scroll := ScrollContainer.new()
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(right_scroll)
	_inspector_box = VBoxContainer.new()
	_inspector_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspector_box.add_theme_constant_override("separation", 6)
	right_scroll.add_child(_inspector_box)
	ui_layer.add_child(right)


func _build_statusbar() -> void:
	# 注意：不能用 PRESET_BOTTOM_WIDE 预设 + 之后设 min_size——
	# 底边锚定控件被 min_size 撑高时会向下生长到窗口外（实测），
	# 必须显式给 offset_top 让它向上展开
	var bottom := PanelContainer.new()
	bottom.anchor_left = 0.0
	bottom.anchor_top = 1.0
	bottom.anchor_right = 1.0
	bottom.anchor_bottom = 1.0
	bottom.offset_left = 0.0
	bottom.offset_right = 0.0
	bottom.offset_top = -32.0
	bottom.offset_bottom = 0.0
	_status_label = Label.new()
	_status_label.text = "M2：模板 / 填色 / 坐标系统（切回主菜单时自动保存）"
	_status_label.modulate = Color(1.0, 1.0, 1.0, 0.85)
	bottom.add_child(_status_label)
	ui_layer.add_child(bottom)


func _section_header_into(box: VBoxContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	box.add_child(label)


func _add_coord_row(box: VBoxContainer, title: String, values: Array, kind: String) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	row.add_child(label)
	for axis in 2:
		var spin := SpinBox.new()
		spin.min_value = 0.0
		spin.max_value = 100000.0
		spin.value = float(values[axis])
		spin.custom_minimum_size = Vector2(70, 0)
		spin.value_changed.connect(_on_coord_value_changed.bind("%s_%d" % [kind, axis]))
		row.add_child(spin)
		_coord_spins["%s_%d" % [kind, axis]] = spin
	box.add_child(row)


func _hint_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.modulate = Color(1.0, 1.0, 1.0, 0.7)
	return label


func _del_button(callback: Callable) -> Button:
	var btn := Button.new()
	btn.text = "删除"
	btn.pressed.connect(callback)
	return btn


func _set_status(text: String) -> void:
	_status_label.text = text


# ---------- 工具切换 ----------

func _on_tool_toggled(on: bool, t: Tool) -> void:
	if on:
		_set_tool(t)


func _set_tool(t: Tool) -> void:
	_cancel_tool_progress()
	active_tool = t
	if t != Tool.PLACE:
		_pending_template = {}
	for i in tool_buttons.size():
		if i != t and tool_buttons[i].button_pressed:
			tool_buttons[i].set_pressed_no_signal(false)
	match t:
		Tool.SELECT:
			_set_status("选择工具：点击组件/区域进行编辑")
		Tool.PLACE:
			_set_status("点击画布放置组件" + ("（来自模板）" if not _pending_template.is_empty() else ""))
		Tool.FILL_RECT:
			_set_status("矩形填色：点两下确定对角，Esc 取消")
		Tool.FILL_POLY:
			_set_status("多边形填色：左键加点，Enter/双击结束，Esc 取消")
		Tool.FILL_BRUSH:
			_set_status("画笔填色：按住左键涂抹")
		Tool.PICKER:
			_set_status("吸管：点击背景图取色")
		Tool.CALIBRATE:
			_set_status("标定：点击地图上一处已知游戏坐标的位置（Esc 退出）")


func _cancel_tool_progress() -> void:
	_rect_has_corner = false
	_poly_points = PackedVector2Array()
	_brush_drawing = false
	_brush_stroke = PackedVector2Array()
	var layer := _region_layer()
	if layer != null:
		layer.clear_preview()


# ---------- 模板 ----------

func _refresh_templates() -> void:
	if _template_box == null:
		return
	for child in _template_box.get_children():
		_template_box.remove_child(child)
		child.queue_free()
	var templates: Array = project_data.get("templates", [])
	if templates.is_empty():
		var empty := Label.new()
		empty.text = "（暂无模板）"
		empty.modulate = Color(1, 1, 1, 0.5)
		_template_box.add_child(empty)
		return
	for i in templates.size():
		var row := HBoxContainer.new()
		var use_btn := Button.new()
		use_btn.text = String(templates[i].get("name", "模板"))
		use_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		use_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		use_btn.pressed.connect(_on_place_template.bind(i))
		row.add_child(use_btn)
		row.add_child(_del_button(_on_del_template.bind(i)))
		_template_box.add_child(row)


func _on_save_as_template() -> void:
	if selected_node == null:
		_set_status("先选中一个组件，再存为模板")
		return
	_template_name_input.text = ""
	_new_template_dialog.popup_centered()


func _on_create_template_confirmed() -> void:
	if selected_node == null:
		return
	var tpl_name := _template_name_input.text.strip_edges()
	if tpl_name == "":
		tpl_name = "模板"
	_begin_mutation("新建模板")
	if not project_data.has("templates"):
		project_data["templates"] = []
	project_data["templates"].append(Store.new_template(selected_node.comp_data, tpl_name))
	_commit_mutation()
	_refresh_templates()
	_set_status("已创建模板：%s" % tpl_name)


func _on_place_template(index: int) -> void:
	var templates: Array = project_data.get("templates", [])
	if index < 0 or index >= templates.size():
		return
	_pending_template = templates[index]
	_set_tool(Tool.PLACE)


func _on_del_template(index: int) -> void:
	var templates: Array = project_data.get("templates", [])
	if index < 0 or index >= templates.size():
		return
	_begin_mutation("删除模板")
	templates.remove_at(index)
	_commit_mutation()
	_refresh_templates()


# ---------- 填色参数 ----------

func _on_fill_color_changed(color: Color) -> void:
	_fill_color = color


func _on_fill_tag_submitted(text: String) -> void:
	_fill_tag = text.strip_edges()
	if _fill_tag == "":
		_fill_tag = "custom"


func _on_tag_preset(preset: String) -> void:
	_fill_tag = preset
	_fill_tag_edit.text = preset


# ---------- 坐标系统 ----------

func _on_coord_enabled(on: bool) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	cs["enabled"] = on
	map_node.coord_overlay.configure(cs, map_node.bg_size)
	if on:
		_set_status("坐标系统已启用：白色网格 = 步长，黄十字 = 原点(0,0)，左下角实时显示鼠标坐标")
	else:
		_set_status("坐标系统已关闭")


func _on_coord_value_changed(value: float, key: String) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	var parts := key.split("_")  # "origin_0" / "step_1"
	var arr: Array = cs.get(parts[0], [0.0, 0.0])
	arr[int(parts[1])] = value
	cs[parts[0]] = arr
	map_node.coord_overlay.configure(cs, map_node.bg_size)


# ---------- 坐标标定 ----------

## 轴方向：返回 (dir_x, dir_y)，1=右/下，-1=左/上
func _axis_dirs(cs: Dictionary) -> Vector2i:
	var ax: Dictionary = cs.get("axis", {"x": 1, "y": 1})
	return Vector2i(int(ax.get("x", 1)), int(ax.get("y", 1)))


## XY 是否互换
func _axis_swapped(cs: Dictionary) -> bool:
	return bool((cs.get("axis", {}) as Dictionary).get("swapped", false))


func _sync_axis_checks(cs: Dictionary) -> void:
	if _axis_x_check == null or _axis_y_check == null:
		return
	var dirs := _axis_dirs(cs)
	_axis_x_check.set_pressed_no_signal(dirs.x < 0)
	_axis_y_check.set_pressed_no_signal(dirs.y < 0)
	_axis_swap_check.set_pressed_no_signal(_axis_swapped(cs))


func _on_axis_swap_toggled(swapped: bool) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	if not cs.has("axis"):
		cs["axis"] = {"x": 1, "y": 1}
	cs["axis"]["swapped"] = swapped
	map_node.coord_overlay.configure(cs, map_node.bg_size)
	if swapped:
		_set_status("XY 已互换：游戏 X 沿屏幕纵向、游戏 Y 沿屏幕横向（建议重新标定一次）")
	else:
		_set_status("XY 已恢复：游戏 X 沿屏幕横向、游戏 Y 沿屏幕纵向")


func _on_axis_toggled(inverted: bool, axis: String) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	if not cs.has("axis"):
		cs["axis"] = {"x": 1, "y": 1}
	cs["axis"][axis] = -1 if inverted else 1
	map_node.coord_overlay.configure(cs, map_node.bg_size)
	var dirs := _axis_dirs(cs)
	_set_status("轴方向：+X 朝%s，+Y 朝%s（原点旁有方向箭头）" %
		["右" if dirs.x > 0 else "左", "下" if dirs.y > 0 else "上"])


func _on_calib_confirmed() -> void:
	_add_calibration_point(_calib_pending_pixel, Vector2(_calib_gx.value, _calib_gy.value))


## 新增标定点：与原点（游戏坐标 0,0）两点计算步长；某轴游戏坐标为 0 时该轴保持原值
func _add_calibration_point(pixel: Vector2, game: Vector2) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	if not cs.has("calibration_points"):
		cs["calibration_points"] = []
	_begin_mutation("添加标定点")
	cs["calibration_points"].append(Store.new_calibration_point(pixel, game))
	_commit_mutation()
	_recalculate_step()
	_refresh_calib_list()


func _on_del_calibration_point(index: int) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	var pts: Array = cs.get("calibration_points", [])
	if index < 0 or index >= pts.size():
		return
	_begin_mutation("删除标定点")
	pts.remove_at(index)
	_commit_mutation()
	if not pts.is_empty():
		_recalculate_step()  # 回退用剩余的最新标定点
	else:
		_refresh_coord_ui(map_node, cs)  # 清空后步长保持最后一次标定值
	_refresh_calib_list()


func _recalculate_step() -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	var pts: Array = cs.get("calibration_points", [])
	if pts.is_empty():
		return
	# 两点定步长：原点像素(游戏坐标 0,0) 与最新标定点；含轴方向
	var p: Dictionary = pts[pts.size() - 1]
	var o: Array = cs.get("origin", [0.0, 0.0])
	var s: Array = cs.get("step", [100.0, 100.0])
	var dirs := _axis_dirs(cs)
	var g := Geo.vec2(p.get("game", [0.0, 0.0]))
	var px := Geo.vec2(p.get("pixel", [0.0, 0.0]))
	var new_step := Vector2(float(s[0]), float(s[1]))
	var swapped := _axis_swapped(cs)
	# XY 互换时：步长 X 由像素纵向差计算，步长 Y 由像素横向差计算
	var dx := px.y - float(o[1]) if swapped else px.x - float(o[0])
	var dy := px.x - float(o[0]) if swapped else px.y - float(o[1])
	if absf(g.x) > 0.0001:
		new_step.x = dirs.x * dx / g.x
	if absf(g.y) > 0.0001:
		new_step.y = dirs.y * dy / g.y
	cs["step"] = [new_step.x, new_step.y]
	_refresh_coord_ui(map_node, cs)
	_set_status("标定完成：步长 = (%0.1f, %0.1f) px/单位" % [new_step.x, new_step.y])


func _refresh_coord_ui(map_node: MapNode, cs: Dictionary) -> void:
	for key: String in _coord_spins:
		var parts := key.split("_")
		var arr: Array = cs.get(parts[0], [0.0, 0.0])
		(_coord_spins[key] as SpinBox).set_value_no_signal(float(arr[int(parts[1])]))
	_sync_axis_checks(cs)
	map_node.coord_overlay.configure(cs, map_node.bg_size)


func _refresh_calib_list() -> void:
	if _calib_box == null:
		return
	for child in _calib_box.get_children():
		_calib_box.remove_child(child)
		child.queue_free()
	var map_node := _first_map_node()
	if map_node == null:
		return
	var pts: Array = map_node.map_data["coordinate_system"].get("calibration_points", [])
	if pts.is_empty():
		var empty := Label.new()
		empty.text = "（无标定点）"
		empty.modulate = Color(1, 1, 1, 0.5)
		_calib_box.add_child(empty)
		return
	for i in pts.size():
		var row := HBoxContainer.new()
		var lbl := Label.new()
		var g := Geo.vec2((pts[i] as Dictionary).get("game", [0.0, 0.0]))
		lbl.text = "P%d 游戏(%0.1f, %0.1f)" % [i + 1, g.x, g.y]
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		row.add_child(_del_button(_on_del_calibration_point.bind(i)))
		_calib_box.add_child(row)


# ---------- 画布交互 ----------

func _unhandled_input(event: InputEvent) -> void:
	if project_data.is_empty():
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_on_canvas_click(get_global_mouse_position(), mb)
			elif active_tool == Tool.FILL_BRUSH and _brush_drawing:
				_commit_brush()
	elif event is InputEventMouseMotion:
		_on_canvas_motion(get_global_mouse_position())
	elif event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.ctrl_pressed and key.keycode == KEY_S:
			_save_now()
		elif key.ctrl_pressed and key.shift_pressed and key.keycode == KEY_Z:
			if history.has_redo():
				history.redo()
		elif key.ctrl_pressed and key.keycode == KEY_Y:
			if history.has_redo():
				history.redo()
		elif key.ctrl_pressed and key.keycode == KEY_Z:
			if history.has_undo():
				history.undo()
		elif key.keycode == KEY_DELETE:
			_delete_selected()
		elif key.keycode == KEY_ESCAPE and active_tool != Tool.SELECT:
			_set_tool(Tool.SELECT)
		elif (key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER) and active_tool == Tool.FILL_POLY:
			_finish_poly()


func _on_canvas_click(world_pos: Vector2, mb: InputEventMouseButton) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var local := map_node.to_local(world_pos)
	match active_tool:
		Tool.PLACE:
			_place_component_from_pending(local)
		Tool.FILL_RECT:
			if not _rect_has_corner:
				_rect_corner = local
				_rect_has_corner = true
			else:
				_finish_rect(local)
		Tool.FILL_POLY:
			_add_poly_point(local)
			if mb.double_click:
				_finish_poly()
		Tool.FILL_BRUSH:
			_brush_drawing = true
			_brush_stroke = PackedVector2Array([local])
			_set_brush_preview(_brush_stroke)
		Tool.PICKER:
			_pick_color(local, map_node)
		Tool.CALIBRATE:
			_calib_pending_pixel = local
			_calib_gx.set_value_no_signal(0.0)
			_calib_gy.set_value_no_signal(0.0)
			_calib_dialog.popup_centered()
		Tool.SELECT:
			_do_select(world_pos, local)


func _on_canvas_motion(world_pos: Vector2) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var local := map_node.to_local(world_pos)
	var layer := map_node.region_layer
	match active_tool:
		Tool.FILL_RECT:
			if _rect_has_corner:
				layer.preview = {
					"kind": "rect", "color": _fill_color.to_html(false),
					"data": {"a": [_rect_corner.x, _rect_corner.y], "b": [local.x, local.y]},
				}
				layer.queue_redraw()
		Tool.FILL_POLY:
			_poly_cursor = local
			_set_poly_preview()
		Tool.FILL_BRUSH:
			if _brush_drawing:
				if _brush_stroke[_brush_stroke.size() - 1].distance_to(local) >= BRUSH_MIN_STEP:
					_brush_stroke.append(local)
					_set_brush_preview(_brush_stroke)


func _update_coord_readout(world_pos: Vector2) -> void:
	var map_node := _first_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
	if not bool(cs.get("enabled", false)):
		return
	var local := map_node.to_local(world_pos)
	var o: Array = cs.get("origin", [0.0, 0.0])
	var s: Array = cs.get("step", [100.0, 100.0])
	if float(s[0]) <= 0.0 or float(s[1]) <= 0.0:
		return
	var dirs := _axis_dirs(cs)
	var d := local - Vector2(float(o[0]), float(o[1]))
	# XY 互换时：游戏 X 取屏幕纵向分量，游戏 Y 取屏幕横向分量
	var dx := d.y if _axis_swapped(cs) else d.x
	var dy := d.x if _axis_swapped(cs) else d.y
	var lx := dirs.x * dx / float(s[0])
	var ly := dirs.y * dy / float(s[1])
	_set_status("坐标：(%0.1f, %0.1f)" % [lx, ly])


# ---------- 各工具动作 ----------

func _place_component_from_pending(local: Vector2) -> void:
	_begin_mutation("添加组件")
	var comp: Dictionary
	if not _pending_template.is_empty():
		comp = Store.component_from_template(_pending_template, local)
	else:
		comp = Store.new_component(local)
	_first_map_data()["components"].append(comp)
	_commit_mutation()
	_set_tool(Tool.SELECT)
	_refresh_all()
	_select_by_id(String(comp["id"]))


func _finish_rect(b: Vector2) -> void:
	_rect_has_corner = false
	var layer := _region_layer()
	if layer != null:
		layer.clear_preview()
	var a := _rect_corner
	if Rect2(a, b - a).abs().get_area() < 4.0:
		return
	_begin_mutation("矩形填色")
	_first_map_data()["regions"].append(Store.new_region("rect",
		{"a": [a.x, a.y], "b": [b.x, b.y]}, _fill_color, _fill_tag))
	_commit_mutation()
	_after_mutation()


func _add_poly_point(local: Vector2) -> void:
	if _poly_points.size() > 0 and _poly_points[_poly_points.size() - 1].distance_to(local) < 2.0:
		return
	_poly_points.append(local)
	_set_poly_preview()


func _set_poly_preview() -> void:
	var layer := _region_layer()
	if layer == null:
		return
	var pts := _poly_points.duplicate()
	if active_tool == Tool.FILL_POLY and _poly_points.size() > 0:
		pts.append(_poly_cursor)
	layer.preview = {"kind": "polygon", "color": _fill_color.to_html(false), "data": {"points": _arr_of_points(pts)}}
	layer.queue_redraw()


func _finish_poly() -> void:
	var layer := _region_layer()
	if layer != null:
		layer.clear_preview()
	if _poly_points.size() < 3:
		_poly_points = PackedVector2Array()
		return
	_begin_mutation("多边形填色")
	_first_map_data()["regions"].append(Store.new_region("polygon",
		{"points": _arr_of_points(_poly_points)}, _fill_color, _fill_tag))
	_commit_mutation()
	_poly_points = PackedVector2Array()
	_after_mutation()


func _set_brush_preview(stroke: PackedVector2Array) -> void:
	var layer := _region_layer()
	if layer == null:
		return
	layer.preview = {"kind": "brush", "color": _fill_color.to_html(false),
		"data": {"points": _arr_of_points(stroke), "width": BRUSH_WIDTH}}
	layer.queue_redraw()


func _commit_brush() -> void:
	_brush_drawing = false
	var layer := _region_layer()
	if layer != null:
		layer.clear_preview()
	if _brush_stroke.size() < 1:
		return
	_begin_mutation("画笔填色")
	_first_map_data()["regions"].append(Store.new_region("brush",
		{"points": _arr_of_points(_brush_stroke), "width": BRUSH_WIDTH}, _fill_color, _fill_tag))
	_commit_mutation()
	_brush_stroke = PackedVector2Array()
	_after_mutation()


func _pick_color(local: Vector2, map_node: MapNode) -> void:
	var c := map_node.sample_pixel(local)
	if c == Color.TRANSPARENT:
		_set_status("取色失败：该位置在背景图外（或未导入背景）")
		return
	_fill_color = c
	_fill_color_btn.color = c
	_set_status("取色成功：%s" % c.to_html(false))


func _do_select(world_pos: Vector2, map_local: Vector2) -> void:
	_clear_selection()
	var comp := _pick_component(world_pos)
	if comp != null:
		comp.selected = true
		selected_node = comp
	else:
		var layer := _region_layer()
		if layer != null:
			var region: Dictionary = layer.region_at(map_local)
			if not region.is_empty():
				selected_region = region
	_rebuild_inspector()


func _arr_of_points(pts: PackedVector2Array) -> Array:
	return Geo.points_to_arr(pts)


# ---------- 选择 ----------

func _clear_selection() -> void:
	if selected_node != null and is_instance_valid(selected_node):
		selected_node.selected = false
	selected_node = null
	selected_region = {}


func _select_by_id(comp_id: String) -> void:
	for map_node in map_nodes:
		for comp_node in map_node.component_nodes:
			if String(comp_node.comp_data["id"]) == comp_id:
				comp_node.selected = true
				selected_node = comp_node
				break
	_rebuild_inspector()


func _pick_component(world_pos: Vector2) -> ComponentNode:
	var threshold := SELECT_THRESHOLD / maxf(camera.zoom.x, 0.0001)
	var best: ComponentNode = null
	var best_dist := threshold
	for map_node in map_nodes:
		for comp_node in map_node.component_nodes:
			var d := comp_node.global_position.distance_to(world_pos)
			if d < best_dist:
				best_dist = d
				best = comp_node
	return best


# ---------- 检查器 ----------

func _rebuild_inspector() -> void:
	for child in _inspector_box.get_children():
		_inspector_box.remove_child(child)
		child.queue_free()

	if selected_node != null and is_instance_valid(selected_node):
		_build_component_inspector()
	elif not selected_region.is_empty():
		_build_region_inspector()
	else:
		_inspector_box.add_child(_hint_label(
			"未选中对象\n\n选择工具下左键点击组件或区域进行编辑；\n先选工具再点画布可放置组件/填色。"))


func _build_component_inspector() -> void:
	var comp: Dictionary = selected_node.comp_data

	var title := Label.new()
	title.text = "组件"
	title.add_theme_font_size_override("font_size", 18)
	_inspector_box.add_child(title)

	var actions := HBoxContainer.new()
	var copy_btn := Button.new()
	copy_btn.text = "复制"
	copy_btn.pressed.connect(_copy_selected)
	actions.add_child(copy_btn)
	actions.add_child(_del_button(_delete_selected))
	_inspector_box.add_child(actions)

	_section_header_into(_inspector_box, "位置")
	var pos: Array = comp.get("position", [0.0, 0.0])
	var pos_row := HBoxContainer.new()
	for axis in 2:
		var spin := SpinBox.new()
		spin.min_value = -100000.0
		spin.max_value = 100000.0
		spin.value = float(pos[axis])
		spin.value_changed.connect(_on_position_changed.bind(axis))
		pos_row.add_child(spin)
	_inspector_box.add_child(pos_row)

	_section_header_into(_inspector_box, "文本")
	var texts: Array = comp.get("texts", [])
	for i in texts.size():
		_inspector_box.add_child(_text_row(comp, i))
	var add_text_btn := Button.new()
	add_text_btn.text = "+ 添加文本"
	add_text_btn.pressed.connect(_add_text)
	_inspector_box.add_child(add_text_btn)

	_section_header_into(_inspector_box, "图标")
	var icons: Array = comp.get("icons", [])
	for i in icons.size():
		_inspector_box.add_child(_icon_row(comp, i))
	var add_icon_btn := Button.new()
	add_icon_btn.text = "+ 添加图标（选图片）"
	add_icon_btn.pressed.connect(_open_file_dialog.bind("icon_add"))
	_inspector_box.add_child(add_icon_btn)

	_section_header_into(_inspector_box, "分隔线")
	var seps: Array = comp.get("separators", [])
	for i in seps.size():
		_inspector_box.add_child(_separator_row(comp, i))
	var add_sep_btn := Button.new()
	add_sep_btn.text = "+ 添加分隔线"
	add_sep_btn.pressed.connect(_add_separator)
	_inspector_box.add_child(add_sep_btn)


func _build_region_inspector() -> void:
	var region: Dictionary = selected_region

	var title := Label.new()
	title.text = "区域（%s）" % String(region.get("kind", "?"))
	title.add_theme_font_size_override("font_size", 18)
	_inspector_box.add_child(title)

	_inspector_box.add_child(_del_button(_delete_selected_region))

	_section_header_into(_inspector_box, "标签")
	var tag_edit := LineEdit.new()
	tag_edit.text = String(region.get("tag", ""))
	tag_edit.text_submitted.connect(_on_region_tag_submitted)
	_inspector_box.add_child(tag_edit)

	_section_header_into(_inspector_box, "颜色")
	var color_btn := ColorPickerButton.new()
	color_btn.color = Color(String(region.get("color", "#808080")))
	color_btn.custom_minimum_size = Vector2(0, 32)
	color_btn.color_changed.connect(_on_region_color_changed)
	_inspector_box.add_child(color_btn)


func _text_row(comp: Dictionary, index: int) -> Control:
	var row := HBoxContainer.new()
	var edit := LineEdit.new()
	edit.text = String(comp["texts"][index].get("content", ""))
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_submitted.connect(_on_text_submitted.bind(comp, index))
	row.add_child(edit)
	row.add_child(_del_button(_on_del_text.bind(comp, index)))
	return row


func _icon_row(comp: Dictionary, index: int) -> Control:
	var row := HBoxContainer.new()
	var item: Dictionary = comp["icons"][index]
	var path_label := Label.new()
	var file_name := String(item.get("path", "")).get_file()
	path_label.text = file_name if file_name != "" else "（未设置）"
	path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(path_label)
	var change_btn := Button.new()
	change_btn.text = "换图"
	change_btn.pressed.connect(_on_change_icon.bind(comp, index))
	row.add_child(change_btn)
	row.add_child(_del_button(_on_del_icon.bind(comp, index)))
	return row


func _separator_row(comp: Dictionary, index: int) -> Control:
	var row := HBoxContainer.new()
	var item: Dictionary = comp["separators"][index]
	var label := Label.new()
	label.text = "分隔线（宽 %.0f）" % float(item.get("width", 2.0))
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	row.add_child(_del_button(_on_del_separator.bind(comp, index)))
	return row


# ---------- 检查器操作：组件 ----------

func _on_text_submitted(new_text: String, comp: Dictionary, index: int) -> void:
	_begin_mutation("修改文本")
	comp["texts"][index]["content"] = new_text
	_commit_mutation()
	_after_mutation()


func _on_del_text(comp: Dictionary, index: int) -> void:
	_begin_mutation("删除文本")
	comp["texts"].remove_at(index)
	_commit_mutation()
	_after_mutation()


func _on_change_icon(comp: Dictionary, index: int) -> void:
	_icon_replace_comp = comp
	_icon_replace_index = index
	_open_file_dialog("icon_replace")


func _on_del_icon(comp: Dictionary, index: int) -> void:
	_begin_mutation("删除图标")
	comp["icons"].remove_at(index)
	_commit_mutation()
	_after_mutation()


func _on_del_separator(comp: Dictionary, index: int) -> void:
	_begin_mutation("删除分隔线")
	comp["separators"].remove_at(index)
	_commit_mutation()
	_after_mutation()


func _add_text() -> void:
	if selected_node == null:
		return
	_begin_mutation("添加文本")
	selected_node.comp_data["texts"].append(Store.new_text_item("新文本"))
	_commit_mutation()
	_after_mutation()


func _add_separator() -> void:
	if selected_node == null:
		return
	_begin_mutation("添加分隔线")
	selected_node.comp_data["separators"].append(Store.new_separator_item())
	_commit_mutation()
	_after_mutation()


func _on_position_changed(value: float, axis: int) -> void:
	# 位置用 SpinBox 实时调整，不进撤销历史（M1 限制，见设计稿风险）
	if selected_node == null or not is_instance_valid(selected_node):
		return
	var pos: Array = selected_node.comp_data["position"]
	pos[axis] = value
	selected_node.position = Geo.vec2(pos)


func _copy_selected() -> void:
	if selected_node == null:
		return
	var src: Dictionary = selected_node.comp_data
	_begin_mutation("复制组件")
	var copy: Dictionary = src.duplicate(true)
	copy["id"] = Store.gen_id("cmp")
	copy["template_id"] = null
	var pos: Array = copy["position"]
	copy["position"] = [float(pos[0]) + 24.0, float(pos[1]) + 24.0]
	_first_map_data()["components"].append(copy)
	_commit_mutation()
	_refresh_all()
	_select_by_id(String(copy["id"]))


func _delete_selected() -> void:
	# Delete 键：优先删组件，其次删区域
	if selected_node != null:
		var target_id := String(selected_node.comp_data["id"])
		_begin_mutation("删除组件")
		var comps: Array = _first_map_data()["components"]
		for i in comps.size():
			if String(comps[i]["id"]) == target_id:
				comps.remove_at(i)
				break
		_commit_mutation()
		_refresh_all()
	elif not selected_region.is_empty():
		_delete_selected_region()


# ---------- 检查器操作：区域 ----------

func _on_region_tag_submitted(text: String) -> void:
	if selected_region.is_empty():
		return
	_begin_mutation("修改区域标签")
	selected_region["tag"] = text.strip_edges()
	_commit_mutation()
	_rebuild_inspector()


func _on_region_color_changed(color: Color) -> void:
	# 颜色拖动实时应用，不进撤销历史
	if selected_region.is_empty():
		return
	selected_region["color"] = color.to_html(false)
	var layer := _region_layer()
	if layer != null:
		layer.queue_redraw()


func _delete_selected_region() -> void:
	if selected_region.is_empty():
		return
	var target_id := String(selected_region["id"])
	_begin_mutation("删除区域")
	var regions: Array = _first_map_data()["regions"]
	for i in regions.size():
		if String(regions[i]["id"]) == target_id:
			regions.remove_at(i)
			break
	_commit_mutation()
	_clear_selection()
	_after_mutation()


# ---------- 撤销 / 重做 ----------

func _begin_mutation(action_name: String) -> void:
	_mutation_name = action_name
	_snapshot_before = project_data.duplicate(true)


func _commit_mutation() -> void:
	history.create_action(_mutation_name)
	history.add_do_method(_apply_snapshot.bind(project_data.duplicate(true)))
	history.add_undo_method(_apply_snapshot.bind(_snapshot_before))
	history.commit_action()
	_snapshot_before = {}
	_mutation_name = ""


func _apply_snapshot(snap: Dictionary) -> void:
	project_data = snap
	Store.save_project(project_id, project_data)
	_refresh_all()


func _after_mutation() -> void:
	if selected_node != null and is_instance_valid(selected_node):
		selected_node.refresh_visual()
	var layer := _region_layer()
	if layer != null:
		layer.queue_redraw()
	_rebuild_inspector()


# ---------- 文件 ----------

func _open_file_dialog(purpose: String) -> void:
	if purpose == "icon_add" and selected_node == null:
		return
	_file_purpose = purpose
	if _file_dialog == null:
		_file_dialog = FileDialog.new()
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_file_dialog.use_native_dialog = true
		_file_dialog.filters = PackedStringArray([
			"*.png ; PNG 图片",
			"*.jpg, *.jpeg ; JPG 图片",
			"*.webp ; WebP 图片",
		])
		_file_dialog.file_selected.connect(_on_file_selected)
		add_child(_file_dialog)
	_file_dialog.popup_file_dialog()


func _on_file_selected(path: String) -> void:
	match _file_purpose:
		"background":
			var rel := Store.import_image(project_id, path)
			if rel == "":
				push_error("背景导入失败：%s" % path)
				return
			var map_data := _first_map_data()
			if map_data.is_empty():
				return
			map_data["background_image"] = rel
			_first_map_node().set_background_image(rel)
		"icon_add":
			if selected_node == null:
				return
			var rel2 := Store.import_image(project_id, path)
			if rel2 == "":
				push_error("图标导入失败：%s" % path)
				return
			_begin_mutation("添加图标")
			selected_node.comp_data["icons"].append(Store.new_icon_item(rel2))
			_commit_mutation()
			_after_mutation()
		"icon_replace":
			var rel3 := Store.import_image(project_id, path)
			if rel3 == "":
				push_error("图标导入失败：%s" % path)
				return
			_begin_mutation("更换图标")
			_icon_replace_comp["icons"][_icon_replace_index]["path"] = rel3
			_commit_mutation()
			_after_mutation()


# ---------- 保存 / 返回 ----------

func _save_now() -> void:
	if project_data.is_empty():
		return
	if Store.save_project(project_id, project_data):
		title_label.text = "%s（已保存）" % String(project_data["meta"].get("name", "项目"))


func _back_to_menu() -> void:
	_save_now()
	get_tree().change_scene_to_file(MAIN_MENU_SCENE)


# ---------- 数据访问 ----------

func _first_map_data() -> Dictionary:
	var dims: Array = project_data.get("dimensions", [])
	if dims.is_empty():
		return {}
	var maps: Array = dims[0].get("maps", [])
	if maps.is_empty():
		return {}
	return maps[0]


func _first_map_node() -> MapNode:
	return map_nodes[0] if not map_nodes.is_empty() else null


func _region_layer() -> RegionLayer:
	var map_node := _first_map_node()
	return map_node.region_layer if map_node != null else null
