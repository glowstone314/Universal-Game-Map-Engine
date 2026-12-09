extends Node2D
## 地图编辑器（M1）：单地图编辑闭环
## 导入背景图 / 视图缩放平移旋转 / 组件增删改复制 / 撤销重做 / 保存加载

const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"
const SELECT_THRESHOLD := 24.0  # 屏幕像素基准，实际按相机缩放换算

var project_id := ""
var project_data := {}
var history := UndoRedo.new()

var camera: CameraController
var dimension_root: Node2D
var map_nodes: Array[MapNode] = []
var selected_node: ComponentNode = null

var ui_layer: CanvasLayer
var title_label: Label
var add_comp_btn: Button
var inspector_box: VBoxContainer

var place_mode := false
var _view_initialized := false
var _mutation_name := ""
var _snapshot_before := {}
var _file_dialog: FileDialog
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
	_rebuild_inspector()


# ---------- UI ----------

func _build_ui() -> void:
	ui_layer = CanvasLayer.new()
	add_child(ui_layer)

	# 顶栏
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

	# 左侧工具栏
	var left := PanelContainer.new()
	left.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	left.offset_top = 56.0
	left.offset_right = 200.0
	left.offset_bottom = -40.0
	var left_box := VBoxContainer.new()
	left_box.add_theme_constant_override("separation", 8)
	left.add_child(left_box)

	var import_btn := Button.new()
	import_btn.text = "导入背景图"
	import_btn.pressed.connect(_open_file_dialog.bind("background"))
	left_box.add_child(import_btn)

	add_comp_btn = Button.new()
	add_comp_btn.text = "添加组件"
	add_comp_btn.toggle_mode = true
	add_comp_btn.pressed.connect(_on_toggle_place)
	left_box.add_child(add_comp_btn)

	left_box.add_child(_hint_label(
		"操作说明\n\n滚轮：缩放\n中键拖拽：平移\n右键拖拽：旋转\n左键：选择组件\nDelete：删除选中\nCtrl+S：保存\nCtrl+Z / Ctrl+Shift+Z：撤销 / 重做\nEsc：取消放置"))
	ui_layer.add_child(left)

	# 右侧检查器
	var right := PanelContainer.new()
	right.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	right.offset_top = 56.0
	right.offset_left = -300.0
	right.offset_bottom = -40.0
	var right_scroll := ScrollContainer.new()
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(right_scroll)
	inspector_box = VBoxContainer.new()
	inspector_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inspector_box.add_theme_constant_override("separation", 6)
	right_scroll.add_child(inspector_box)
	ui_layer.add_child(right)

	# 底部状态条
	var bottom := PanelContainer.new()
	bottom.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.custom_minimum_size = Vector2(0, 32)
	var status := Label.new()
	status.text = "M1：单地图编辑（切回主菜单时自动保存）"
	bottom.add_child(status)
	ui_layer.add_child(bottom)


func _hint_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.modulate = Color(1.0, 1.0, 1.0, 0.7)
	return label


func _section_header(text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	inspector_box.add_child(label)


func _del_button(callback: Callable) -> Button:
	var btn := Button.new()
	btn.text = "删除"
	btn.pressed.connect(callback)
	return btn


func _rebuild_inspector() -> void:
	for child in inspector_box.get_children():
		inspector_box.remove_child(child)
		child.queue_free()

	if selected_node == null or not is_instance_valid(selected_node):
		inspector_box.add_child(_hint_label(
			"未选中组件\n\n左键点击画布上的组件进行编辑；\n先点「添加组件」再点画布可放置新组件。"))
		return

	var comp: Dictionary = selected_node.comp_data

	var title := Label.new()
	title.text = "组件"
	title.add_theme_font_size_override("font_size", 18)
	inspector_box.add_child(title)

	var actions := HBoxContainer.new()
	var copy_btn := Button.new()
	copy_btn.text = "复制"
	copy_btn.pressed.connect(_copy_selected)
	actions.add_child(copy_btn)
	actions.add_child(_del_button(_delete_selected))
	inspector_box.add_child(actions)

	# 位置
	_section_header("位置")
	var pos: Array = comp.get("position", [0.0, 0.0])
	var pos_row := HBoxContainer.new()
	for axis in 2:
		var spin := SpinBox.new()
		spin.min_value = -100000.0
		spin.max_value = 100000.0
		spin.value = float(pos[axis])
		spin.value_changed.connect(_on_position_changed.bind(axis))
		pos_row.add_child(spin)
	inspector_box.add_child(pos_row)

	# 文本
	_section_header("文本")
	var texts: Array = comp.get("texts", [])
	for i in texts.size():
		inspector_box.add_child(_text_row(comp, i))
	var add_text_btn := Button.new()
	add_text_btn.text = "+ 添加文本"
	add_text_btn.pressed.connect(_add_text)
	inspector_box.add_child(add_text_btn)

	# 图标
	_section_header("图标")
	var icons: Array = comp.get("icons", [])
	for i in icons.size():
		inspector_box.add_child(_icon_row(comp, i))
	var add_icon_btn := Button.new()
	add_icon_btn.text = "+ 添加图标（选图片）"
	add_icon_btn.pressed.connect(_open_file_dialog.bind("icon_add"))
	inspector_box.add_child(add_icon_btn)

	# 分隔线
	_section_header("分隔线")
	var seps: Array = comp.get("separators", [])
	for i in seps.size():
		inspector_box.add_child(_separator_row(comp, i))
	var add_sep_btn := Button.new()
	add_sep_btn.text = "+ 添加分隔线"
	add_sep_btn.pressed.connect(_add_separator)
	inspector_box.add_child(add_sep_btn)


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


# ---------- 检查器操作 ----------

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
	selected_node.position = ComponentNode.vec2(pos)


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
	if selected_node == null:
		return
	var target_id := String(selected_node.comp_data["id"])
	_begin_mutation("删除组件")
	var comps: Array = _first_map_data()["components"]
	for i in comps.size():
		if String(comps[i]["id"]) == target_id:
			comps.remove_at(i)
			break
	_commit_mutation()
	_refresh_all()


# ---------- 选择 ----------

func _clear_selection() -> void:
	if selected_node != null and is_instance_valid(selected_node):
		selected_node.selected = false
	selected_node = null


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


# ---------- 画布交互 ----------

func _unhandled_input(event: InputEvent) -> void:
	if project_data.is_empty():
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_on_canvas_click(get_global_mouse_position())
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
		elif key.keycode == KEY_ESCAPE and place_mode:
			add_comp_btn.button_pressed = false
			place_mode = false
			_update_place_hint()


func _on_canvas_click(world_pos: Vector2) -> void:
	if place_mode:
		add_comp_btn.button_pressed = false
		place_mode = false
		_update_place_hint()
		var map_node := _first_map_node()
		if map_node == null:
			return
		var local := map_node.to_local(world_pos)
		_begin_mutation("添加组件")
		var comp := Store.new_component(local)
		_first_map_data()["components"].append(comp)
		_commit_mutation()
		_refresh_all()
		_select_by_id(String(comp["id"]))
		return

	var picked := _pick_component(world_pos)
	_clear_selection()
	if picked != null:
		picked.selected = true
		selected_node = picked
	_rebuild_inspector()


func _on_toggle_place() -> void:
	place_mode = add_comp_btn.button_pressed
	_update_place_hint()


func _update_place_hint() -> void:
	add_comp_btn.text = "点击画布放置…(Esc 取消)" if place_mode else "添加组件"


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
