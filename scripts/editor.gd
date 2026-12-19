extends Node2D
## 地图编辑器（M3）：多维度/多地图 + 跳转组件
##
## 当前地图模型：所有编辑操作（组件/区域/填色/标定）作用于"当前地图"；
## 点击某地图的背景/组件/区域会聚焦该地图（z_index 置顶并切换当前）。
## 跳转组件：组件可配置目标 维度/地图/游戏坐标，检查器里可一键前往。

const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"
const SELECT_THRESHOLD := 24.0  # 屏幕像素基准，实际按相机缩放换算
const BRUSH_WIDTH := 24.0
const BRUSH_MIN_STEP := 4.0     # 画笔采点最小间距（地图本地像素）
const FOCUSED_Z := 10

enum Tool { SELECT, PLACE, FILL_RECT, FILL_POLY, FILL_BRUSH, PICKER, CALIBRATE }

var project_id := ""
var project_data := {}

## 快照式历史：_history[0.._history_index] 为已应用状态；
## 提交只入栈（不触发重建），撤销/重做才应用快照并重建。
## 不用 UndoRedo 类：其 commit_action 会立刻执行 do 方法，导致每次提交都整场重建。
var _history: Array[Dictionary] = []
var _history_index := -1

var current_dim_index := 0
var current_map_id := ""

var camera: CameraController
var dimension_root: Node2D
var map_nodes: Array[MapNode] = []  # 当前维度的全部地图
var selected_node: ComponentNode = null
var selected_region: Dictionary = {}  # 指向 regions 数组元素的引用
var _selected_region_map: MapNode = null  # 选中区域所属地图（区域可能在非当前地图上）
var _selected_ref_id := ""  # 选中的参考图 id（参考图在当前地图上）

# 悬停反馈：放大 1.25 倍 + 注释卡片
const HOVER_SCALE := 1.25
var _hovered_comp: ComponentNode = null
var hover_pick_enabled := true  # 测试口：false 时 _process 不做悬停拾取
var _tip_card: PanelContainer
var _tip_box: VBoxContainer
var _tip_icon_items: Array = []
var _tip_icon_index := -1

# 项目图标库：从文件导入的图标自动入库；添加图标时先从库选择
var _export_dialog: FilePicker
var _icon_lib_dialog: AcceptDialog
var _icon_lib_grid: GridContainer
var _icon_lib_size := 64.0  # 缩略图显示尺寸（滑块可调）

# 底部面板：可折叠；编辑模式划分为多个矩形区域（横向排列、可拖拽调宽）
var _bottom_panel: PanelContainer
var _bottom_header: HBoxContainer
var _bottom_collapse_btn: Button
var _bottom_add_text_region_btn: Button
var _bottom_add_legend_btn: Button
var _bottom_regions_box: HBoxContainer
var _bottom_collapsed := false
var _bottom_sel_id := ""          # 编辑模式下选中的区域 id
var _bottom_drag_idx := -1        # 分隔条下标（区域 i 与 i+1 之间）
var _bottom_drag_x := 0.0
var _bottom_drag_pair := Vector2.ZERO  # 拖拽开始时两侧区域的 ratio
var _legend_list_active := false  # 预览下图例点击后的组件列表（右面板）
var _legend_list_map_id := ""
var _legend_list_icon := ""
var _legend_drag := {}  # 编辑模式图例条目拖拽排序 {owner, index, start, moved, flow}
var _legend_icon_cache := {}  # path -> ImageTexture（图例显示盒预缩放缓存）
var _bottom_h := 190.0  # 底部面板高度（上缘拖拽条可调，120~500，持久化）
var _left_collapsed := false  # 左右面板收起（把手展开，状态持久化）
var _right_collapsed := false
var _bottom_resize_handle: Control
var _left_toggle_btn: Button
var _right_toggle_btn: Button
var _main_panel: Control  # 大面板容器：左右下三部分挂它之下，中上区域透出地图
var _left_occupy_corner := false  # 左面板是否向下占用左下角（默认由底部面板占用）
var _right_occupy_corner := false
var _left_collapsed_before := false  # 进入预览前左面板的收起状态（退出恢复）
var _preview_right_was_collapsed := false  # 图例点击前右面板收起状态
const BOTTOM_H := 190.0
const BOTTOM_H_COLLAPSED := 30.0
const BOTTOM_H_MIN := 120.0
const BOTTOM_H_MAX := 520.0
const BOTTOM_REGION_MIN_RATIO := 0.08
var _icon_lib_target := ""  # 添加目标："comp"（组件图标）/ "tip"（注释图标）/ "tpl"（模板图标）

# 面板宽度拖拽
var comp_scale_with_view := true  # 组件是否随视角缩放（全局设置）
const PANEL_LEFT_MIN := 170.0
const PANEL_LEFT_MAX := 500.0
const PANEL_RIGHT_MIN := 200.0
const PANEL_RIGHT_MAX := 560.0
var _panel_left_width := 230.0
var _panel_right_width := 300.0
var _panel_drag_side := ""  # "left" / "right" / ""
var _panel_drag_offset := 0.0  # 按下时鼠标与面板内缘的水平距离
var _left_handle: Control
var _right_handle: Control

# 方向键移动（Shift=10px；1 秒无操作合并为一条撤销记录）
var _nudge_pending := false
var _nudge_idle := 0.0

# 模板编辑模式：检查器直接编辑模板数据，可同步到所有使用该模板的组件
var _editing_template_id := ""

# 组件拖动状态
var _dragging_comp := false
var _drag_moved := false
var _drag_start_world := Vector2.ZERO

# 区域几何编辑状态
var _drag_region := false
var _drag_region_index := -1  # rect: 0=a 1=b；polygon: 顶点下标
var _drag_region_kind := ""
var _drag_region_moved := false

# 坐标手柄拖拽（原点/标定点，实时调参不进历史）
var _drag_origin := false
var _drag_calib := false
var _drag_calib_index := -1
var _calib_edit_index := -1  # >=0 表示标定对话框处于编辑模式
var _calib_btn: Button
var _ref_box: VBoxContainer  # 参考图列表容器

# 工具状态
var active_tool: Tool = Tool.SELECT
var tool_buttons: Array[Button] = []
var _pending_template := {}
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
var _left_panel: PanelContainer
var _right_panel: PanelContainer
var _mode_btn: Button
var preview_mode := false  # M4：预览模式（看图 + 跳转导航，隐藏编辑面板）

# UI 字体缩放（设置界面可调，跨项目持久化）
var ui_font_scale := 1.0
var _ui_root: Control
var _ui_theme: Theme
var _settings_dialog: AcceptDialog
var _settings_slider: HSlider
var _settings_value_label: Label
var _template_box: VBoxContainer
var _template_name_input: LineEdit
var _new_template_dialog: AcceptDialog
var _fill_color_btn: ColorPickerButton
var _fill_tag_edit: LineEdit
var _calib_box: VBoxContainer
var _calib_dialog: AcceptDialog
var _calib_gx: SpinBox
var _calib_gy: SpinBox
var _calib_px: SpinBox
var _calib_py: SpinBox
var _calib_pending_pixel := Vector2.ZERO
var _coord_spins := {}  # "origin_0"/"origin_1"/... → SpinBox（原点像素，视觉锚点）
var _axis_swap_check: CheckBox
var _file_dialog: FilePicker

# 维度/地图管理 UI
var _dim_option: OptionButton
var _map_option: OptionButton
var _map_pos_x: SpinBox
var _map_pos_y: SpinBox
var _map_rot: SpinBox
var _map_scale: SpinBox
var _dim_bg_color_btn: ColorPickerButton
var _dim_bg_node: Polygon2D  # 当前维度大背景色块（颜色实时更新）
var _delete_map_dialog: ConfirmationDialog
var _delete_dim_dialog: ConfirmationDialog
var _rename_dialog: AcceptDialog
var _rename_input: LineEdit
var _rename_kind := ""  # "map" / "dimension"
var _delete_map_id := ""
var _delete_dim_id := ""

# 跳转编辑 UI
var _jump_dim_ids: Array = []
var _jump_map_ids: Array = []

var _view_initialized := false
var _file_purpose := ""  # "dim_background" / "icon_add" / "icon_replace" / "tip_icon_add" / "tip_icon_replace"
var _icon_replace_items: Array = []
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
	_rebind_legacy_templates()  # 旧实例按元素 id 指纹自动回绑来源模板（静默数据规范化）
	current_map_id = ""
	_history = [project_data.duplicate(true)]
	_history_index = 0
	ui_font_scale = Store.get_ui_font_scale()
	comp_scale_with_view = bool(Store.get_editor_setting("comp_scale_with_view", true))
	_panel_left_width = clampf(float(Store.get_editor_setting("ui_left_width", 230.0)), PANEL_LEFT_MIN, PANEL_LEFT_MAX)
	_panel_right_width = clampf(float(Store.get_editor_setting("ui_right_width", 300.0)), PANEL_RIGHT_MIN, PANEL_RIGHT_MAX)
	_bottom_h = clampf(float(Store.get_editor_setting("bottom_panel_h", 190.0)), BOTTOM_H_MIN, BOTTOM_H_MAX)
	_left_collapsed = bool(Store.get_editor_setting("ui_left_collapsed", false))
	_right_collapsed = bool(Store.get_editor_setting("ui_right_collapsed", false))
	_build_world()
	_build_ui()
	_refresh_all()


func _exit_tree() -> void:
	# 离开场景前自动落盘，保证"关了再开能接着干"
	if not project_data.is_empty():
		Store.save_project(project_id, project_data)


func _process(delta: float) -> void:
	# 坐标读数每帧轮询，不依赖鼠标事件路由（UI 上方也能持续刷新）
	_update_coord_readout(get_global_mouse_position())
	# 相机滚轮屏蔽：鼠标悬停在面板上时，滚轮不再缩放视角
	camera.ui_hover_active = _mouse_over_ui()
	# 兜底：拖拽中鼠标在 UI 上松开，release 事件被 Control 消费时在这里收尾
	if ( _dragging_comp or _drag_region ) and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_comp_drag_end()
		_region_drag_end()
	if ( _drag_origin or _drag_calib ) and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_coord_drag_end()
	if _panel_drag_side != "" and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_panel_drag_end()
	if _bottom_drag_idx >= 0 and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_bottom_drag_idx = -1  # 分隔条拖拽 release 丢失的兜底
		Store.save_project(project_id, project_data)
	if _bottom_drag_idx == -2 and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_bottom_drag_idx = -1  # 底部高度拖拽 release 丢失的兜底
		Store.set_editor_setting("bottom_panel_h", _bottom_h)
	# 方向键移动：1 秒无按键则把整段移动合并为一条撤销记录
	if _nudge_pending:
		_nudge_idle += delta
		if _nudge_idle >= 1.0:
			_nudge_commit()
	# 悬停反馈：命中最近的组件 → 目标倍率 1.25 + 注释卡片
	# hover_pick_enabled=false 时不接管悬停状态（测试/外部直接控制 _hovered_comp 与 hover_target）
	if hover_pick_enabled and not project_data.is_empty() and not _dragging_comp and not _drag_region \
			and not _mouse_over_ui():
		var mouse_pos := get_global_mouse_position()
		# 拾取缓存：鼠标未动且缩放未变时结果不变，跳过全组件扫描
		if mouse_pos != _pick_cache_pos or camera.zoom.x != _pick_cache_zoom:
			_pick_cache_pos = mouse_pos
			_pick_cache_zoom = camera.zoom.x
			_pick_cache_result = _pick_component(mouse_pos)
		var hov: ComponentNode = _pick_cache_result
		if hov != _hovered_comp:
			_hovered_comp = hov
			_rebuild_tip_card()
		for map_node in map_nodes:
			for cn in map_node.component_nodes:
				cn.hover_target = HOVER_SCALE if cn == _hovered_comp else 1.0
	elif hover_pick_enabled and _hovered_comp != null:
		# 鼠标移到 UI 面板上（或进入拖拽）：清除悬停放大与注释卡片。
		# 仅在编辑器接管悬停（hover_pick_enabled）时生效——false 是测试口，
		# 测试直接驱动 hover_target，编辑器不得覆写
		_hovered_comp = null
		_rebuild_tip_card()
		for map_node in map_nodes:
			for cn in map_node.component_nodes:
				cn.hover_target = 1.0
	# 注释卡片跟随鼠标，越界翻转
	if _tip_card != null and _tip_card.visible:
		var vp := _ui_root.get_global_rect().size
		var m := get_viewport().get_mouse_position()
		var pos := m + Vector2(18.0, 18.0)
		var card_size := _tip_card.size
		if pos.x + card_size.x > vp.x:
			pos.x = m.x - card_size.x - 12.0
		if pos.y + card_size.y > vp.y:
			pos.y = m.y - card_size.y - 12.0
		_tip_card.position = Vector2(maxf(pos.x, 4.0), maxf(pos.y, 4.0))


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
	if dims.is_empty():
		return
	if current_dim_index < 0 or current_dim_index >= dims.size():
		current_dim_index = 0
	var dim: Dictionary = dims[current_dim_index]

	# 维度大背景：底色 + 可选背景图
	var bg_info: Dictionary = dim.get("background", {})
	var dim_bg := Polygon2D.new()
	var s := 10000.0
	dim_bg.polygon = PackedVector2Array([
		Vector2(-s, -s), Vector2(s, -s), Vector2(s, s), Vector2(-s, s),
	])
	dim_bg.color = Color(String(bg_info.get("color", "#1c1c26")))
	_dim_bg_node = dim_bg
	dimension_root.add_child(dim_bg)
	var dim_img := String(bg_info.get("image", ""))
	if dim_img != "":
		var dim_sprite := Sprite2D.new()
		dim_sprite.centered = false
		dim_sprite.texture = Store.load_texture_from_project(project_id, dim_img)
		dimension_root.add_child(dim_sprite)

	for map_data: Dictionary in dim.get("maps", []):
		var node := MapNode.new()
		dimension_root.add_child(node)
		node.setup(map_data, project_id)
		node.rebuild_components()
		node.rebuild_reference_images()
		for cn: ComponentNode in node.component_nodes:
			cn.view_camera = camera  # 视图旋转补偿：组件保持屏幕竖直
			cn.scale_with_view = comp_scale_with_view
		map_nodes.append(node)

	_apply_map_z()
	if not _view_initialized and not map_nodes.is_empty():
		camera.global_position = map_nodes[0].content_center_world()  # 对准实际内容（参考图/组件）
		_view_initialized = true
	var map_node := _current_map_node()
	if map_node != null:
		var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
		if _coord_spins.size() > 0:
			_refresh_coord_ui(map_node, cs)
		_refresh_calib_list()
	_refresh_ref_list()
	_sync_map_ui()
	_rebuild_bottom_panel()
	_layout_bottom_panel()
	_rebuild_inspector()
	_refresh_templates()


func _apply_map_z() -> void:
	for node in map_nodes:
		node.z_index = FOCUSED_Z if node.map_id() == current_map_id else 0


## 聚焦地图：置顶 + 切换当前 + 同步左侧 UI（不重建场景）
func _focus_map(map_id: String) -> void:
	if map_id == "":
		return
	var changed := map_id != current_map_id
	current_map_id = map_id
	_apply_map_z()
	_sync_map_ui()
	var map_node := _current_map_node()
	if map_node != null:
		_refresh_coord_ui(map_node, map_node.map_data.get("coordinate_system", {}))
		_refresh_calib_list()
	_refresh_ref_list()  # 背景图层列表随当前地图切换（此前漏刷，显示的还是上一张地图的）
	if changed:
		_set_status("当前地图：%s" % _current_map_data().get("name", ""))


# ---------- UI ----------

## 显式字号按缩放换算；不显式指定字号的控件走主题 default_font_size
func _fs(size: float) -> int:
	return int(round(size * ui_font_scale))


func _build_ui() -> void:
	ui_layer = CanvasLayer.new()
	add_child(ui_layer)
	_ui_root = Control.new()
	_ui_root.name = "UIRoot"
	_ui_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 不挡画布鼠标，子面板各自接收
	_ui_theme = Theme.new()
	_ui_theme.default_font_size = _fs(16)
	_ui_root.theme = _ui_theme
	ui_layer.add_child(_ui_root)
	# 大面板容器：左/右/下三部分挂它之下，合成一块覆盖地图画面的面板；
	# 自身 IGNORE 且无背景，中上区域空白——直接显示和操作下方地图
	_main_panel = Control.new()
	_main_panel.name = "MainPanel"
	_main_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_main_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui_root.add_child(_main_panel)
	_build_dialogs()
	_build_other_dialogs()
	_build_ui_panels()
	_build_tip_card()


## 全部弹窗（只建一次，不随面板重建；主题引用 _ui_theme，缩放即时生效）
func _build_dialogs() -> void:
	# 设置对话框
	_settings_dialog = AcceptDialog.new()
	_settings_dialog.title = "设置"
	_settings_dialog.ok_button_text = "应用"
	var settings_box := VBoxContainer.new()
	settings_box.add_theme_constant_override("separation", 10)
	settings_box.theme = _ui_theme
	var scale_label := Label.new()
	scale_label.text = "界面字体缩放（0.5 ~ 3.0）"
	settings_box.add_child(scale_label)
	var scale_row := HBoxContainer.new()
	scale_row.add_theme_constant_override("separation", 10)
	_settings_slider = HSlider.new()
	_settings_slider.min_value = 0.5
	_settings_slider.max_value = 3.0
	_settings_slider.step = 0.05
	_settings_slider.value = ui_font_scale
	_settings_slider.custom_minimum_size = Vector2(280, 0)
	_settings_slider.value_changed.connect(_on_settings_slider_changed)
	scale_row.add_child(_settings_slider)
	_settings_value_label = Label.new()
	_settings_value_label.text = "%.2fx" % ui_font_scale
	_settings_value_label.custom_minimum_size = Vector2(64, 0)
	scale_row.add_child(_settings_value_label)
	settings_box.add_child(scale_row)
	var scale_view_check := CheckBox.new()
	scale_view_check.text = "组件随视角缩放（关闭后组件保持屏幕大小恒定）"
	scale_view_check.button_pressed = comp_scale_with_view
	scale_view_check.toggled.connect(_on_comp_scale_view_toggled)
	settings_box.add_child(scale_view_check)
	var note := Label.new()
	note.text = "改动立即生效并保存（跨项目共享）；字体缩放需点「应用」"
	note.modulate = Color(1, 1, 1, 0.6)
	settings_box.add_child(note)
	_settings_dialog.add_child(settings_box)
	_settings_dialog.confirmed.connect(_on_settings_apply)
	add_child(_settings_dialog)

	# 导出项目对话框（另存为）
	_export_dialog = FilePicker.new()  # 自绘 SAVE 对话框：拼音排序 + 不被埋
	_export_dialog.dialog_title = "导出项目"
	_export_dialog.set_filters(PackedStringArray(["*.gmproj ; 项目包"]))
	_export_dialog.file_selected.connect(_on_export_path_selected)
	add_child(_export_dialog)

	# 图标库选择对话框
	_icon_lib_dialog = AcceptDialog.new()
	_icon_lib_dialog.title = "图标库"
	_icon_lib_dialog.ok_button_text = "关闭"
	var lib_box := VBoxContainer.new()
	lib_box.add_theme_constant_override("separation", 8)
	lib_box.theme = _ui_theme
	var size_row := HBoxContainer.new()
	size_row.add_theme_constant_override("separation", 8)
	var size_label := Label.new()
	size_label.text = "图标大小"
	size_row.add_child(size_label)
	var size_slider := HSlider.new()
	size_slider.min_value = 32.0
	size_slider.max_value = 160.0
	size_slider.step = 8.0
	size_slider.value = _icon_lib_size
	size_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_slider.custom_minimum_size = Vector2(220, 0)
	size_slider.value_changed.connect(_on_icon_lib_size_changed)
	size_row.add_child(size_slider)
	lib_box.add_child(size_row)
	var lib_scroll := ScrollContainer.new()
	lib_scroll.custom_minimum_size = Vector2(420, 300)
	lib_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lib_box.add_child(lib_scroll)
	_icon_lib_grid = GridContainer.new()
	_icon_lib_grid.add_theme_constant_override("h_separation", 8)
	_icon_lib_grid.add_theme_constant_override("v_separation", 8)
	lib_scroll.add_child(_icon_lib_grid)
	var lib_file_row := HBoxContainer.new()
	var lib_file_btn := Button.new()
	lib_file_btn.text = "从文件添加到图标库"
	lib_file_btn.pressed.connect(_open_file_dialog.bind("lib_add"))
	lib_file_row.add_child(lib_file_btn)
	var lib_hint := Label.new()
	lib_hint.text = "左键点图标 = 使用，右键 = 删除（不影响已使用的图标）"
	lib_hint.modulate = Color(1, 1, 1, 0.6)
	lib_file_row.add_child(lib_hint)
	lib_box.add_child(lib_file_row)
	_icon_lib_dialog.add_child(lib_box)
	add_child(_icon_lib_dialog)


func _build_topbar() -> void:
	var top := PanelContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size = Vector2(0, 48)
	var top_box := HBoxContainer.new()
	top_box.add_theme_constant_override("separation", 12)
	top.add_child(top_box)
	title_label = Label.new()
	title_label.text = String(project_data["meta"].get("name", "项目"))
	title_label.add_theme_font_size_override("font_size", _fs(18))
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_box.add_child(title_label)
	_mode_btn = Button.new()
	_mode_btn.text = "预览"
	_mode_btn.toggle_mode = true
	_mode_btn.tooltip_text = "预览模式：看图 + 点击跳转标记导航（Esc 返回编辑）"
	_mode_btn.toggled.connect(_on_mode_toggled)
	top_box.add_child(_mode_btn)
	var save_btn := Button.new()
	save_btn.text = "保存 (Ctrl+S)"
	save_btn.pressed.connect(_save_now)
	top_box.add_child(save_btn)
	var export_btn := Button.new()
	export_btn.text = "导出项目"
	export_btn.tooltip_text = "把当前项目（含图片资产）打包为 .gmproj 文件，可分享或在其他电脑导入"
	export_btn.pressed.connect(_on_export_project)
	top_box.add_child(export_btn)
	var settings_btn := Button.new()
	settings_btn.text = "设置"
	settings_btn.pressed.connect(func() -> void:
		_settings_slider.set_value_no_signal(ui_font_scale)
		_settings_value_label.text = "%.2fx" % ui_font_scale
		_settings_dialog.popup_centered())
	top_box.add_child(settings_btn)
	var back_btn := Button.new()
	back_btn.text = "回主菜单"
	back_btn.pressed.connect(_back_to_menu)
	top_box.add_child(back_btn)
	_ui_root.add_child(top)


func _on_settings_slider_changed(value: float) -> void:
	_settings_value_label.text = "%.2fx" % value


# ---------- 项目图标库 ----------

func _open_icon_lib(target: String) -> void:
	_icon_lib_target = target
	_refresh_icon_lib()
	_icon_lib_dialog.popup_centered()


func _refresh_icon_lib() -> void:
	for c in _icon_lib_grid.get_children():
		_icon_lib_grid.remove_child(c)
		c.queue_free()
	var lib: Array = project_data.get("icon_library", [])
	if lib.is_empty():
		var empty := Label.new()
		empty.text = "图标库为空：从文件添加图标后会自动入库"
		empty.modulate = Color(1, 1, 1, 0.6)
		_icon_lib_grid.add_child(empty)
		return
	# 列数按对话框宽度铺满一行
	var scroll := _icon_lib_grid.get_parent() as ScrollContainer
	var avail: float = maxf(scroll.custom_minimum_size.x, 320.0) - 12.0
	var cell: float = _icon_lib_size + 8.0
	var cols: int = clampi(int(avail / cell), 1, 64)
	_icon_lib_grid.columns = cols
	for i in lib.size():
		var item: Dictionary = lib[i]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(_icon_lib_size, _icon_lib_size)
		btn.tooltip_text = "%s\n左键 = 使用　右键 = 删除" % String(item.get("name", ""))
		btn.focus_mode = Control.FOCUS_NONE
		# 中灰格子背景：深色图标也能看清
		var cell_sb := StyleBoxFlat.new()
		cell_sb.bg_color = Color(0.55, 0.55, 0.55)
		btn.add_theme_stylebox_override("normal", cell_sb)
		var cell_sb_hover := cell_sb.duplicate()
		cell_sb_hover.bg_color = Color(0.64, 0.64, 0.64)
		btn.add_theme_stylebox_override("hover", cell_sb_hover)
		btn.add_theme_stylebox_override("pressed", cell_sb.duplicate())
		var tr := TextureRect.new()
		tr.texture = Store.load_texture_from_project(project_id, String(item.get("path", "")))
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tr.offset_left = 4.0
		tr.offset_top = 4.0
		tr.offset_right = -4.0
		tr.offset_bottom = -4.0
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(tr)
		btn.gui_input.connect(_on_icon_lib_cell_input.bind(i))
		_icon_lib_grid.add_child(btn)


## 图标格输入：左键使用，右键删除
func _on_icon_lib_cell_input(event: InputEvent, index: int) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_on_icon_lib_pick(index)
		elif (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
			_on_icon_lib_delete(index)


## 缩略图大小滑块
func _on_icon_lib_size_changed(value: float) -> void:
	_icon_lib_size = value
	_refresh_icon_lib()


func _on_icon_lib_pick(index: int) -> void:
	var lib: Array = project_data.get("icon_library", [])
	if index < 0 or index >= lib.size():
		return
	var rel: String = String((lib[index] as Dictionary).get("path", ""))
	if rel == "":
		return
	match _icon_lib_target:
		"comp":
			if selected_node == null:
				_set_status("先选中一个组件再添加图标")
				return
			_begin_mutation("添加图标")
			selected_node.comp_data["icons"].append(Store.new_icon_item(rel))
			_commit_mutation()
			_after_mutation()
		"tip":
			if selected_node == null:
				return
			_begin_mutation("添加注释图标")
			var el := Store.new_tip_element("icon")
			el["path"] = rel
			_ensure_tooltip(selected_node.comp_data)["elements"].append(el)
			_commit_mutation()
			_after_mutation()
			_refresh_hover_card()
		"tpl":
			var tpl := _template_by_id(_editing_template_id)
			if tpl.is_empty():
				return
			_begin_mutation("模板添加图标")
			tpl["icons"].append(Store.new_icon_item(rel))
			_commit_mutation()
			_after_mutation()
		"region":
			var region_r := _bottom_region_by_id(_bottom_sel_id)
			if region_r.is_empty():
				_set_status("先在底部面板选中一个图文区域")
				return
			_begin_mutation("添加区域图片")
			(region_r["items"] as Array).append({"type": "image", "path": rel,
				"scale": 1.0, "row": _bottom_next_row(region_r)})
			_commit_mutation()
			_after_mutation()
		"legend_item":
			var owner_id := _legend_owner_map_id(_bottom_region_by_id(_bottom_sel_id))
			var map_data_l := _find_map_data_by_id(owner_id)
			if map_data_l.is_empty():
				return
			if not map_data_l.has("legend"):
				map_data_l["legend"] = Store.new_legend_data()
			_begin_mutation("添加图例条目")
			((map_data_l["legend"] as Dictionary)["items"] as Array).append(
				Store.new_legend_item(rel, ""))
			_commit_mutation()
			_after_mutation()
	_icon_lib_dialog.hide()


func _on_icon_lib_delete(index: int) -> void:
	var lib: Array = project_data.get("icon_library", [])
	if index < 0 or index >= lib.size():
		return
	_begin_mutation("图标库移除条目")
	lib.remove_at(index)
	_commit_mutation()
	_refresh_icon_lib()


## 组件随视角缩放开关：立即生效并持久化（跨项目共享）
func _on_comp_scale_view_toggled(on: bool) -> void:
	comp_scale_with_view = on
	Store.set_editor_setting("comp_scale_with_view", on)
	for map_node in map_nodes:
		for cn in map_node.component_nodes:
			cn.scale_with_view = on
	_set_status("组件%s随视角缩放" % ("开始" if on else "停止"))


func _on_settings_apply() -> void:
	_apply_font_scale(_settings_slider.value)


func _apply_font_scale(v: float) -> void:
	ui_font_scale = clampf(v, 0.5, 3.0)
	Store.set_ui_font_scale(ui_font_scale)
	_ui_theme.default_font_size = _fs(16)
	_rebuild_ui()


## 字体缩放变更后重建全部面板并回填数据
func _rebuild_ui() -> void:
	for child in _ui_root.get_children():
		_ui_root.remove_child(child)
		child.queue_free()
	# _main_panel 是 _ui_root 的子节点，随清理一起释放——重建容器再挂新面板
	_main_panel = Control.new()
	_main_panel.name = "MainPanel"
	_main_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_main_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui_root.add_child(_main_panel)
	_build_ui_panels()
	_build_tip_card()
	_sync_map_ui()
	var map_node := _current_map_node()
	if map_node != null:
		_refresh_coord_ui(map_node, map_node.map_data.get("coordinate_system", {}))
	_refresh_calib_list()
	_refresh_ref_list()
	_refresh_templates()
	_rebuild_inspector()
	_left_panel.visible = not preview_mode
	_right_panel.visible = not preview_mode
	_left_handle.visible = not preview_mode
	_right_handle.visible = not preview_mode
	if preview_mode:
		_set_status("预览模式：滚轮缩放 / 左键或中键拖拽 / 右键旋转 / 点击绿色跳转标记导航（Esc 返回编辑）")


func _build_ui_panels() -> void:
	_build_topbar()
	_build_left_panel()
	_build_right_panel()
	_build_statusbar()
	_build_bottom_panel()
	_left_handle = _make_panel_handle("left")
	_right_handle = _make_panel_handle("right")
	_left_toggle_btn = _make_panel_toggle("left")
	_right_toggle_btn = _make_panel_toggle("right")
	_layout_panel_handles()
	# 窗口缩放时重排（不再每帧轮询）；重建面板会重复走到这里，需防重复连接
	if not get_viewport().size_changed.is_connected(_layout_panel_handles):
		get_viewport().size_changed.connect(_layout_panel_handles)


## 侧面板有效宽度（唯一边界来源）：设置值与内容 min 宽取大者。
## 锚定控件的 rect 会被 min 宽撑大，若下面板/拖拽条直接用设置值定位，
## 内容较宽时左面板右边界与下面板左边界会错开成两条边——所有布局统一走这里。
func _left_panel_width_eff() -> float:
	var min_w := 0.0
	if _left_panel != null and is_instance_valid(_left_panel):
		min_w = _left_panel.get_combined_minimum_size().x
	return maxf(_panel_left_width, min_w)


func _right_panel_width_eff() -> float:
	var min_w := 0.0
	if _right_panel != null and is_instance_valid(_right_panel):
		min_w = _right_panel.get_combined_minimum_size().x
	return maxf(_panel_right_width, min_w)


## 面板宽度拖拽条：贴在面板内缘，悬停显示左右箭头光标
func _make_panel_handle(side: String) -> Control:
	var h := ColorRect.new()
	h.color = Color(1.0, 1.0, 1.0, 0.12)
	h.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	h.set_meta("side", side)
	h.gui_input.connect(_on_panel_handle_input.bind(side))
	_ui_root.add_child(h)
	return h


func _on_panel_handle_input(event: InputEvent, side: String) -> void:
	var h: Control = _left_handle if side == "left" else _right_handle
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()  # 拖拽条上的点击不穿透画布
		if (event as InputEventMouseButton).pressed:
			var press_x := (h.get_global_transform() * (event as InputEventMouseButton).position).x
			# 面板可能被内容 min 宽撑得比设置值宽（handle 贴实际边缘）。若以设置值为
			# 拖拽基准，鼠标位移要先“吃掉”两者的差值，向窄方向才生效（表现为按住
			# 拖一段距离面板才动）——按下瞬间把设置值对齐实际显示宽，双向即时响应。
			# 用即时公式而非 size.x：拖拽中 offset 刚改过、size 要到帧末才重排，会滞后一帧
			if side == "left":
				_panel_left_width = clampf(_left_panel_width_eff(), PANEL_LEFT_MIN, PANEL_LEFT_MAX)
			else:
				_panel_right_width = clampf(_right_panel_width_eff(), PANEL_RIGHT_MIN, PANEL_RIGHT_MAX)
			var edge_x := _panel_left_width if side == "left" \
				else float(get_viewport().get_visible_rect().size.x) - _panel_right_width
			_panel_drag_side = side
			_panel_drag_offset = press_x - edge_x
		elif _panel_drag_side == side:
			_panel_drag_end()
	elif event is InputEventMouseMotion and _panel_drag_side == side:
		_panel_drag_to((h.get_global_transform() * (event as InputEventMouseMotion).position).x)


func _panel_drag_to(global_x: float) -> void:
	if _panel_drag_side == "left":
		_panel_left_width = clampf(global_x - _panel_drag_offset, PANEL_LEFT_MIN, PANEL_LEFT_MAX)
		if _left_panel != null and is_instance_valid(_left_panel):
			_left_panel.offset_right = _panel_left_width
	elif _panel_drag_side == "right":
		var vp_w := get_viewport().get_visible_rect().size.x
		_panel_right_width = clampf(vp_w - global_x + _panel_drag_offset, PANEL_RIGHT_MIN, PANEL_RIGHT_MAX)
		if _right_panel != null and is_instance_valid(_right_panel):
			_right_panel.offset_left = -_panel_right_width
	_layout_panel_handles()
	_layout_bottom_panel()  # 底部面板宽度实时跟随左右面板


func _panel_drag_end() -> void:
	if _panel_drag_side == "":
		return
	Store.set_editor_setting("ui_left_width", _panel_left_width)
	Store.set_editor_setting("ui_right_width", _panel_right_width)
	_panel_drag_side = ""


func _layout_panel_handles() -> void:
	if _left_handle == null or _right_handle == null:
		return
	var vp := get_viewport().get_visible_rect().size
	# 边界唯一来源：设置值与内容 min 宽取大者（与下面板左/右边界严格同一条边）
	var left_w := _left_panel_width_eff()
	var right_w := _right_panel_width_eff()
	# 左右面板收起时面板隐藏，拖拽条与把手贴屏幕边缘只剩展开把手
	var bottom_eff := (BOTTOM_H_COLLAPSED if _bottom_collapsed else _bottom_h)
	var left_hidden: bool = _left_collapsed  # 预览下左面板始终收起（_set_preview_mode 强制）
	var right_hidden: bool = _right_collapsed  # 右面板预览下可展开（图例组件列表需要）
	if _left_panel != null and is_instance_valid(_left_panel):
		_left_panel.visible = not left_hidden
		# 占角开关：占用时侧面板向下延伸到状态栏上缘；否则到底部面板上缘
		_left_panel.offset_bottom = -32.0 if _left_occupy_corner else -32.0 - bottom_eff
	_left_handle.visible = not left_hidden
	_left_handle.position = Vector2(left_w - 3.0, 56.0)
	# 下面板左边界恒 = 左面板右边界（收起才让位），整条边从工具栏下贯穿到状态栏上缘，
	# 在左面板段和下面板段都可拖——是同一条边
	_left_handle.size = Vector2(8.0, vp.y - 88.0)
	if _right_panel != null and is_instance_valid(_right_panel):
		_right_panel.visible = not right_hidden
		_right_panel.offset_bottom = -32.0 if _right_occupy_corner else -32.0 - bottom_eff
	_right_handle.visible = not right_hidden
	_right_handle.position = Vector2(vp.x - right_w - 5.0, 56.0)
	_right_handle.size = Vector2(8.0, vp.y - 88.0)
	_layout_panel_toggles(vp)


## 左右面板收起/展开把手：展开时贴面板内缘（‹ 收起），收起时贴屏幕边缘（› 展开）
func _make_panel_toggle(side: String) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(20, 44)
	b.tooltip_text = "收起面板" if side == "left" else "收起面板"
	b.pressed.connect(_on_panel_toggle.bind(side))
	_ui_root.add_child(b)
	return b


func _layout_panel_toggles(vp: Vector2) -> void:
	if _left_toggle_btn == null or _right_toggle_btn == null:
		return
	# 左面板预览下始终收起（无把手）；右面板预览可见（图例组件列表需要，把手可用）
	_left_toggle_btn.visible = not preview_mode
	_right_toggle_btn.visible = not preview_mode or not _right_collapsed
	if not _left_toggle_btn.visible and not _right_toggle_btn.visible:
		return
	_left_toggle_btn.text = "›" if _left_collapsed else "‹"
	_right_toggle_btn.text = "‹" if _right_collapsed else "›"
	_left_toggle_btn.tooltip_text = "展开左面板" if _left_collapsed else "收起左面板"
	_right_toggle_btn.tooltip_text = "展开右面板" if _right_collapsed else "收起右面板"
	var left_w := _left_panel_width_eff()
	var right_w := _right_panel_width_eff()
	if _left_collapsed:
		_left_toggle_btn.position = Vector2(2.0, vp.y * 0.4)
	else:
		_left_toggle_btn.position = Vector2(left_w - 22.0, vp.y * 0.4)
	if _right_collapsed:
		_right_toggle_btn.position = Vector2(vp.x - 22.0, vp.y * 0.4)
	else:
		_right_toggle_btn.position = Vector2(vp.x - right_w + 2.0, vp.y * 0.4)


## 左/右面板占用下角开关：开启时侧面板向下延伸到底部面板下缘，底部让位
func _on_occupy_corner_toggled(on: bool, side: String) -> void:
	if side == "left":
		_left_occupy_corner = on
	else:
		_right_occupy_corner = on
	_layout_panel_handles()
	_layout_bottom_panel()
	var which := "左" if side == "left" else "右"
	var act := "占用" if on else "让出"
	_set_status("%s面板将%s下角" % [which, act])


func _on_panel_toggle(side: String) -> void:
	if side == "left":
		_left_collapsed = not _left_collapsed
		Store.set_editor_setting("ui_left_collapsed", _left_collapsed)
	else:
		_right_collapsed = not _right_collapsed
		Store.set_editor_setting("ui_right_collapsed", _right_collapsed)
	_layout_panel_handles()
	_layout_bottom_panel()  # 底部面板宽度跟随（收起侧不再占宽）
	_set_status("左面板已%s" % ("收起" if _left_collapsed else "展开") if side == "left"
		else "右面板已%s" % ("收起" if _right_collapsed else "展开"))


## 底部面板高度拖拽条（面板上缘全宽）
func _on_bottom_resize_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		if (event as InputEventMouseButton).pressed:
			_bottom_drag_idx = -2  # 复用卡住兜底通道：-2 = 底部高度拖拽
			_bottom_drag_x = (event as InputEventMouseButton).global_position.y
			_bottom_drag_pair = Vector2(_bottom_h, 0.0)
		elif _bottom_drag_idx == -2:
			_bottom_drag_idx = -1
			Store.set_editor_setting("bottom_panel_h", _bottom_h)
	elif event is InputEventMouseMotion and _bottom_drag_idx == -2:
		# release 丢失由 _process 兜底清除（headless 测试直调时 Input 恒为未按，不在此检查）
		var gy: float = (event as InputEventMouseMotion).global_position.y
		_bottom_h = clampf(_bottom_drag_pair.x - (gy - _bottom_drag_x), BOTTOM_H_MIN, BOTTOM_H_MAX)
		_layout_bottom_panel()
		_layout_panel_handles()  # 侧面板下缘贴下面板上缘，高度变了必须同步（否则差一段旧高度）


## 悬停注释卡片：跟随鼠标的浮动面板，内容来自组件的 tooltip 数据
func _build_tip_card() -> void:
	_tip_card = PanelContainer.new()
	_tip_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip_card.visible = false
	_tip_card.z_index = 50
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 1.0, 1.0, 0.96)  # 默认白底黑字
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	sb.border_color = Color(0.4, 0.8, 1.0, 0.5)
	sb.set_border_width_all(1)
	_tip_card.add_theme_stylebox_override("panel", sb)
	_tip_box = VBoxContainer.new()
	_tip_box.add_theme_constant_override("separation", 6)
	_tip_card.add_child(_tip_box)
	_ui_root.add_child(_tip_card)


## 依据当前悬停组件重建注释卡片内容；无注释或未悬停则隐藏
## 依据当前悬停组件重建注释卡片内容；无注释或未悬停则隐藏
## 元素按添加顺序流式渲染：文本/图标依次横向排列，「换行」折行，分隔线独占一行
func _rebuild_tip_card() -> void:
	for c in _tip_box.get_children():
		_tip_box.remove_child(c)
		c.queue_free()
	if _hovered_comp == null or not is_instance_valid(_hovered_comp):
		_tip_card.visible = false
		return
	var tip_v: Variant = _hovered_comp.comp_data.get("tooltip")
	var tip: Dictionary = tip_v if tip_v is Dictionary else {}  # tooltip 移除后存 null，get 不会走默认值
	var els: Array = _tip_elements(tip)
	var align_mode := BoxContainer.ALIGNMENT_BEGIN
	match String(tip.get("align", "left")):
		"center":
			align_mode = BoxContainer.ALIGNMENT_CENTER
		"right":
			align_mode = BoxContainer.ALIGNMENT_END
	var has_content := false
	var row := _new_tip_row()
	for e: Dictionary in els:
		match String(e.get("type", "text")):
			"text":
				has_content = true
				var lbl := Label.new()
				lbl.text = String(e.get("content", ""))
				lbl.add_theme_font_size_override("font_size", int(round(float(e.get("font_size", 16)) * ui_font_scale)))
				lbl.add_theme_color_override("font_color", Color(String(e.get("color", "#000000"))))
				row.add_child(lbl)
			"icon":
				has_content = true
				var tex := Store.load_texture_from_project(project_id, String(e.get("path", "")))
				var tr := TextureRect.new()
				tr.texture = tex
				tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				var sz := float(e.get("size", 32))
				tr.custom_minimum_size = Vector2(sz, sz)
				row.add_child(tr)
			"newline":
				_flush_tip_row(row, align_mode)
				row = _new_tip_row()
			"separator":
				has_content = true
				_flush_tip_row(row, align_mode)
				var sep_row := HBoxContainer.new()
				sep_row.alignment = align_mode
				var sep := ColorRect.new()
				sep.color = Color(String(e.get("color", "#000000")))
				sep.custom_minimum_size = Vector2(maxf(float(e.get("length", 120.0)), 60.0), maxf(float(e.get("width", 2.0)), 1.0))
				sep_row.add_child(sep)
				_tip_box.add_child(sep_row)
				row = _new_tip_row()
	_flush_tip_row(row, align_mode)
	_tip_card.visible = has_content
	if has_content:
		_apply_tip_card_style(_hovered_comp.comp_data)
		_tip_card.reset_size()  # Control 不会随内容自动收缩，重建后强制按新内容尺寸重置


func _new_tip_row() -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 8)
	return r


func _flush_tip_row(row: HBoxContainer, align_mode: BoxContainer.AlignmentMode) -> void:
	if row.get_child_count() == 0:
		return
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.alignment = align_mode
	_tip_box.add_child(row)


## 注释有序元素列表；旧分组结构（icons/texts/separators）惰性迁移为 elements
func _tip_elements(tip: Dictionary) -> Array:
	if tip.has("elements"):
		return tip["elements"]
	var els: Array = []
	for icon: Dictionary in tip.get("icons", []):
		els.append({"type": "icon", "id": icon.get("id", ""), "path": icon.get("path", ""), "size": icon.get("size", 32.0)})
	for t: Dictionary in tip.get("texts", []):
		els.append({"type": "text", "id": t.get("id", ""), "content": t.get("content", ""),
			"font_size": t.get("font_size", 16), "color": t.get("color", "#ffffff")})
	for sp: Dictionary in tip.get("separators", []):
		var w := absf(Geo.vec2(sp.get("to", [0.0, 0.0])).x - Geo.vec2(sp.get("from", [0.0, 0.0])).x)
		els.append({"type": "separator", "id": sp.get("id", ""), "length": maxf(w, 60.0),
			"width": sp.get("width", 2.0), "color": sp.get("color", "#ffffff")})
	tip["elements"] = els
	return els
func _build_left_panel() -> void:
	var left := PanelContainer.new()
	left.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	left.offset_top = 56.0
	left.offset_right = _panel_left_width
	left.offset_bottom = -40.0
	var occupy_left_btn := Button.new()
	occupy_left_btn.toggle_mode = true
	occupy_left_btn.text = "占用左下角"
	occupy_left_btn.tooltip_text = "开启：左面板向下延伸占用左下角；关闭：左面板止于底部面板上缘（左下角露出地图）"
	occupy_left_btn.button_pressed = _left_occupy_corner
	# 必须用 toggled 信号：pressed 无参数，而回调需要 (on, side)，点击会因参数不足报错不执行
	occupy_left_btn.toggled.connect(_on_occupy_corner_toggled.bind("left"))
	# PanelContainer 多子项会重叠布局——按钮与滚动区装入同一 VBox
	var left_col := VBoxContainer.new()
	left_col.add_theme_constant_override("separation", 4)
	left.add_child(left_col)
	left_col.add_child(occupy_left_btn)
	var left_scroll := ScrollContainer.new()
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_col.add_child(left_scroll)
	var left_box := VBoxContainer.new()
	left_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_box.add_theme_constant_override("separation", 8)
	left_scroll.add_child(left_box)
	_coord_spins.clear()

	# —— 维度 / 地图管理 ——
	_section_header_into(left_box, "维度")
	_dim_option = OptionButton.new()
	_dim_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dim_option.item_selected.connect(_on_dim_selected)
	left_box.add_child(_dim_option)
	var dim_btn_row := HBoxContainer.new()
	dim_btn_row.add_theme_constant_override("separation", 4)
	var add_dim_btn := Button.new()
	add_dim_btn.text = "+维度"
	add_dim_btn.pressed.connect(_on_add_dimension)
	dim_btn_row.add_child(add_dim_btn)
	var ren_dim_btn := Button.new()
	ren_dim_btn.text = "重命名"
	ren_dim_btn.pressed.connect(_on_rename_dimension)
	dim_btn_row.add_child(ren_dim_btn)
	var del_dim_btn := Button.new()
	del_dim_btn.text = "删除"
	del_dim_btn.pressed.connect(_on_delete_dimension_request)
	dim_btn_row.add_child(del_dim_btn)
	left_box.add_child(dim_btn_row)

	# 维度大背景（颜色 + 可选背景图）
	var dim_bg_row := HBoxContainer.new()
	dim_bg_row.add_theme_constant_override("separation", 8)
	var dim_bg_label := Label.new()
	dim_bg_label.text = "大背景"
	dim_bg_row.add_child(dim_bg_label)
	_dim_bg_color_btn = ColorPickerButton.new()
	var dim_bg_info: Dictionary = _current_dim_data().get("background", {})
	_dim_bg_color_btn.color = Color(String(dim_bg_info.get("color", "#1c1c26")))
	_dim_bg_color_btn.custom_minimum_size = Vector2(48, 28)
	_dim_bg_color_btn.color_changed.connect(_on_dim_bg_color_changed)
	dim_bg_row.add_child(_dim_bg_color_btn)
	var dim_bg_import_btn := Button.new()
	dim_bg_import_btn.text = "导入图"
	dim_bg_import_btn.tooltip_text = "导入维度大背景图（铺在所有地图底下）"
	dim_bg_import_btn.pressed.connect(_open_file_dialog.bind("dim_background"))
	dim_bg_row.add_child(dim_bg_import_btn)
	left_box.add_child(dim_bg_row)
	var dim_bg_remove_btn := Button.new()
	dim_bg_remove_btn.text = "移除大背景图"
	dim_bg_remove_btn.tooltip_text = "清空维度大背景图（保留底色）"
	dim_bg_remove_btn.pressed.connect(_on_dim_bg_image_remove)
	left_box.add_child(dim_bg_remove_btn)

	_section_header_into(left_box, "地图")
	_map_option = OptionButton.new()
	_map_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_option.item_selected.connect(_on_map_selected)
	left_box.add_child(_map_option)
	var map_btn_row := HBoxContainer.new()
	map_btn_row.add_theme_constant_override("separation", 4)
	var add_map_btn := Button.new()
	add_map_btn.text = "+地图"
	add_map_btn.pressed.connect(_on_add_map)
	map_btn_row.add_child(add_map_btn)
	var ren_map_btn := Button.new()
	ren_map_btn.text = "重命名"
	ren_map_btn.pressed.connect(_on_rename_map)
	map_btn_row.add_child(ren_map_btn)
	var del_map_btn := Button.new()
	del_map_btn.text = "删除"
	del_map_btn.pressed.connect(_on_delete_map_request)
	map_btn_row.add_child(del_map_btn)
	left_box.add_child(map_btn_row)

	_section_header_into(left_box, "当前地图变换")
	var map_pos_row := HBoxContainer.new()
	var map_pos_label := Label.new()
	map_pos_label.text = "位置"
	map_pos_row.add_child(map_pos_label)
	_map_pos_x = _make_map_spin(-100000.0, 100000.0, 1.0)
	_map_pos_x.value_changed.connect(_on_map_transform_changed)
	map_pos_row.add_child(_map_pos_x)
	_map_pos_y = _make_map_spin(-100000.0, 100000.0, 1.0)
	_map_pos_y.value_changed.connect(_on_map_transform_changed)
	map_pos_row.add_child(_map_pos_y)
	left_box.add_child(map_pos_row)
	var map_rot_row := HBoxContainer.new()
	var map_rot_label := Label.new()
	map_rot_label.text = "旋转°"
	map_rot_row.add_child(map_rot_label)
	_map_rot = _make_map_spin(-180.0, 180.0, 1.0)
	_map_rot.value_changed.connect(_on_map_transform_changed)
	map_rot_row.add_child(_map_rot)
	left_box.add_child(map_rot_row)
	var map_scale_row := HBoxContainer.new()
	var map_scale_label := Label.new()
	map_scale_label.text = "缩放"
	map_scale_row.add_child(map_scale_label)
	_map_scale = _make_map_spin(0.05, 8.0, 0.05)
	_map_scale.value_changed.connect(_on_map_transform_changed)
	map_scale_row.add_child(_map_scale)
	left_box.add_child(map_scale_row)
	# 「导入地图图片」已移除：多张背景图层（可调位置/旋转/缩放/图层位置）已覆盖其能力

	# —— 背景图层（可多张，参考图体系）——
	_section_header_into(left_box, "背景图层")
	var add_ref_btn := Button.new()
	add_ref_btn.text = "导入背景图（选图片）"
	add_ref_btn.tooltip_text = "叠加多层背景图（如游戏截图），可调透明度/位置/缩放/旋转/图层位置"
	add_ref_btn.pressed.connect(_open_file_dialog.bind("ref_add"))
	left_box.add_child(add_ref_btn)
	_ref_box = VBoxContainer.new()
	_ref_box.add_theme_constant_override("separation", 4)
	left_box.add_child(_ref_box)

	# —— 工具 ——
	_section_header_into(left_box, "工具")
	var tool_group := ButtonGroup.new()
	var tool_names := ["选择", "添加组件", "矩形填色", "多边形填色", "画笔填色", "吸管取色"]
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

	# —— 坐标系统 ——
	_section_header_into(left_box, "坐标系统")
	var map_data := _current_map_data()
	var cs: Dictionary = map_data.get("coordinate_system", {})

	var coord_check := CheckBox.new()
	coord_check.text = "启用"
	coord_check.button_pressed = bool(cs.get("enabled", false))
	coord_check.toggled.connect(_on_coord_enabled)
	left_box.add_child(coord_check)

	_add_coord_row(left_box, "原点", cs.get("origin", [0.0, 0.0]), "origin")

	# 轴配对
	var axis_row := HBoxContainer.new()
	axis_row.add_theme_constant_override("separation", 8)
	_axis_swap_check = CheckBox.new()
	_axis_swap_check.text = "XY 互换"
	_axis_swap_check.tooltip_text = "互换后：游戏 X 沿屏幕纵向、游戏 Y 沿屏幕横向（映射方向由两个标定点自动确定）"
	_axis_swap_check.toggled.connect(_on_axis_swap_toggled)
	axis_row.add_child(_axis_swap_check)
	left_box.add_child(axis_row)
	_sync_axis_checks(cs)

	# 标定点
	var calib_btn := Button.new()
	calib_btn.text = "添加标定点（点击地图）"
	calib_btn.toggle_mode = true
	calib_btn.tooltip_text = "点击地图上一处已知游戏坐标的位置；两个标定点确定 地图↔游戏 坐标映射"
	calib_btn.toggled.connect(_on_calib_btn_toggled)
	left_box.add_child(calib_btn)
	_calib_btn = calib_btn
	var calib_hint := _hint_label("标定点（两点确定 地图↔游戏 映射；可拖拽移动、修改）")
	left_box.add_child(calib_hint)
	_calib_box = VBoxContainer.new()
	_calib_box.add_theme_constant_override("separation", 4)
	left_box.add_child(_calib_box)

	left_box.add_child(_hint_label(
		"操作说明\n\n滚轮：缩放\n中键拖拽：平移\n右键拖拽：旋转\n左键：按当前工具操作（点击地图聚焦）\nEnter/双击：结束多边形\nDelete：删除选中\nCtrl+S：保存\nCtrl+Z / Ctrl+Shift+Z：撤销 / 重做\nEsc：回到选择工具"))
	_main_panel.add_child(left)
	_left_panel = left


## 全部弹窗（只建一次，不随面板重建；主题引用 _ui_theme，缩放即时生效）
## 模板/标定/重命名/删除确认弹窗（只建一次，不随面板重建）
func _build_other_dialogs() -> void:
	# 存为模板对话框
	_new_template_dialog = AcceptDialog.new()
	_new_template_dialog.title = "存为模板"
	_new_template_dialog.ok_button_text = "保存"
	var tpl_dialog_box := VBoxContainer.new()
	tpl_dialog_box.theme = _ui_theme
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

	# 标定对话框
	_calib_dialog = AcceptDialog.new()
	_calib_dialog.title = "标定坐标点"
	_calib_dialog.ok_button_text = "标定"
	var calib_dialog_box := VBoxContainer.new()
	calib_dialog_box.theme = _ui_theme
	var calib_dialog_label := Label.new()
	calib_dialog_label.text = "该点的地图像素位置与游戏坐标："
	calib_dialog_box.add_child(calib_dialog_label)
	var px_row := HBoxContainer.new()
	px_row.add_theme_constant_override("separation", 8)
	var px_label := Label.new()
	px_label.text = "地图像素"
	px_row.add_child(px_label)
	_calib_px = SpinBox.new()
	_calib_px.min_value = 0.0
	_calib_px.max_value = 100000.0
	_calib_px.custom_minimum_size = Vector2(110, 0)
	px_row.add_child(_calib_px)
	_calib_py = SpinBox.new()
	_calib_py.min_value = 0.0
	_calib_py.max_value = 100000.0
	_calib_py.custom_minimum_size = Vector2(110, 0)
	px_row.add_child(_calib_py)
	calib_dialog_box.add_child(px_row)
	var calib_dialog_row := HBoxContainer.new()
	calib_dialog_row.add_theme_constant_override("separation", 8)
	var gx_label := Label.new()
	gx_label.text = "游戏坐标"
	calib_dialog_row.add_child(gx_label)
	_calib_gx = SpinBox.new()
	_calib_gx.min_value = -1000000.0
	_calib_gx.max_value = 1000000.0
	_calib_gx.custom_minimum_size = Vector2(110, 0)
	calib_dialog_row.add_child(_calib_gx)
	var gy_label := Label.new()
	gy_label.text = ""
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

	# 重命名对话框
	_rename_dialog = AcceptDialog.new()
	_rename_dialog.title = "重命名"
	_rename_dialog.ok_button_text = "确定"
	var ren_box := VBoxContainer.new()
	ren_box.theme = _ui_theme
	var ren_label := Label.new()
	ren_label.text = "新名称："
	ren_box.add_child(ren_label)
	_rename_input = LineEdit.new()
	_rename_input.custom_minimum_size = Vector2(320, 0)
	ren_box.add_child(_rename_input)
	_rename_dialog.add_child(ren_box)
	_rename_dialog.confirmed.connect(_on_rename_confirmed)
	add_child(_rename_dialog)

	# 删除地图 / 维度确认框
	_delete_map_dialog = ConfirmationDialog.new()
	_delete_map_dialog.title = "删除地图"
	_delete_map_dialog.dialog_text = "删除该地图？指向它的跳转将被清空（Ctrl+Z 可撤销）。"
	_delete_map_dialog.ok_button_text = "删除"
	_delete_map_dialog.confirmed.connect(_on_delete_map_confirmed)
	add_child(_delete_map_dialog)
	_delete_dim_dialog = ConfirmationDialog.new()
	_delete_dim_dialog.title = "删除维度"
	_delete_dim_dialog.dialog_text = "维度及其全部地图将被删除（本次操作可 Ctrl+Z 撤销），指向它们的跳转会被清空。确定删除吗？"
	_delete_dim_dialog.ok_button_text = "删除"
	_delete_dim_dialog.confirmed.connect(_on_delete_dim_confirmed)
	add_child(_delete_dim_dialog)


func _make_map_spin(min_v: float, max_v: float, step_v: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = min_v
	spin.max_value = max_v
	spin.step = step_v
	spin.custom_minimum_size = Vector2(64, 0)
	return spin


func _build_right_panel() -> void:
	var right := PanelContainer.new()
	right.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	right.offset_top = 56.0
	right.offset_left = -_panel_right_width
	right.offset_bottom = -40.0
	var occupy_right_btn := Button.new()
	occupy_right_btn.toggle_mode = true
	occupy_right_btn.text = "占用右下角"
	occupy_right_btn.tooltip_text = "开启：右面板向下延伸占用右下角；关闭：右面板止于底部面板上缘（右下角露出地图）"
	occupy_right_btn.button_pressed = _right_occupy_corner
	occupy_right_btn.toggled.connect(_on_occupy_corner_toggled.bind("right"))
	var right_col := VBoxContainer.new()
	right_col.add_theme_constant_override("separation", 4)
	right.add_child(right_col)
	right_col.add_child(occupy_right_btn)
	var right_scroll := ScrollContainer.new()
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_col.add_child(right_scroll)
	_inspector_box = VBoxContainer.new()
	_inspector_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspector_box.add_theme_constant_override("separation", 6)
	right_scroll.add_child(_inspector_box)
	_main_panel.add_child(right)
	_right_panel = right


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
	_status_label.text = "M3：多维度/多地图 + 跳转组件（切回主菜单时自动保存）"
	_status_label.modulate = Color(1.0, 1.0, 1.0, 0.85)
	bottom.add_child(_status_label)
	_ui_root.add_child(bottom)


func _hint_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.modulate = Color(1.0, 1.0, 1.0, 0.7)
	return label


func _section_header_into(box: VBoxContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", _fs(16))
	box.add_child(label)


func _del_button(callback: Callable) -> Button:
	var btn := Button.new()
	btn.text = "删除"
	btn.pressed.connect(callback)
	return btn


var _status_text_cache := ""

func _set_status(text: String) -> void:
	if _status_text_cache == text:
		return  # 脏检查：每帧坐标读数等高频调用，内容不变时跳过 Label 赋值
	_status_text_cache = text
	_status_label.text = text


# ---------- 维度 / 地图管理 ----------

func _on_dim_selected(index: int) -> void:
	var dims: Array = project_data.get("dimensions", [])
	if index < 0 or index >= dims.size():
		return
	current_dim_index = index
	current_map_id = ""
	_refresh_all()


func _on_map_selected(index: int) -> void:
	var maps: Array = _current_dim_data().get("maps", [])
	if index < 0 or index >= maps.size():
		return
	_focus_map(String(maps[index]["id"]))


func _on_add_map() -> void:
	var dim := _current_dim_data()
	if dim.is_empty():
		return
	_begin_mutation("新建地图")
	var maps: Array = dim["maps"]
	# 新地图与现有地图同位置（叠放），不再自动向右偏移；用变换拖开
	var map_data := Store.new_map_data("地图 %d" % (maps.size() + 1), Vector2.ZERO)
	maps.append(map_data)
	_commit_mutation()
	current_map_id = String(map_data["id"])
	_refresh_all()
	_set_status("已新建地图 %s（变换可在左侧调整）" % map_data["name"])


func _on_add_dimension() -> void:
	_begin_mutation("新建维度")
	var dims: Array = project_data.get("dimensions", [])
	var dim := Store._new_dimension(Store.gen_id("dim"), "维度 %d" % (dims.size() + 1))
	dims.append(dim)
	_commit_mutation()
	current_dim_index = dims.size() - 1
	current_map_id = String((dim["maps"][0] as Dictionary)["id"])
	_refresh_all()
	_set_status("已新建维度 %s" % dim["name"])


func _on_rename_map() -> void:
	_rename_kind = "map"
	_rename_dialog.title = "重命名地图"
	_rename_input.text = String(_current_map_data().get("name", ""))
	_rename_dialog.popup_centered()


func _on_rename_dimension() -> void:
	_rename_kind = "dimension"
	_rename_dialog.title = "重命名维度"
	_rename_input.text = String(_current_dim_data().get("name", ""))
	_rename_dialog.popup_centered()


func _on_rename_confirmed() -> void:
	var new_name := _rename_input.text.strip_edges()
	if new_name == "":
		return
	_begin_mutation("重命名")
	if _rename_kind == "map":
		_current_map_data()["name"] = new_name
	else:
		_current_dim_data()["name"] = new_name
	_commit_mutation()
	_sync_map_ui()


func _on_delete_map_request() -> void:
	var map_data := _current_map_data()
	if map_data.is_empty():
		return
	if (_current_dim_data().get("maps", []) as Array).size() <= 1:
		_set_status("维度至少需要保留一张地图")
		return
	_delete_map_id = String(map_data["id"])
	_delete_map_dialog.dialog_text = "删除地图「%s」？指向它的跳转将被清空（Ctrl+Z 可撤销）。" % String(map_data["name"])
	_delete_map_dialog.popup_centered()


func _on_delete_map_confirmed() -> void:
	if _delete_map_id == "":
		return
	_begin_mutation("删除地图")
	var maps: Array = _current_dim_data()["maps"]
	for i in maps.size():
		if String((maps[i] as Dictionary)["id"]) == _delete_map_id:
			maps.remove_at(i)
			break
	_null_jumps_to_map(_delete_map_id)
	if current_map_id == _delete_map_id:
		current_map_id = ""
	_commit_mutation()
	_delete_map_id = ""
	_refresh_all()


func _on_delete_dimension_request() -> void:
	var dims: Array = project_data.get("dimensions", [])
	if dims.size() <= 1:
		_set_status("项目至少需要保留一个维度")
		return
	_delete_dim_id = String(_current_dim_data()["id"])
	_delete_dim_dialog.dialog_text = "删除维度「%s」及其全部地图？指向它们的跳转将被清空（Ctrl+Z 可撤销）。" % String(_current_dim_data().get("name", ""))
	_delete_dim_dialog.popup_centered()


func _on_delete_dim_confirmed() -> void:
	if _delete_dim_id == "":
		return
	_begin_mutation("删除维度")
	var dims: Array = project_data["dimensions"]
	for i in dims.size():
		if String((dims[i] as Dictionary)["id"]) == _delete_dim_id:
			# 清空全项目内指向该维度的跳转
			for d2: Dictionary in dims:
				for m2: Dictionary in d2.get("maps", []):
					for c2: Dictionary in m2.get("components", []):
						var j: Variant = c2.get("jump")
						if j != null and (j as Dictionary).get("dimension_id", "") == _delete_dim_id:
							c2["jump"] = null
			dims.remove_at(i)
			break
	_commit_mutation()
	_delete_dim_id = ""
	current_dim_index = 0
	current_map_id = ""
	_refresh_all()


## 清空全项目内指向 map_id 的跳转
func _null_jumps_to_map(map_id: String) -> void:
	for d: Dictionary in project_data.get("dimensions", []):
		for m: Dictionary in d.get("maps", []):
			for c: Dictionary in m.get("components", []):
				var j: Variant = c.get("jump")
				if j != null and (j as Dictionary).get("map_id", "") == map_id:
					c["jump"] = null


## 维度大背景：颜色实时更新（拾色器拖动，不进历史）
func _on_dim_bg_color_changed(color: Color) -> void:
	_current_dim_data()["background"]["color"] = color.to_html(false)
	if _dim_bg_node != null and is_instance_valid(_dim_bg_node):
		_dim_bg_node.color = color


## 移除维度大背景图（保留底色）
func _on_dim_bg_image_remove() -> void:
	_current_dim_data()["background"]["image"] = ""
	_refresh_all()
	_set_status("已移除维度大背景图（仅剩底色）")


func _sync_map_ui() -> void:
	if _dim_option == null:
		return
	if _dim_bg_color_btn != null:
		var bg_info: Dictionary = _current_dim_data().get("background", {})
		_dim_bg_color_btn.color = Color(String(bg_info.get("color", "#1c1c26")))
	var dims: Array = project_data.get("dimensions", [])
	_dim_option.clear()
	var dim_idx := -1
	for i in dims.size():
		_dim_option.add_item(String((dims[i] as Dictionary).get("name", "维度")))
		if String((dims[i] as Dictionary)["id"]) == String(_current_dim_data().get("id", "")):
			dim_idx = i
	_dim_option.select(dim_idx)
	_map_option.clear()
	var maps: Array = _current_dim_data().get("maps", [])
	var map_idx := -1
	for i in maps.size():
		_map_option.add_item(String((maps[i] as Dictionary).get("name", "地图")))
		if String((maps[i] as Dictionary)["id"]) == current_map_id:
			map_idx = i
	_map_option.select(map_idx)
	var map_data := _current_map_data()
	if map_data.is_empty() or _map_pos_x == null:
		return
	var t: Dictionary = map_data.get("transform", {})
	var pos: Array = t.get("position", [0.0, 0.0])
	_map_pos_x.set_value_no_signal(float(pos[0]))
	_map_pos_y.set_value_no_signal(float(pos[1]))
	_map_rot.set_value_no_signal(rad_to_deg(float(t.get("rotation", 0.0))))
	_map_scale.set_value_no_signal(float(t.get("scale", 1.0)))


func _on_map_transform_changed(_value: float) -> void:
	# 地图变换实时应用，不进撤销历史（与组件位置一致）
	var map_node := _current_map_node()
	if map_node == null:
		return
	var t: Dictionary = map_node.map_data["transform"]
	t["position"] = [_map_pos_x.value, _map_pos_y.value]
	t["rotation"] = deg_to_rad(_map_rot.value)
	t["scale"] = _map_scale.value
	map_node.position = Vector2(_map_pos_x.value, _map_pos_y.value)
	map_node.rotation = deg_to_rad(_map_rot.value)
	map_node.scale = Vector2.ONE * _map_scale.value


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
	if _calib_btn != null:
		_calib_btn.set_pressed_no_signal(t == Tool.CALIBRATE)
	match t:
		Tool.SELECT:
			_set_status("选择工具：点击组件/区域进行编辑；点击地图背景聚焦")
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


func _on_calib_btn_toggled(on: bool) -> void:
	if on:
		_set_tool(Tool.CALIBRATE)
	elif active_tool == Tool.CALIBRATE:
		_set_tool(Tool.SELECT)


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
		var edit_btn := Button.new()
		edit_btn.text = "编辑"
		edit_btn.tooltip_text = "编辑模板内容，可同步到所有使用该模板的组件"
		edit_btn.pressed.connect(_on_edit_template.bind(String(templates[i]["id"])))
		row.add_child(edit_btn)
		row.add_child(_del_button(_on_del_template.bind(i)))
		_template_box.add_child(row)


## 进入模板编辑模式：检查器直接编辑模板数据
func _on_edit_template(id: String) -> void:
	_editing_template_id = id
	_clear_selection()
	_rebuild_inspector()
	_set_status("编辑模板中：修改内容后点「同步」应用到所有使用该模板的组件")


func _template_by_id(id: String) -> Dictionary:
	for t: Dictionary in project_data.get("templates", []):
		if String(t.get("id", "")) == id:
			return t
	return {}


## 旧实例自动识别：同步功能上线前放置（或复制）的组件 template_id 为 null，
## 但放置时是从模板深拷贝的——文本/图标元素 id 全局唯一且随拷贝保留，
## 以元素 id 为指纹反查来源模板并回绑（静默数据规范化，不进撤销历史）
func _rebind_legacy_templates() -> int:
	var tpl_text_ids := {}   # 元素 id -> template_id
	var tpl_icon_ids := {}
	for t: Dictionary in project_data.get("templates", []):
		var tid := String(t.get("id", ""))
		if tid == "":
			continue
		for e: Dictionary in t.get("texts", []):
			var eid := String(e.get("id", ""))
			if eid != "":
				tpl_text_ids[eid] = tid
		for e: Dictionary in t.get("icons", []):
			var eid: String = String(e.get("id", ""))
			if eid != "":
				tpl_icon_ids[eid] = tid
	if tpl_text_ids.is_empty() and tpl_icon_ids.is_empty():
		return 0
	var rebinds := 0
	for dim: Dictionary in project_data.get("dimensions", []):
		for m: Dictionary in dim.get("maps", []):
			for c: Dictionary in m.get("components", []):
				if c.get("template_id") != null:
					continue
				var hit := ""
				for e: Dictionary in c.get("texts", []):
					var eid := String(e.get("id", ""))
					if eid != "" and tpl_text_ids.has(eid):
						hit = String(tpl_text_ids[eid])
						break
				if hit == "":
					for e: Dictionary in c.get("icons", []):
						var eid: String = String(e.get("id", ""))
						if eid != "" and tpl_icon_ids.has(eid):
							hit = String(tpl_icon_ids[eid])
							break
				if hit != "":
					c["template_id"] = hit
					rebinds += 1
	return rebinds


## 同步模板内容到所有使用该模板的组件（保留各实例的位置/缩放/跳转/悬停注释）
func _on_template_sync() -> void:
	_rebind_legacy_templates()  # 同步前先把可识别的旧实例回绑
	var tpl := _template_by_id(_editing_template_id)
	if tpl.is_empty():
		return
	_begin_mutation("同步模板")
	var count := 0
	for dim: Dictionary in project_data.get("dimensions", []):
		for m: Dictionary in dim.get("maps", []):
			var comps: Array = m.get("components", [])
			for i in comps.size():
				var c: Dictionary = comps[i]
				var tid: Variant = c.get("template_id")  # 新组件 template_id 存 null，String(null) 会抛错
				if tid == null or String(tid) != _editing_template_id:
					continue
				var new_c: Dictionary = tpl.duplicate(true)
				new_c["id"] = String(c["id"])
				new_c["template_id"] = _editing_template_id
				new_c["position"] = c.get("position", [0.0, 0.0])  # 位置实例私有
				new_c["jump"] = c.get("jump")  # 跳转目标实例私有
				# 缩放/悬停注释/文本/图标等内容全部跟随模板
				comps[i] = new_c
				count += 1
	_commit_mutation()
	_refresh_all()
	if count == 0:
		_set_status("同步完成：0 个组件使用了此模板——旧实例请在组件检查器「所属模板」绑定后再同步")
	else:
		_set_status("已将模板同步到 %d 个组件" % count)


func _on_exit_template_edit() -> void:
	_editing_template_id = ""
	_rebuild_inspector()


func _on_tpl_name_submitted(new_name: String, tpl: Dictionary) -> void:
	_begin_mutation("重命名模板")
	tpl["name"] = new_name
	_commit_mutation()
	_refresh_templates()
	_set_status("模板已重命名")


func _on_tpl_add_text() -> void:
	var tpl := _template_by_id(_editing_template_id)
	if tpl.is_empty():
		return
	_begin_mutation("模板添加文本")
	tpl["texts"].append(Store.new_text_item("新文本"))
	_commit_mutation()
	_after_mutation()


## 模板编辑检查器：复用组件行构建器，直接操作模板数据
func _build_template_editor() -> void:
	var tpl := _template_by_id(_editing_template_id)
	if tpl.is_empty():
		_editing_template_id = ""
		return

	var title := Label.new()
	title.text = "编辑模板"
	title.add_theme_font_size_override("font_size", _fs(18))
	_inspector_box.add_child(title)

	var name_row := HBoxContainer.new()
	var name_label := Label.new()
	name_label.text = "名称"
	name_row.add_child(name_label)
	var name_edit := LineEdit.new()
	name_edit.text = String(tpl.get("name", ""))
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.text_submitted.connect(_on_tpl_name_submitted.bind(tpl))
	name_row.add_child(name_edit)
	_inspector_box.add_child(name_row)

	_section_header_into(_inspector_box, "文本")
	var texts: Array = tpl.get("texts", [])
	for i in texts.size():
		_inspector_box.add_child(_text_row(texts, i))
	var add_text_btn := Button.new()
	add_text_btn.text = "+ 添加文本"
	add_text_btn.pressed.connect(_on_tpl_add_text)
	_inspector_box.add_child(add_text_btn)

	_section_header_into(_inspector_box, "图标")
	var icons: Array = tpl.get("icons", [])
	for i in icons.size():
		_inspector_box.add_child(_icon_row(icons, i))
	var add_icon_btn := Button.new()
	var tpl_lib_btn := Button.new()
	tpl_lib_btn.text = "+ 从图标库选择"
	tpl_lib_btn.pressed.connect(_open_icon_lib.bind("tpl"))
	_inspector_box.add_child(tpl_lib_btn)
	add_icon_btn.text = "+ 从文件添加（选图片）"
	add_icon_btn.pressed.connect(_open_file_dialog.bind("tpl_icon_add"))
	_inspector_box.add_child(add_icon_btn)

	_section_header_into(_inspector_box, "同步")
	var sync_btn := Button.new()
	sync_btn.text = "同步到所有组件"
	sync_btn.tooltip_text = "把当前模板内容应用到所有使用该模板的组件（保留各实例的位置与跳转；缩放/悬停注释/内容跟随模板）"
	sync_btn.pressed.connect(_on_template_sync)
	_inspector_box.add_child(sync_btn)
	_inspector_box.add_child(_hint_label("位置与跳转为各实例私有，同步时保留；缩放/悬停注释/内容跟随模板"))
	var exit_btn := Button.new()
	exit_btn.text = "退出模板编辑"
	exit_btn.pressed.connect(_on_exit_template_edit)
	_inspector_box.add_child(exit_btn)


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
	var map_node := _current_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	cs["enabled"] = on
	map_node.coord_overlay.configure(cs, map_node.bg_size)
	if on:
		_set_status("坐标系统已启用：黄十字 = 原点（轴方向锚点），两个标定点确定坐标映射，底部实时显示鼠标坐标")
	else:
		_set_status("坐标系统已关闭")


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


func _on_coord_value_changed(value: float, key: String) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	var parts := key.split("_")  # "origin_0" / "step_1"
	var arr: Array = cs.get(parts[0], [0.0, 0.0])
	arr[int(parts[1])] = value
	cs[parts[0]] = arr
	map_node.coord_overlay.configure(cs, map_node.bg_size)


# ---------- 坐标标定 ----------

## 轴方向（旧模型回退用）：返回 (dir_x, dir_y)，1=右/下，-1=左/上
func _axis_dirs(cs: Dictionary) -> Vector2i:
	var ax: Dictionary = cs.get("axis", {"x": 1, "y": 1})
	return Vector2i(int(ax.get("x", 1)), int(ax.get("y", 1)))


## XY 是否互换
func _axis_swapped(cs: Dictionary) -> bool:
	return bool((cs.get("axis", {}) as Dictionary).get("swapped", false))


func _sync_axis_checks(cs: Dictionary) -> void:
	if _axis_swap_check == null:
		return
	_axis_swap_check.set_pressed_no_signal(_axis_swapped(cs))


func _on_axis_swap_toggled(swapped: bool) -> void:
	_mark_readout_dirty()
	var map_node := _current_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	if not cs.has("axis"):
		cs["axis"] = {"x": 1, "y": 1}
	cs["axis"]["swapped"] = swapped
	map_node.coord_overlay.configure(cs, map_node.bg_size)
	if swapped:
		_set_status("XY 已互换：游戏 X 沿屏幕纵向、游戏 Y 沿屏幕横向（映射方向由两个标定点自动确定）")
	else:
		_set_status("XY 已恢复：游戏 X 沿屏幕横向、游戏 Y 沿屏幕纵向")


## 两点标定映射：标定点不足两个时退回 origin/step/axis 旧模型
## 返回 {ok, p1, g1, sx, sy, swapped}；sx/sy = 每游戏单位对应的像素长度，NaN 表示该轴不可换算
func _calib_mapping(cs: Dictionary) -> Dictionary:
	var pts: Array = cs.get("calibration_points", [])
	var swapped := _axis_swapped(cs)
	var legacy_step: Array = cs.get("step", [100.0, 100.0])
	var legacy_sx: float = float(legacy_step[0]) if float(legacy_step[0]) > 0.0 else NAN
	var legacy_sy: float = float(legacy_step[1]) if float(legacy_step[1]) > 0.0 else NAN
	var legacy_origin: Array = cs.get("origin", [0.0, 0.0])
	var legacy := {
		"ok": true,
		"p1": Vector2(float(legacy_origin[0]), float(legacy_origin[1])),
		"g1": Vector2.ZERO, "swapped": swapped,
		"sx": legacy_sx, "sy": legacy_sy,
	}
	if pts.size() < 2:
		return legacy
	var p1 := Geo.vec2(pts[0]["pixel"])
	var p2 := Geo.vec2(pts[1]["pixel"])
	var g1 := Geo.vec2(pts[0]["game"])
	var g2 := Geo.vec2(pts[1]["game"])
	var sx: float
	var sy: float
	if swapped:
		# 互换：游戏 X 与像素 Y 配对，游戏 Y 与像素 X 配对
		sx = (p2.y - p1.y) / (g2.x - g1.x) if absf(g2.x - g1.x) > 0.0001 else NAN
		sy = (p2.x - p1.x) / (g2.y - g1.y) if absf(g2.y - g1.y) > 0.0001 else NAN
	else:
		sx = (p2.x - p1.x) / (g2.x - g1.x) if absf(g2.x - g1.x) > 0.0001 else NAN
		sy = (p2.y - p1.y) / (g2.y - g1.y) if absf(g2.y - g1.y) > 0.0001 else NAN
	return {"ok": true, "p1": p1, "g1": g1, "sx": sx, "sy": sy, "swapped": swapped}


func _on_calib_confirmed() -> void:
	var game := Vector2(_calib_gx.value, _calib_gy.value)
	var pixel := Vector2(_calib_px.value, _calib_py.value)
	if _calib_edit_index >= 0:
		# 编辑模式：地图像素与游戏坐标都可改，映射自动随之更新
		var map_node := _current_map_node()
		var pts: Array = _current_map_data()["coordinate_system"].get("calibration_points", [])
		if map_node != null and _calib_edit_index < pts.size():
			_begin_mutation("修改标定点")
			var p: Dictionary = pts[_calib_edit_index]
			p["pixel"] = [pixel.x, pixel.y]
			p["game"] = [game.x, game.y]
			_commit_mutation()
			_refresh_coord_ui(map_node, map_node.map_data["coordinate_system"])  # 标记即时刷新
			_refresh_calib_list()
		_calib_edit_index = -1
	else:
		_add_calibration_point(pixel, game)


## 标定点列表「改坐标」：打开对话框并带入现有像素位置与游戏坐标
func _on_calib_edit(index: int) -> void:
	var pts: Array = _current_map_data()["coordinate_system"].get("calibration_points", [])
	if index < 0 or index >= pts.size():
		return
	_calib_edit_index = index
	var p: Dictionary = pts[index]
	var g := Geo.vec2(p.get("game", [0.0, 0.0]))
	var px := Geo.vec2(p.get("pixel", [0.0, 0.0]))
	_calib_px.set_value_no_signal(px.x)
	_calib_py.set_value_no_signal(px.y)
	_calib_gx.set_value_no_signal(g.x)
	_calib_gy.set_value_no_signal(g.y)
	_calib_dialog.title = "修改标定点"
	_calib_dialog.popup_centered()


## 新增标定点：两个标定点确定 地图↔游戏 坐标映射
func _add_calibration_point(pixel: Vector2, game: Vector2) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	if not cs.has("calibration_points"):
		cs["calibration_points"] = []
	_begin_mutation("添加标定点")
	cs["calibration_points"].append(Store.new_calibration_point(pixel, game))
	_commit_mutation()
	_refresh_coord_ui(map_node, cs)  # 标记/箭头即时刷新
	_refresh_calib_list()
	if cs["calibration_points"].size() >= 2:
		_set_status("两点标定完成：地图↔游戏坐标映射已生效")


func _on_del_calibration_point(index: int) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	var pts: Array = cs.get("calibration_points", [])
	if index < 0 or index >= pts.size():
		return
	_begin_mutation("删除标定点")
	pts.remove_at(index)
	_commit_mutation()
	_refresh_coord_ui(map_node, cs)  # 标记/箭头即时刷新；不足两点时箭头回退默认方向
	_refresh_calib_list()
	if pts.size() < 2:
		_set_status("标定点不足两个：坐标换算退回 原点/步长 模型")


func _refresh_coord_ui(map_node: MapNode, cs: Dictionary) -> void:
	_mark_readout_dirty()  # 坐标映射变更，读数需强制重算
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
	var map_node := _current_map_node()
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
		var edit_btn := Button.new()
		edit_btn.text = "改坐标"
		edit_btn.pressed.connect(_on_calib_edit.bind(i))
		row.add_child(edit_btn)
		row.add_child(_del_button(_on_del_calibration_point.bind(i)))
		_calib_box.add_child(row)


# ---------- 预览模式 ----------

func _on_mode_toggled(on: bool) -> void:
	_set_preview_mode(on)


func _set_preview_mode(on: bool) -> void:
	if preview_mode == on:
		return
	preview_mode = on
	_mode_btn.set_pressed_no_signal(on)
	_mode_btn.text = "编辑" if on else "预览"
	if on:
		_left_collapsed_before = _left_collapsed
		_left_collapsed = true  # 预览下左面板始终收起
	else:
		_left_collapsed = _left_collapsed_before
	_layout_panel_handles()  # 收起态/把手/toggle 显隐统一由布局函数管理
	camera.set_left_pan(false)
	_cancel_tool_progress()
	_clear_selection()
	_legend_list_active = false
	_rebuild_bottom_panel()
	_layout_bottom_panel()
	if on:
		_set_status("预览模式：滚轮缩放 / 左键或中键拖拽 / 右键旋转 / 点击绿色跳转标记导航（Esc 返回编辑）")
	else:
		_set_tool(Tool.SELECT)
		_rebuild_inspector()


## 预览下左键点击：命中跳转标记 → 导航；未命中 → 开始拖拽平移
func _on_preview_click(world_pos: Vector2) -> void:
	var comp := _pick_jump_component(world_pos)
	if comp != null:
		camera.set_left_pan(false)
		_goto_jump_target(comp.comp_data["jump"])
	else:
		camera.set_left_pan(true)


func _pick_jump_component(world_pos: Vector2) -> ComponentNode:
	var threshold := SELECT_THRESHOLD / maxf(camera.zoom.x, 0.0001)
	var best: ComponentNode = null
	var best_dist := threshold
	for map_node in map_nodes:
		for comp_node in map_node.component_nodes:
			if comp_node.comp_data.get("jump") == null:
				continue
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
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if preview_mode:
					_on_preview_click(get_global_mouse_position())
				else:
					_on_canvas_click(get_global_mouse_position(), mb)
			elif preview_mode:
				camera.set_left_pan(false)
			elif _dragging_comp:
				_comp_drag_end()
			elif _drag_region:
				_region_drag_end()
			elif _drag_origin or _drag_calib:
				_coord_drag_end()
			elif active_tool == Tool.FILL_BRUSH and _brush_drawing:
				_commit_brush()
	elif event is InputEventMouseMotion:
		_on_canvas_motion(get_global_mouse_position())
	elif event is InputEventKey and event.pressed:
		var key := event as InputEventKey
		var is_arrow: bool = key.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]
		if is_arrow and selected_node != null and not key.ctrl_pressed:
			_nudge_selected(key.keycode, key.shift_pressed)
		elif not key.echo and key.ctrl_pressed and key.keycode == KEY_S:
			_save_now()
		elif key.ctrl_pressed and key.shift_pressed and key.keycode == KEY_Z:
			_redo()
		elif key.ctrl_pressed and key.keycode == KEY_Y:
			_redo()
		elif key.ctrl_pressed and key.keycode == KEY_Z:
			_undo()
		elif not key.echo and key.keycode == KEY_DELETE:
			_delete_selected()
		elif not key.echo and key.keycode == KEY_ESCAPE:
			if preview_mode:
				_set_preview_mode(false)
			elif active_tool != Tool.SELECT:
				_set_tool(Tool.SELECT)
		elif not key.echo and (key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER) and active_tool == Tool.FILL_POLY:
			_finish_poly()


func _on_canvas_click(world_pos: Vector2, mb: InputEventMouseButton) -> void:
	var map_node := _current_map_node()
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
			_calib_edit_index = -1
			_calib_dialog.title = "标定坐标点"
			_calib_pending_pixel = local
			_calib_px.set_value_no_signal(local.x)
			_calib_py.set_value_no_signal(local.y)
			_calib_gx.set_value_no_signal(0.0)
			_calib_gy.set_value_no_signal(0.0)
			_calib_dialog.popup_centered()
		Tool.SELECT:
			_do_select(world_pos)


func _on_canvas_motion(world_pos: Vector2) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var local := map_node.to_local(world_pos)
	var layer := map_node.region_layer
	match active_tool:
		Tool.SELECT:
			if _dragging_comp:
				_comp_drag_to(world_pos)
			elif _drag_region:
				_region_drag_to(world_pos)
			elif _drag_origin or _drag_calib:
				_coord_drag_to(world_pos)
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


var _pick_cache_pos := Vector2.INF
var _pick_cache_zoom := 0.0
var _pick_cache_result: ComponentNode = null
var _readout_last_pos := Vector2.INF
var _readout_dirty := false  # 坐标映射变更（标定/互换/撤销等）后置脏，强制下一帧重算

func _mark_readout_dirty() -> void:
	_readout_dirty = true

func _update_coord_readout(world_pos: Vector2) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
	if not bool(cs.get("enabled", false)):
		return
	# 节流：鼠标未动且映射无变更时跳过（避免每帧字符串格式化 + dict 分配）
	if world_pos == _readout_last_pos and not _readout_dirty:
		return
	_readout_last_pos = world_pos
	_readout_dirty = false
	var local := map_node.to_local(world_pos)
	var game := _pixel_to_game(map_node, local)
	_set_status("坐标：(%0.1f, %0.1f)" % [game.x, game.y])


## 像素 → 游戏坐标：优先两点标定仿射映射，不足两个标定点退回 origin/step/axis 旧模型
func _pixel_to_game(map_node: MapNode, local: Vector2) -> Vector2:
	var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
	var m := _calib_mapping(cs)
	var d := local - (m["p1"] as Vector2)
	var g1 := m["g1"] as Vector2
	var sx: float = m["sx"]
	var sy: float = m["sy"]
	var swapped: bool = m["swapped"]
	var game := Vector2.ZERO
	if swapped:
		# 互换：游戏 X 取屏幕纵向分量，游戏 Y 取屏幕横向分量
		game.x = g1.x + d.y / sx if not is_nan(sx) else g1.x
		game.y = g1.y + d.x / sy if not is_nan(sy) else g1.y
	else:
		game.x = g1.x + d.x / sx if not is_nan(sx) else g1.x
		game.y = g1.y + d.y / sy if not is_nan(sy) else g1.y
	return game


## 游戏坐标 → 像素（跳转目标定位用）：与 _pixel_to_game 互逆
func _game_to_pixel(map_node: MapNode, game: Vector2) -> Vector2:
	var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
	var m := _calib_mapping(cs)
	var p1 := m["p1"] as Vector2
	var g1 := m["g1"] as Vector2
	var sx: float = m["sx"]
	var sy: float = m["sy"]
	var swapped: bool = m["swapped"]
	var d := game - g1
	if swapped:
		var dpy := d.x * sx if not is_nan(sx) else 0.0
		var dpx := d.y * sy if not is_nan(sy) else 0.0
		return p1 + Vector2(dpx, dpy)
	var dpx := d.x * sx if not is_nan(sx) else 0.0
	var dpy := d.y * sy if not is_nan(sy) else 0.0
	return p1 + Vector2(dpx, dpy)


func _game_to_local(map_node: MapNode, game_pos: Vector2) -> Vector2:
	var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
	if not bool(cs.get("enabled", false)):
		return game_pos  # 无坐标系统时按原始像素处理
	return _game_to_pixel(map_node, game_pos)


# ---------- 各工具动作 ----------

func _place_component_from_pending(local: Vector2) -> void:
	_begin_mutation("添加组件")
	var comp: Dictionary
	if not _pending_template.is_empty():
		comp = Store.component_from_template(_pending_template, local)
	else:
		comp = Store.new_component(local)
	_current_map_data()["components"].append(comp)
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
	_current_map_data()["regions"].append(Store.new_region("rect",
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
	_current_map_data()["regions"].append(Store.new_region("polygon",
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
	_current_map_data()["regions"].append(Store.new_region("brush",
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


func _do_select(world_pos: Vector2) -> void:
	_editing_template_id = ""
	# 0. 已选中区域的编辑手柄优先（必须在清空选中前判定）
	var handle := _region_handle_at(world_pos)
	if handle >= 0:
		_region_drag_start(handle)
		return
	# 1. 坐标系统手柄：原点 / 标定点（实时调参不进历史）
	var coord_handle := _coord_handle_at(world_pos)
	if coord_handle >= 0:
		_coord_drag_start(coord_handle)
		return
	# 1. 组件（跨全部地图，优先级最高）→ 两段式交互：
	#    第一次点击仅选中（本次按压禁用拖拽，防误拖）；
	#    再次按住已选中的组件才进入拖动
	var comp := _pick_component(world_pos)
	var was_selected: bool = comp != null and selected_node == comp
	_clear_selection()
	if comp != null:
		comp.selected = true
		selected_node = comp
		if comp.parent_map != null:
			_focus_map(comp.parent_map.map_id())
		if was_selected:
			_comp_drag_start(world_pos)
		_rebuild_inspector()
		return
	# 2. 区域（跨全部地图，后画的在上层）
	for i in range(map_nodes.size() - 1, -1, -1):
		var n := map_nodes[i]
		var region: Dictionary = n.region_layer.region_at(n.to_local(world_pos))
		if not region.is_empty():
			selected_region = region
			_selected_region_map = n
			n.region_layer.selected_id = String(region["id"])
			n.region_layer.queue_redraw()
			_focus_map(n.map_id())
			_rebuild_inspector()
			return
	# 3. 地图背景命中 → 聚焦该地图
	var hit := _pick_map_at(world_pos)
	if hit != null:
		_focus_map(hit.map_id())
	_rebuild_inspector()


# ---------- 组件拖动 ----------

func _comp_drag_start(world_pos: Vector2) -> void:
	_dragging_comp = true
	_drag_moved = false
	_drag_start_world = world_pos
	_begin_mutation("移动组件")


func _comp_drag_to(world_pos: Vector2) -> void:
	if selected_node == null or not is_instance_valid(selected_node) or selected_node.parent_map == null:
		return
	var local := selected_node.parent_map.to_local(world_pos)
	selected_node.comp_data["position"] = [local.x, local.y]
	selected_node.position = local
	if not _drag_moved and world_pos.distance_to(_drag_start_world) * camera.zoom.x > 4.0:
		_drag_moved = true


func _comp_drag_end() -> void:
	if not _dragging_comp:
		return
	_dragging_comp = false
	if _drag_moved:
		_commit_mutation()
		_rebuild_inspector()


# ---------- 坐标手柄拖拽（原点 / 标定点） ----------

## 世界坐标命中坐标系统手柄：0=原点，>=1 = 标定点下标+1，-1 未命中
func _coord_handle_at(world_pos: Vector2) -> int:
	var map_node := _current_map_node()
	if map_node == null:
		return -1
	var cs: Dictionary = map_node.map_data.get("coordinate_system", {})
	if not bool(cs.get("enabled", false)):
		return -1
	var radius := 12.0 / maxf(camera.zoom.x, 0.0001)
	var local := map_node.to_local(world_pos)
	if local.distance_to(map_node.coord_overlay.origin) <= radius:
		return 0
	var pts: Array = cs.get("calibration_points", [])
	for i in pts.size():
		if local.distance_to(Geo.vec2((pts[i] as Dictionary).get("pixel", [0.0, 0.0]))) <= radius:
			return i + 1
	return -1


func _coord_drag_start(handle: int) -> void:
	_drag_origin = handle == 0
	_drag_calib = handle >= 1
	_drag_calib_index = handle - 1
	# 原点/步长属于实时调参，与 SpinBox 一致不进撤销历史


func _coord_drag_to(world_pos: Vector2) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var cs: Dictionary = map_node.map_data["coordinate_system"]
	var local := map_node.to_local(world_pos)
	if _drag_origin:
		cs["origin"] = [local.x, local.y]
	elif _drag_calib:
		var pts: Array = cs.get("calibration_points", [])
		if _drag_calib_index < 0 or _drag_calib_index >= pts.size():
			return
		(pts[_drag_calib_index] as Dictionary)["pixel"] = [local.x, local.y]
		_refresh_coord_ui(map_node, cs)  # 映射由两点自动更新
	_refresh_coord_ui(map_node, cs)


func _coord_drag_end() -> void:
	_drag_origin = false
	_drag_calib = false


# ---------- 区域几何编辑 ----------

## 世界坐标下命中选中区域的编辑手柄：rect 返回 0(a)/1(b)，polygon 返回顶点下标，未命中 -1
func _region_handle_at(world_pos: Vector2) -> int:
	if selected_region.is_empty() or _selected_region_map == null or not is_instance_valid(_selected_region_map):
		return -1
	var kind := String(selected_region.get("kind", ""))
	if kind != "rect" and kind != "polygon":
		return -1
	var radius := 10.0 / maxf(camera.zoom.x, 0.0001)
	var local := _selected_region_map.to_local(world_pos)
	var data: Dictionary = selected_region["data"]
	if kind == "rect":
		if local.distance_to(Geo.vec2(data.get("a", [0.0, 0.0]))) <= radius:
			return 0
		if local.distance_to(Geo.vec2(data.get("b", [0.0, 0.0]))) <= radius:
			return 1
		return -1
	var pts := Geo.arr_to_points(data.get("points", []))
	for i in pts.size():
		if local.distance_to(pts[i]) <= radius:
			return i
	return -1


func _region_drag_start(handle_index: int) -> void:
	_drag_region = true
	_drag_region_index = handle_index
	_drag_region_kind = String(selected_region.get("kind", ""))
	_drag_region_moved = false
	_drag_start_world = get_global_mouse_position()
	_begin_mutation("编辑区域")


func _region_drag_to(world_pos: Vector2) -> void:
	if selected_region.is_empty() or _selected_region_map == null or not is_instance_valid(_selected_region_map):
		return
	var local := _selected_region_map.to_local(world_pos)
	var data: Dictionary = selected_region["data"]
	if _drag_region_kind == "rect":
		data["a" if _drag_region_index == 0 else "b"] = [local.x, local.y]
	else:
		var pts: Array = data["points"]
		pts[_drag_region_index] = [local.x, local.y]
	if not _drag_region_moved and world_pos.distance_to(_drag_start_world) * camera.zoom.x > 4.0:
		_drag_region_moved = true
	_selected_region_map.region_layer.queue_redraw()


func _region_drag_end() -> void:
	if not _drag_region:
		return
	_drag_region = false
	if _drag_region_moved:
		_commit_mutation()


## 多边形选中时：在最长边中点插入一个顶点（可撤销）
func _region_insert_vertex() -> void:
	if selected_region.is_empty() or String(selected_region.get("kind", "")) != "polygon":
		return
	var arr: Array = selected_region["data"].get("points", [])
	if arr.size() < 3:
		return
	var pts := Geo.arr_to_points(arr)
	var best_i := 0
	var best_len := -1.0
	for i in pts.size():
		var edge_len := pts[i].distance_to(pts[(i + 1) % pts.size()])
		if edge_len > best_len:
			best_len = edge_len
			best_i = i
	var mid := (pts[best_i] + pts[(best_i + 1) % pts.size()]) * 0.5
	_begin_mutation("插入顶点")
	arr.insert(best_i + 1, [mid.x, mid.y])
	_commit_mutation()
	if _selected_region_map != null and is_instance_valid(_selected_region_map):
		_selected_region_map.region_layer.queue_redraw()


# ---------- 参考图 ----------

func _refresh_ref_list() -> void:
	if _ref_box == null:
		return
	for child in _ref_box.get_children():
		_ref_box.remove_child(child)
		child.queue_free()
	var refs: Array = _current_map_data().get("reference_images", [])
	if refs.is_empty():
		var empty := Label.new()
		empty.text = "（无背景图层）"
		empty.modulate = Color(1, 1, 1, 0.5)
		_ref_box.add_child(empty)
		return
	# 倒序显示：数组越靠后越在上层 → 数组尾（最顶层）显示在列表第一行，
	# 与常见图层面板一致（顶部=顶层）。↑/↓ 仍绑定数组下标，语义不变
	var n := refs.size()
	for row_i in n:
		var i := n - 1 - row_i
		var ref: Dictionary = refs[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var up_btn := Button.new()
		up_btn.text = "↑"
		up_btn.custom_minimum_size = Vector2(26, 0)
		up_btn.tooltip_text = "图层上移（显示在最上层）"
		up_btn.pressed.connect(_on_ref_move.bind(i, 1))
		row.add_child(up_btn)
		var down_btn := Button.new()
		down_btn.text = "↓"
		down_btn.custom_minimum_size = Vector2(26, 0)
		down_btn.tooltip_text = "图层下移（显示在最底层）"
		down_btn.pressed.connect(_on_ref_move.bind(i, -1))
		row.add_child(down_btn)
		var name_btn := Button.new()
		# 优先显示导入时的原始文件名；旧数据无 name 字段回退哈希路径的文件名
		var disp_name := String(ref.get("name", ""))
		if disp_name == "":
			disp_name = String(ref.get("path", "")).get_file()
		name_btn.text = "图层%d: %s" % [row_i + 1, disp_name]
		name_btn.tooltip_text = "选中该背景图层（在右侧编辑属性）（列表顶部=最顶层）"
		name_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_btn.pressed.connect(_on_ref_edit.bind(i))
		row.add_child(name_btn)
		var vis_btn := Button.new()
		vis_btn.text = "隐藏" if bool(ref.get("visible", true)) else "显示"
		vis_btn.pressed.connect(_on_ref_toggle_visible.bind(i))
		row.add_child(vis_btn)
		row.add_child(_del_button(_on_ref_delete.bind(i)))
		_ref_box.add_child(row)


func _on_ref_edit(index: int) -> void:
	var refs: Array = _current_map_data().get("reference_images", [])
	if index < 0 or index >= refs.size():
		return
	_clear_selection()
	_selected_ref_id = String(refs[index]["id"])
	_rebuild_inspector()


func _on_ref_toggle_visible(index: int) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var refs: Array = _current_map_data().get("reference_images", [])
	if index < 0 or index >= refs.size():
		return
	var ref: Dictionary = refs[index]
	ref["visible"] = not bool(ref.get("visible", true))
	var spr := map_node.ref_sprite_by_id(String(ref["id"]))
	if spr != null:
		spr.visible = bool(ref["visible"])
	_refresh_ref_list()


func _on_ref_delete(index: int) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var refs: Array = _current_map_data().get("reference_images", [])
	if index < 0 or index >= refs.size():
		return
	var ref_id := String(refs[index]["id"])
	_begin_mutation("删除参考图")
	refs.remove_at(index)
	_commit_mutation()
	map_node.rebuild_reference_images()
	_refresh_ref_list()
	if _selected_ref_id == ref_id:
		_clear_selection()
		_rebuild_inspector()


## 背景图层上移/下移：交换 reference_images 顺序（数组越靠后越在上层）
func _on_ref_move(index: int, dir: int) -> void:
	var refs: Array = _current_map_data().get("reference_images", [])
	var j: int = index + dir
	if j < 0 or j >= refs.size():
		return
	_begin_mutation("调整背景图层顺序")
	var item: Dictionary = refs[index]
	refs.remove_at(index)
	refs.insert(j, item)
	_commit_mutation()
	_selected_ref_id = String(item["id"])  # 选中跟随移动的图层
	var map_node := _current_map_node()
	if map_node != null:
		map_node.rebuild_reference_images()
	_refresh_ref_list()
	_rebuild_inspector()


func _selected_ref_data() -> Dictionary:
	var refs: Array = _current_map_data().get("reference_images", [])
	for r: Dictionary in refs:
		if String(r["id"]) == _selected_ref_id:
			return r
	_selected_ref_id = ""
	return {}


func _sync_ref_sprite(ref: Dictionary) -> void:
	var map_node := _current_map_node()
	if map_node == null:
		return
	var spr := map_node.ref_sprite_by_id(String(ref["id"]))
	if spr == null:
		return
	spr.position = Geo.vec2(ref.get("position", [0.0, 0.0]))
	spr.rotation = float(ref.get("rotation", 0.0))
	spr.scale = Vector2.ONE * float(ref.get("scale", 1.0))
	spr.modulate = Color(1.0, 1.0, 1.0, float(ref.get("opacity", 0.5)))
	spr.visible = bool(ref.get("visible", true))


# ---------- 检查器：参考图 ----------

func _build_ref_inspector() -> void:
	var ref := _selected_ref_data()
	if ref.is_empty():
		_inspector_box.add_child(_hint_label("背景图层不存在"))
		return
	var title := Label.new()
	var disp_name2910 := String(ref.get("name", ""))
	if disp_name2910 == "":
		disp_name2910 = String(ref.get("path", "")).get_file()
	title.text = "背景图层（%s）" % disp_name2910
	title.add_theme_font_size_override("font_size", _fs(18))
	_inspector_box.add_child(title)

	_section_header_into(_inspector_box, "透明度")
	var opacity_slider := HSlider.new()
	opacity_slider.min_value = 0.0
	opacity_slider.max_value = 1.0
	opacity_slider.step = 0.01
	opacity_slider.value = float(ref.get("opacity", 0.5))
	opacity_slider.custom_minimum_size = Vector2(0, 24)
	opacity_slider.value_changed.connect(_on_ref_opacity_changed)
	_inspector_box.add_child(opacity_slider)

	_section_header_into(_inspector_box, "位置")
	var pos: Array = ref.get("position", [0.0, 0.0])
	var pos_row := HBoxContainer.new()
	for axis in 2:
		var spin := SpinBox.new()
		spin.min_value = -100000.0
		spin.max_value = 100000.0
		spin.value = float(pos[axis])
		spin.value_changed.connect(_on_ref_pos_changed.bind(axis))
		pos_row.add_child(spin)
	_inspector_box.add_child(pos_row)

	_section_header_into(_inspector_box, "旋转°")
	var rot_spin := SpinBox.new()
	rot_spin.min_value = -360.0
	rot_spin.max_value = 360.0
	rot_spin.value = rad_to_deg(float(ref.get("rotation", 0.0)))
	rot_spin.value_changed.connect(_on_ref_rot_changed)
	_inspector_box.add_child(rot_spin)

	_section_header_into(_inspector_box, "缩放")
	var scale_spin := SpinBox.new()
	scale_spin.min_value = 0.05
	scale_spin.max_value = 8.0
	scale_spin.step = 0.05
	scale_spin.value = float(ref.get("scale", 1.0))
	scale_spin.value_changed.connect(_on_ref_scale_changed)
	_inspector_box.add_child(scale_spin)

	_inspector_box.add_child(_hint_label("透明度/位置/旋转/缩放实时生效，不进撤销历史"))


func _selected_ref_or_null() -> Variant:
	var ref := _selected_ref_data()
	return null if ref.is_empty() else ref


func _on_ref_opacity_changed(value: float) -> void:
	var ref: Variant = _selected_ref_or_null()
	if ref == null:
		return
	(ref as Dictionary)["opacity"] = value
	_sync_ref_sprite(ref as Dictionary)


func _on_ref_pos_changed(value: float, axis: int) -> void:
	var ref: Variant = _selected_ref_or_null()
	if ref == null:
		return
	(ref as Dictionary)["position"][axis] = value
	_sync_ref_sprite(ref as Dictionary)


func _on_ref_rot_changed(value_deg: float) -> void:
	var ref: Variant = _selected_ref_or_null()
	if ref == null:
		return
	(ref as Dictionary)["rotation"] = deg_to_rad(value_deg)
	_sync_ref_sprite(ref as Dictionary)


func _on_ref_scale_changed(value: float) -> void:
	var ref: Variant = _selected_ref_or_null()
	if ref == null:
		return
	(ref as Dictionary)["scale"] = value
	_sync_ref_sprite(ref as Dictionary)


func _on_ref_delete_selected() -> void:
	var refs: Array = _current_map_data().get("reference_images", [])
	for i in refs.size():
		if String((refs[i] as Dictionary)["id"]) == _selected_ref_id:
			_on_ref_delete(i)
			return


## 点在哪张地图的背景范围内（从后往前，后建的在上）
func _pick_map_at(world_pos: Vector2) -> MapNode:
	# 命中区域 = 地图内容包围盒（底图/占位 ∪ 参考图 ∪ 组件），而不是只有底图矩形；
	# 多张地图重叠时返回**视觉最上层**（z_index 大者优先，同 z 取数组序靠后者），
	# 与所见一致——此前按数组序遍历，聚焦地图 z 置顶后点重叠区会切到错误的地图
	var best: MapNode = null
	for n in map_nodes:
		if not _map_content_rect(n).has_point(n.to_local(world_pos)):
			continue
		if best == null or n.z_index > best.z_index \
				or (n.z_index == best.z_index and map_nodes.find(n) > map_nodes.find(best)):
			best = n
	return best


## 地图内容包围盒（局部坐标）：底图/占位 ∪ 参考图 ∪ 组件
func _map_content_rect(n: MapNode) -> Rect2:
	var rect := Rect2(Vector2.ZERO, n.bg_size)
	for c in n.ref_layer.get_children():
		if c is Sprite2D and (c as Sprite2D).texture != null:
			var spr := c as Sprite2D
			var sz: Vector2 = spr.texture.get_size() * spr.scale
			rect = rect.expand(spr.position)
			rect = rect.expand(spr.position + sz)
	for cn in n.component_nodes:
		rect = rect.expand(cn.position)
		rect = rect.expand(cn.position + Vector2(48.0, 48.0))
	return rect


func _arr_of_points(pts: PackedVector2Array) -> Array:
	return Geo.points_to_arr(pts)


# ---------- 跳转组件 ----------

func _on_jump_toggled(on: bool) -> void:
	if selected_node == null:
		return
	_begin_mutation("设置跳转")
	if on:
		selected_node.comp_data["jump"] = {
			"dimension_id": String(_current_dim_data().get("id", "")),
			"map_id": current_map_id,
			"position": [0.0, 0.0],
		}
	else:
		selected_node.comp_data["jump"] = null
	_commit_mutation()
	selected_node.refresh_visual()
	_rebuild_inspector()


func _on_jump_dim_selected(index: int) -> void:
	if selected_node == null or index < 0 or index >= _jump_dim_ids.size():
		return
	var jump: Variant = selected_node.comp_data.get("jump")
	if jump == null:
		return
	var dim_id := String(_jump_dim_ids[index])
	var dim := _find_dim_by_id(dim_id)
	var map_id := ""
	var maps: Array = dim.get("maps", [])
	if not maps.is_empty():
		map_id = String((maps[0] as Dictionary)["id"])
	_begin_mutation("修改跳转目标维度")
	(jump as Dictionary)["dimension_id"] = dim_id
	(jump as Dictionary)["map_id"] = map_id
	_commit_mutation()
	_rebuild_inspector()


func _on_jump_map_selected(index: int) -> void:
	if selected_node == null or index < 0 or index >= _jump_map_ids.size():
		return
	var jump: Variant = selected_node.comp_data.get("jump")
	if jump == null:
		return
	_begin_mutation("修改跳转目标地图")
	(jump as Dictionary)["map_id"] = String(_jump_map_ids[index])
	_commit_mutation()
	_rebuild_inspector()


func _on_jump_pos_changed(value: float, axis: int) -> void:
	# 跳转目标坐标实时应用，不进撤销历史（与组件位置一致）
	if selected_node == null or not is_instance_valid(selected_node):
		return
	var jump: Variant = selected_node.comp_data.get("jump")
	if jump == null:
		return
	(jump as Dictionary)["position"][axis] = value


## 相机平滑飞往目标地图的指定游戏坐标
func _goto_jump_target(jump: Dictionary) -> void:
	var dim := _find_dim_by_id(String(jump.get("dimension_id", "")))
	if dim.is_empty():
		_set_status("跳转失败：目标维度不存在")
		return
	var map_id := String(jump.get("map_id", ""))
	var map_data := {}
	for m: Dictionary in dim.get("maps", []):
		if String(m["id"]) == map_id:
			map_data = m
			break
	if map_data.is_empty():
		_set_status("跳转失败：目标地图不存在")
		return
	# 切换维度/地图并重建场景
	var dims: Array = project_data.get("dimensions", [])
	for i in dims.size():
		if String((dims[i] as Dictionary)["id"]) == String(dim["id"]):
			current_dim_index = i
			break
	current_map_id = map_id
	_refresh_all()
	var map_node := _current_map_node()
	if map_node == null:
		return
	var local := _game_to_local(map_node, Geo.vec2(jump.get("position", [0.0, 0.0])))
	_fly_camera_to(map_node.to_global(local))
	_set_status("跳转至「%s」" % String(map_data.get("name", "")))


func _fly_camera_to(world_pos: Vector2) -> void:
	camera._finish_zoom_anim()  # 停掉缩放锚点动画，避免与飞行互相拉扯
	var target := world_pos + _visible_center_offset_world()
	var tw := create_tween()
	tw.tween_property(camera, "global_position", target, 0.6) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)


## 面板遮挡补偿：返回"视口中心 → 未被面板遮挡区域中心"的偏移（世界坐标，
## 含 zoom 与视图旋转）。跳转目标会被放在该可见区域的中心，而不是被
## 左右面板/底部面板压住的屏幕中心。
func _visible_center_offset_world() -> Vector2:
	var vp := get_viewport().get_visible_rect().size
	var x0 := 0.0 if _left_collapsed else _left_panel_width_eff()
	var x1 := vp.x if _right_collapsed else vp.x - _right_panel_width_eff()
	var y0 := 56.0  # 顶栏下缘
	var y1 := vp.y - 32.0 - (0.0 if _bottom_collapsed else _bottom_h)
	if x1 - x0 <= 1.0 or y1 - y0 <= 1.0:
		return Vector2.ZERO  # 可见区退化（面板几乎占满），不补偿
	var rect_center := Vector2((x0 + x1) * 0.5, (y0 + y1) * 0.5)
	var d_screen := vp * 0.5 - rect_center
	return (d_screen / camera.zoom).rotated(camera.rotation)


func _find_dim_by_id(dim_id: String) -> Dictionary:
	for d: Dictionary in project_data.get("dimensions", []):
		if String(d["id"]) == dim_id:
			return d
	return {}


# ---------- 选择 ----------

func _clear_selection() -> void:
	if selected_node != null and is_instance_valid(selected_node):
		selected_node.selected = false
	selected_node = null
	if not selected_region.is_empty() and _selected_region_map != null and is_instance_valid(_selected_region_map):
		_selected_region_map.region_layer.selected_id = ""
		_selected_region_map.region_layer.queue_redraw()
	selected_region = {}
	_selected_region_map = null
	_selected_ref_id = ""
	_bottom_sel_id = ""


func _select_by_id(comp_id: String) -> void:
	_editing_template_id = ""
	for map_node in map_nodes:
		for comp_node in map_node.component_nodes:
			if String(comp_node.comp_data["id"]) == comp_id:
				comp_node.selected = true
				selected_node = comp_node
				if comp_node.parent_map != null:
					_focus_map(comp_node.parent_map.map_id())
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

	if _legend_list_active:
		_build_legend_list_inspector()
		return
	if not _editing_template_id.is_empty() and not _template_by_id(_editing_template_id).is_empty():
		_build_template_editor()
	elif selected_node != null and is_instance_valid(selected_node):
		_build_component_inspector()
	elif not selected_region.is_empty():
		_build_region_inspector()
	elif not _selected_ref_id.is_empty():
		_build_ref_inspector()
	elif not _bottom_sel_id.is_empty() and _build_bottom_region_inspector():
		pass  # 底部面板区域（区域不存在时函数内部清 id 并返回 false 落到默认提示）
	elif not selected_region.is_empty():
		pass
	else:
		_inspector_box.add_child(_hint_label(
			"未选中对象\n\n选择工具下左键点击组件或区域进行编辑；\n点击地图背景可聚焦该地图（重叠时置顶）。"))


func _build_component_inspector() -> void:
	var comp: Dictionary = selected_node.comp_data

	var title := Label.new()
	title.text = "组件"
	title.add_theme_font_size_override("font_size", _fs(18))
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
		_inspector_box.add_child(_text_row(texts, i))
	var add_text_btn := Button.new()
	add_text_btn.text = "+ 添加文本"
	add_text_btn.pressed.connect(_add_text)
	_inspector_box.add_child(add_text_btn)

	_section_header_into(_inspector_box, "图标")
	var icons: Array = comp.get("icons", [])
	for i in icons.size():
		_inspector_box.add_child(_icon_row(icons, i))
	var add_icon_btn := Button.new()
	var lib_btn := Button.new()
	lib_btn.text = "+ 从图标库选择"
	lib_btn.tooltip_text = "从项目图标库选择（导入过的图标会自动入库）"
	lib_btn.pressed.connect(_open_icon_lib.bind("comp"))
	_inspector_box.add_child(lib_btn)
	add_icon_btn.text = "+ 从文件添加（选图片）"
	add_icon_btn.pressed.connect(_open_file_dialog.bind("icon_add"))
	_inspector_box.add_child(add_icon_btn)

	_section_header_into(_inspector_box, "所属模板")
	var tpl_ids: Array = []
	var tpl_opt := OptionButton.new()
	tpl_opt.add_item("（未绑定）")
	var cur_idx := 0
	var tid: Variant = comp.get("template_id")  # 旧实例为 null：修复前放置的组件没有来源记录
	for i in (project_data.get("templates", []) as Array).size():
		var t: Dictionary = project_data["templates"][i]
		tpl_ids.append(String(t["id"]))
		tpl_opt.add_item(String(t.get("name", "模板")))
		if tid != null and String(tid) == String(t["id"]):
			cur_idx = i + 1
	tpl_opt.select(cur_idx)
	tpl_opt.tooltip_text = "绑定后，模板编辑里的「同步」会更新此组件"
	tpl_opt.item_selected.connect(_on_comp_tpl_selected.bind(comp, tpl_ids))
	_inspector_box.add_child(tpl_opt)
	var sync_one_btn := Button.new()
	sync_one_btn.text = "从此模板同步内容"
	sync_one_btn.tooltip_text = "立即把绑定模板的内容应用到该组件（保留位置与跳转；缩放/悬停注释/内容跟随模板）"
	sync_one_btn.pressed.connect(_on_sync_from_template.bind(comp))
	_inspector_box.add_child(sync_one_btn)

	_build_jump_editor(comp)
	_build_tooltip_editor(comp)


## 悬停注释编辑：注释内容与组件元素同构（文字/图标/分隔线）
## 悬停注释编辑：有序元素流（文本/图标/换行/分隔线），可调顺序与对齐
func _build_tooltip_editor(comp: Dictionary) -> void:
	_section_header_into(_inspector_box, "悬停注释")
	_inspector_box.add_child(_hint_label("鼠标悬停在组件上时放大 1.25 倍并显示注释"))
	var tip: Variant = comp.get("tooltip")
	var has_els := false
	if tip != null:
		has_els = not (_tip_elements(tip as Dictionary) as Array).is_empty()
	if not has_els:
		_inspector_box.add_child(_tip_add_buttons(comp))
		return
	var t: Dictionary = tip
	var els: Array = _tip_elements(t)

	# 背景颜色 + 对齐
	_section_header_into(_inspector_box, "注释·样式")
	var style_row := HBoxContainer.new()
	style_row.add_theme_constant_override("separation", 8)
	var bg_btn := ColorPickerButton.new()
	var bg_stored := String(t.get("background_color", ""))
	bg_btn.color = Color(bg_stored) if bg_stored != "" else Color(1.0, 1.0, 1.0, 0.96)
	bg_btn.custom_minimum_size = Vector2(48, 28)
	bg_btn.tooltip_text = "背景颜色"
	bg_btn.color_changed.connect(_on_tip_bg_color_changed.bind(comp))
	style_row.add_child(bg_btn)
	var align_opt := OptionButton.new()
	align_opt.add_item("左对齐")
	align_opt.add_item("居中")
	align_opt.add_item("右对齐")
	align_opt.select({"left": 0, "center": 1, "right": 2}.get(String(t.get("align", "left")), 0))
	align_opt.item_selected.connect(_on_tip_align_selected.bind(comp))
	style_row.add_child(align_opt)
	_inspector_box.add_child(style_row)

	# 有序元素列表
	_section_header_into(_inspector_box, "注释·内容（↑↓ 调整顺序）")
	for i in els.size():
		_inspector_box.add_child(_tip_element_row(els, i))
	_inspector_box.add_child(_tip_add_buttons(comp))

	_inspector_box.add_child(_del_button(_on_tooltip_remove.bind(comp)))


func _tip_add_buttons(comp: Dictionary) -> HBoxContainer:
	var add_row := HBoxContainer.new()
	add_row.add_theme_constant_override("separation", 4)
	for kind in ["text", "icon", "newline", "separator"]:
		var b := Button.new()
		b.text = _tip_kind_label(kind)
		b.pressed.connect(_on_tip_add_clicked.bind(kind, comp))
		add_row.add_child(b)
	return add_row


func _tip_kind_label(kind: String) -> String:
	match kind:
		"text":
			return "+ 文本"
		"icon":
			return "+ 图标"
		"newline":
			return "+ 换行"
		"separator":
			return "+ 分隔线"
	return kind


func _on_tip_add_clicked(kind: String, comp: Dictionary) -> void:
	if kind == "icon":
		if selected_node == null:
			return
		_open_icon_lib("tip")
		return
	_begin_mutation("添加注释元素")
	_ensure_tooltip(comp)["elements"].append(Store.new_tip_element(kind))
	_commit_mutation()
	_after_mutation()
	_refresh_hover_card()


## 有序元素行：按类型给行内控件 + 上移/下移/删除
func _tip_element_row(els: Array, index: int) -> Control:
	var item: Dictionary = els[index]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	match String(item.get("type", "text")):
		"text":
			var edit := LineEdit.new()
			edit.text = String(item.get("content", ""))
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.text_submitted.connect(_on_text_submitted.bind(els, index))
			row.add_child(edit)
			var size_spin := SpinBox.new()
			size_spin.min_value = 1.0
			size_spin.max_value = 72.0
			size_spin.value = float(item.get("font_size", 16))
			size_spin.custom_minimum_size = Vector2(52, 0)
			size_spin.tooltip_text = "文字大小"
			size_spin.value_changed.connect(_on_tip_text_size_changed.bind(els, index))
			row.add_child(size_spin)
			var color_btn := ColorPickerButton.new()
			color_btn.color = Color(String(item.get("color", "#ffffff")))
			color_btn.custom_minimum_size = Vector2(36, 24)
			color_btn.tooltip_text = "文字颜色"
			color_btn.color_changed.connect(_on_tip_text_color_changed.bind(els, index))
			row.add_child(color_btn)
		"icon":
			var path_label := Label.new()
			var file_name := String(item.get("path", "")).get_file()
			path_label.text = file_name if file_name != "" else "（未设置）"
			path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			path_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			row.add_child(path_label)
			var change_btn := Button.new()
			change_btn.text = "换图"
			change_btn.pressed.connect(_on_tip_icon_replace.bind(els, index))
			row.add_child(change_btn)
		"newline":
			var lbl := Label.new()
			lbl.text = "换行"
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(lbl)
		"separator":
			var lbl2 := Label.new()
			lbl2.text = "分隔线"
			row.add_child(lbl2)
			var len_spin := SpinBox.new()
			len_spin.min_value = 60.0
			len_spin.max_value = 600.0
			len_spin.value = float(item.get("length", 120.0))
			len_spin.custom_minimum_size = Vector2(64, 0)
			len_spin.tooltip_text = "长度"
			len_spin.value_changed.connect(_on_tip_sep_changed.bind("length", els, index))
			row.add_child(len_spin)
			var w_spin := SpinBox.new()
			w_spin.min_value = 1.0
			w_spin.max_value = 20.0
			w_spin.value = float(item.get("width", 2.0))
			w_spin.custom_minimum_size = Vector2(48, 0)
			w_spin.tooltip_text = "粗细"
			w_spin.value_changed.connect(_on_tip_sep_changed.bind("width", els, index))
			row.add_child(w_spin)
			var sep_color_btn := ColorPickerButton.new()
			sep_color_btn.color = Color(String(item.get("color", "#000000")))
			sep_color_btn.custom_minimum_size = Vector2(36, 24)
			sep_color_btn.tooltip_text = "分隔线颜色"
			sep_color_btn.color_changed.connect(_on_tip_sep_color_changed.bind(els, index))
			row.add_child(sep_color_btn)
	var up_btn := _mini_btn("↑", "上移")
	up_btn.pressed.connect(_tip_move.bind(els, index, -1))
	row.add_child(up_btn)
	var down_btn := _mini_btn("↓", "下移")
	down_btn.pressed.connect(_tip_move.bind(els, index, 1))
	row.add_child(down_btn)
	row.add_child(_del_button(_tip_del.bind(els, index)))
	return row


func _mini_btn(text: String, tip_text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip_text
	b.custom_minimum_size = Vector2(28, 0)
	return b


func _on_tip_align_selected(idx: int, comp: Dictionary) -> void:
	_ensure_tooltip(comp)["align"] = ["left", "center", "right"][idx]
	_refresh_hover_card()


func _on_tip_sep_changed(value: float, field: String, els: Array, index: int) -> void:
	els[index][field] = value
	_refresh_hover_card()


func _on_tip_sep_color_changed(color: Color, els: Array, index: int) -> void:
	els[index]["color"] = color.to_html(false)
	_refresh_hover_card()


func _tip_move(els: Array, index: int, dir: int) -> void:
	var j := index + dir
	if j < 0 or j >= els.size():
		return
	_begin_mutation("调整注释顺序")
	var item: Dictionary = els[index]
	els.remove_at(index)
	els.insert(j, item)
	_commit_mutation()
	_after_mutation()
	_refresh_hover_card()


func _tip_del(els: Array, index: int) -> void:
	_begin_mutation("删除注释元素")
	els.remove_at(index)
	_commit_mutation()
	_after_mutation()
	_refresh_hover_card()


func _refresh_hover_card() -> void:
	if _hovered_comp != null and is_instance_valid(_hovered_comp):
		_rebuild_tip_card()

func _on_tip_text_size_changed(value: float, items: Array, index: int) -> void:
	items[index]["font_size"] = int(value)
	_rebuild_tip_card()


func _on_tip_text_color_changed(color: Color, items: Array, index: int) -> void:
	items[index]["color"] = color.to_html(false)
	_rebuild_tip_card()


## 背景颜色实时应用（仅当该组件正被悬停时卡片可见）
func _on_tip_bg_color_changed(color: Color, comp: Dictionary) -> void:
	_ensure_tooltip(comp)["background_color"] = color.to_html(true)
	if _hovered_comp != null and is_instance_valid(_hovered_comp) \
			and _hovered_comp.comp_data == comp:
		_apply_tip_card_style(comp)


## 把注释的背景颜色应用到卡片样式；未设置时用默认深色
func _apply_tip_card_style(comp: Dictionary) -> void:
	var sb := _tip_card.get_theme_stylebox("panel") as StyleBoxFlat
	if sb == null:
		return
	var tip: Variant = comp.get("tooltip")
	var c := String((tip as Dictionary).get("background_color", "")) if tip != null else ""
	sb.bg_color = Color(c) if c != "" else Color(1.0, 1.0, 1.0, 0.96)


func _ensure_tooltip(comp: Dictionary) -> Dictionary:
	if comp.get("tooltip") == null:
		comp["tooltip"] = {"elements": [], "align": "left", "background_color": ""}
	var t: Dictionary = comp["tooltip"]
	_tip_elements(t)  # 旧分组结构惰性迁移为 elements
	return t


func _on_tooltip_remove(comp: Dictionary) -> void:
	_begin_mutation("移除注释")
	comp["tooltip"] = null
	_commit_mutation()
	_after_mutation()


func _on_tip_icon_replace(items: Array, index: int) -> void:
	_tip_icon_items = items
	_tip_icon_index = index
	_open_file_dialog("tip_icon_replace")


func _on_comp_tpl_selected(idx: int, comp: Dictionary, tpl_ids: Array) -> void:
	_begin_mutation("绑定模板")
	comp["template_id"] = null if idx == 0 else tpl_ids[idx - 1]
	_commit_mutation()
	_after_mutation()
	if idx == 0:
		_set_status("已解除模板绑定")
	else:
		_set_status("已绑定模板（模板编辑里点「同步」可更新此组件）")


## 把绑定模板的内容应用到单个组件（就地替换数组元素）
func _on_sync_from_template(comp: Dictionary) -> void:
	_rebind_legacy_templates()
	var tid: Variant = comp.get("template_id")
	if tid == null or String(tid) == "":
		_set_status("该组件未绑定模板：先在上方下拉选择模板")
		return
	var tpl := _template_by_id(String(tid))
	if tpl.is_empty():
		_set_status("绑定的模板已不存在")
		return
	_begin_mutation("从模板同步")
	var new_c: Dictionary = tpl.duplicate(true)
	new_c["id"] = String(comp["id"])
	new_c["template_id"] = String(tid)
	new_c["position"] = comp.get("position", [0.0, 0.0])  # 位置实例私有
	new_c["jump"] = comp.get("jump")  # 跳转目标实例私有
	# 缩放/悬停注释/文本/图标等内容全部跟随模板
	if not _replace_comp_dict(comp, new_c):
		_commit_mutation()
		_set_status("同步失败：组件数据引用失效")
		return
	_commit_mutation()
	_refresh_all()
	_select_by_id(String(new_c["id"]))  # 数据字典已替换，重新选中以回绑检查器
	_set_status("已从模板同步内容")


## 按引用在项目数据中替换组件字典（同引用才算命中）
func _replace_comp_dict(old_comp: Dictionary, new_comp: Dictionary) -> bool:
	for dim: Dictionary in project_data.get("dimensions", []):
		for m: Dictionary in dim.get("maps", []):
			var comps: Array = m.get("components", [])
			for i in comps.size():
				if is_same(comps[i], old_comp):
					comps[i] = new_comp
					return true
	return false


func _build_jump_editor(comp: Dictionary) -> void:
	_section_header_into(_inspector_box, "跳转")
	var jump: Variant = comp.get("jump")
	var jump_check := CheckBox.new()
	jump_check.text = "启用跳转（通向另一张地图）"
	jump_check.button_pressed = jump != null
	jump_check.toggled.connect(_on_jump_toggled)
	_inspector_box.add_child(jump_check)
	if jump == null:
		return
	var j: Dictionary = jump

	_jump_dim_ids.clear()
	_inspector_box.add_child(_hint_label("目标维度"))
	var dim_opt := OptionButton.new()
	var jump_dim_idx := -1
	for i in (project_data.get("dimensions", []) as Array).size():
		var d: Dictionary = project_data["dimensions"][i]
		_jump_dim_ids.append(String(d["id"]))
		dim_opt.add_item(String(d.get("name", "维度")))
		if String(d["id"]) == String(j.get("dimension_id", "")):
			jump_dim_idx = i
	dim_opt.select(jump_dim_idx)
	dim_opt.item_selected.connect(_on_jump_dim_selected)
	_inspector_box.add_child(dim_opt)

	_jump_map_ids.clear()
	_inspector_box.add_child(_hint_label("目标地图"))
	var map_opt := OptionButton.new()
	var jump_map_idx := -1
	var target_dim := _find_dim_by_id(String(j.get("dimension_id", "")))
	for i in (target_dim.get("maps", []) as Array).size():
		var m: Dictionary = target_dim["maps"][i]
		_jump_map_ids.append(String(m["id"]))
		map_opt.add_item(String(m.get("name", "地图")))
		if String(m["id"]) == String(j.get("map_id", "")):
			jump_map_idx = i
	map_opt.select(jump_map_idx)
	map_opt.item_selected.connect(_on_jump_map_selected)
	_inspector_box.add_child(map_opt)

	_inspector_box.add_child(_hint_label("目标位置（目标地图的游戏坐标）"))
	var pos_row := HBoxContainer.new()
	var pos: Array = j.get("position", [0.0, 0.0])
	for axis in 2:
		var spin := SpinBox.new()
		spin.min_value = -1000000.0
		spin.max_value = 1000000.0
		spin.value = float(pos[axis])
		spin.value_changed.connect(_on_jump_pos_changed.bind(axis))
		pos_row.add_child(spin)
	_inspector_box.add_child(pos_row)

	var goto_btn := Button.new()
	goto_btn.text = "前往目标"
	goto_btn.pressed.connect(_goto_jump_target.bind(j))
	_inspector_box.add_child(goto_btn)


func _build_region_inspector() -> void:
	var region: Dictionary = selected_region

	var title := Label.new()
	title.text = "区域（%s）" % String(region.get("kind", "?"))
	title.add_theme_font_size_override("font_size", _fs(18))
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

	var kind := String(region.get("kind", ""))
	if kind == "rect":
		_inspector_box.add_child(_hint_label("拖动区域上的两个白色角点调整大小"))
	elif kind == "polygon":
		_inspector_box.add_child(_hint_label("拖动白色圆点移动顶点"))
		var insert_btn := Button.new()
		insert_btn.text = "+ 在最长边中点插入顶点"
		insert_btn.pressed.connect(_region_insert_vertex)
		_inspector_box.add_child(insert_btn)


## 组件文本行：内容 + 位置 X/Y + 字号 + 颜色（位置/字号/颜色实时生效，不进历史）
## 组件文本行：两行布局——内容/位置/字号/颜色 + 描边/阴影（实时生效，不进历史）
func _text_row(items: Array, index: int) -> Control:
	var item: Dictionary = items[index]
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	var edit := LineEdit.new()
	edit.text = String(item.get("content", ""))
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_submitted.connect(_on_text_submitted.bind(items, index))
	row.add_child(edit)
	for axis in 2:
		var pos_spin := SpinBox.new()
		pos_spin.min_value = -2000.0
		pos_spin.max_value = 2000.0
		var off: Array = item.get("offset", [0.0, 24.0])
		pos_spin.value = float(off[axis])
		pos_spin.custom_minimum_size = Vector2(56, 0)
		pos_spin.tooltip_text = "位置 X" if axis == 0 else "位置 Y"
		pos_spin.value_changed.connect(_on_text_offset_changed.bind(axis, items, index))
		row.add_child(pos_spin)
	var size_spin := SpinBox.new()
	size_spin.min_value = 1.0
	size_spin.max_value = 72.0
	size_spin.value = float(item.get("font_size", 16))
	size_spin.custom_minimum_size = Vector2(52, 0)
	size_spin.tooltip_text = "文字大小"
	size_spin.value_changed.connect(_on_text_size_changed.bind(items, index))
	row.add_child(size_spin)
	var color_btn := ColorPickerButton.new()
	color_btn.color = Color(String(item.get("color", "#ffffff")))
	color_btn.custom_minimum_size = Vector2(36, 24)
	color_btn.tooltip_text = "文字颜色"
	color_btn.color_changed.connect(_on_text_color_changed.bind(items, index))
	row.add_child(color_btn)
	row.add_child(_del_button(_on_del_text.bind(items, index)))
	box.add_child(row)

	# 第二行：描边（开关/颜色/粗细） + 阴影（开关/颜色/偏移）
	var style_row := HBoxContainer.new()
	style_row.add_theme_constant_override("separation", 4)
	var outline_check := CheckBox.new()
	outline_check.text = "描边"
	outline_check.button_pressed = bool(item.get("outline_enabled", true))
	outline_check.toggled.connect(_on_text_outline_toggled.bind(items, index))
	style_row.add_child(outline_check)
	var outline_color := ColorPickerButton.new()
	outline_color.color = Color(String(item.get("outline_color", "#000000d9")))
	outline_color.custom_minimum_size = Vector2(36, 24)
	outline_color.tooltip_text = "描边颜色"
	outline_color.color_changed.connect(_on_text_outline_color_changed.bind(items, index))
	style_row.add_child(outline_color)
	var outline_spin := SpinBox.new()
	outline_spin.min_value = 0.0
	outline_spin.max_value = 32.0
	outline_spin.value = float(item.get("outline_size", 4))
	outline_spin.custom_minimum_size = Vector2(48, 0)
	outline_spin.tooltip_text = "描边粗细"
	outline_spin.value_changed.connect(_on_text_outline_size_changed.bind(items, index))
	style_row.add_child(outline_spin)
	var shadow_check := CheckBox.new()
	shadow_check.text = "阴影"
	shadow_check.button_pressed = bool(item.get("shadow_enabled", false))
	shadow_check.toggled.connect(_on_text_shadow_toggled.bind(items, index))
	style_row.add_child(shadow_check)
	var shadow_color := ColorPickerButton.new()
	shadow_color.color = Color(String(item.get("shadow_color", "#00000080")))
	shadow_color.custom_minimum_size = Vector2(36, 24)
	shadow_color.tooltip_text = "阴影颜色"
	shadow_color.color_changed.connect(_on_text_shadow_color_changed.bind(items, index))
	style_row.add_child(shadow_color)
	for axis in 2:
		var soff_spin := SpinBox.new()
		soff_spin.min_value = -50.0
		soff_spin.max_value = 50.0
		var soff: Array = item.get("shadow_offset", [2.0, 2.0])
		soff_spin.value = float(soff[axis])
		soff_spin.custom_minimum_size = Vector2(48, 0)
		soff_spin.tooltip_text = "阴影偏移 X" if axis == 0 else "阴影偏移 Y"
		soff_spin.value_changed.connect(_on_text_shadow_offset_changed.bind(axis, items, index))
		style_row.add_child(soff_spin)
	box.add_child(style_row)
	return box


func _on_text_offset_changed(value: float, axis: int, items: Array, index: int) -> void:
	var off: Array = items[index].get("offset", [0.0, 24.0])
	off[axis] = value
	items[index]["offset"] = off
	_refresh_text_visual()


func _on_text_size_changed(value: float, items: Array, index: int) -> void:
	items[index]["font_size"] = int(value)
	_refresh_text_visual()

func _on_text_color_changed(color: Color, items: Array, index: int) -> void:
	items[index]["color"] = color.to_html(false)
	_refresh_text_visual()


func _refresh_text_visual() -> void:
	if selected_node != null and is_instance_valid(selected_node):
		selected_node.refresh_visual()


func _on_text_outline_toggled(on: bool, items: Array, index: int) -> void:
	items[index]["outline_enabled"] = on
	_refresh_text_visual()


func _on_text_outline_color_changed(color: Color, items: Array, index: int) -> void:
	items[index]["outline_color"] = color.to_html(true)  # 8 位含 alpha（描边/阴影常带透明度）
	_refresh_text_visual()


func _on_text_outline_size_changed(value: float, items: Array, index: int) -> void:
	items[index]["outline_size"] = int(value)
	_refresh_text_visual()


func _on_text_shadow_toggled(on: bool, items: Array, index: int) -> void:
	items[index]["shadow_enabled"] = on
	_refresh_text_visual()


func _on_text_shadow_color_changed(color: Color, items: Array, index: int) -> void:
	items[index]["shadow_color"] = color.to_html(true)
	_refresh_text_visual()


func _on_text_shadow_offset_changed(value: float, axis: int, items: Array, index: int) -> void:
	var soff: Array = items[index].get("shadow_offset", [2.0, 2.0])
	soff[axis] = value
	items[index]["shadow_offset"] = soff
	_refresh_text_visual()
## 图标行：第一个图标为主图标（锚点），之后为副图标。
## 主图标可旋转；副图标可自定义偏移/旋转/是否随主图标旋转。注释图标保持单行
func _icon_row(items: Array, index: int, for_tip := false) -> Control:
	var item: Dictionary = items[index]
	var is_main := index == 0
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	var tag := Label.new()
	tag.text = "主" if is_main else "副"
	tag.custom_minimum_size = Vector2(24, 0)
	tag.tooltip_text = "主图标：图标组锚点，可旋转" if is_main else "副图标：偏移相对主图标；可旋转；可跟随主图标旋转"
	row.add_child(tag)
	var path_label := Label.new()
	var file_name := String(item.get("path", "")).get_file()
	path_label.text = file_name if file_name != "" else "（未设置）"
	path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(path_label)
	if not for_tip:
		var scale_spin := SpinBox.new()
		scale_spin.min_value = 0.0  # 0 = 隐藏图标（sprite.scale 为零不渲染）
		scale_spin.max_value = 8.0
		scale_spin.step = 0.05
		scale_spin.value = float(item.get("scale", 1.0))
		scale_spin.custom_minimum_size = Vector2(60, 0)
		scale_spin.tooltip_text = "图标缩放"
		scale_spin.value_changed.connect(_on_icon_scale_changed.bind(items, index))
		row.add_child(scale_spin)
	var change_btn := Button.new()
	change_btn.text = "换图"
	if for_tip:
		change_btn.pressed.connect(_on_tip_icon_replace.bind(items, index))
	else:
		change_btn.pressed.connect(_on_change_icon.bind(items, index))
	row.add_child(change_btn)
	row.add_child(_del_button(_on_del_icon.bind(items, index)))
	box.add_child(row)

	if for_tip:
		return box

	# 属性行：旋转；副图标另有偏移 XY 与跟随开关
	var prop_row := HBoxContainer.new()
	prop_row.add_theme_constant_override("separation", 4)
	var rot_spin := SpinBox.new()
	rot_spin.min_value = -180.0
	rot_spin.max_value = 180.0
	rot_spin.step = 1.0
	rot_spin.value = float(item.get("rotation", 0.0))
	rot_spin.custom_minimum_size = Vector2(64, 0)
	rot_spin.tooltip_text = "旋转（度）"
	rot_spin.value_changed.connect(_on_icon_rotation_changed.bind(items, index))
	prop_row.add_child(rot_spin)
	if not is_main:
		for axis in 2:
			var off_spin := SpinBox.new()
			off_spin.min_value = -2000.0
			off_spin.max_value = 2000.0
			var off: Array = item.get("offset", [0.0, 0.0])
			off_spin.value = float(off[axis])
			off_spin.custom_minimum_size = Vector2(60, 0)
			off_spin.tooltip_text = "偏移 X（相对主图标）" if axis == 0 else "偏移 Y（相对主图标）"
			off_spin.value_changed.connect(_on_icon_offset_changed.bind(axis, items, index))
			prop_row.add_child(off_spin)
		var follow_check := CheckBox.new()
		follow_check.text = "随主图标旋转"
		follow_check.button_pressed = bool(item.get("follow_rotation", true))
		follow_check.toggled.connect(_on_icon_follow_toggled.bind(items, index))
		prop_row.add_child(follow_check)
	box.add_child(prop_row)
	return box


func _on_icon_scale_changed(value: float, items: Array, index: int) -> void:
	items[index]["scale"] = value
	_refresh_icon_visual()


func _refresh_icon_visual() -> void:
	if selected_node != null and is_instance_valid(selected_node):
		selected_node.refresh_visual()


func _on_icon_rotation_changed(value: float, items: Array, index: int) -> void:
	items[index]["rotation"] = value
	_refresh_icon_visual()


func _on_icon_offset_changed(value: float, axis: int, items: Array, index: int) -> void:
	var off: Array = items[index].get("offset", [0.0, 0.0])
	off[axis] = value
	items[index]["offset"] = off
	_refresh_icon_visual()


func _on_icon_follow_toggled(on: bool, items: Array, index: int) -> void:
	items[index]["follow_rotation"] = on
	_refresh_icon_visual()



func _on_text_submitted(new_text: String, items: Array, index: int) -> void:
	_begin_mutation("修改文本")
	items[index]["content"] = new_text
	_commit_mutation()
	_after_mutation()
	_refresh_hover_card()


func _on_del_text(items: Array, index: int) -> void:
	_begin_mutation("删除文本")
	items.remove_at(index)
	_commit_mutation()
	_after_mutation()


func _on_change_icon(items: Array, index: int) -> void:
	_icon_replace_items = items
	_icon_replace_index = index
	_open_file_dialog("icon_replace")


func _on_del_icon(items: Array, index: int) -> void:
	_begin_mutation("删除图标")
	items.remove_at(index)
	_commit_mutation()
	_after_mutation()



func _add_text() -> void:
	if selected_node == null:
		return
	_begin_mutation("添加文本")
	selected_node.comp_data["texts"].append(Store.new_text_item("新文本"))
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
	_current_map_data()["components"].append(copy)
	_commit_mutation()
	_refresh_all()
	_select_by_id(String(copy["id"]))


func _delete_selected() -> void:
	# Delete 键：优先删组件，其次删区域，最后删参考图
	if selected_node != null:
		var target_id := String(selected_node.comp_data["id"])
		_begin_mutation("删除组件")
		var comps: Array = _current_map_data()["components"]
		for i in comps.size():
			if String(comps[i]["id"]) == target_id:
				comps.remove_at(i)
				break
		_commit_mutation()
		_refresh_all()
	elif not selected_region.is_empty():
		_delete_selected_region()
	elif not _selected_ref_id.is_empty():
		_on_ref_delete_selected()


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
	# 区域可能在非当前地图上，从其所属地图删除
	var regions: Array
	if _selected_region_map != null and is_instance_valid(_selected_region_map):
		regions = _selected_region_map.map_data["regions"]
	else:
		regions = _current_map_data()["regions"]
	for i in regions.size():
		if String(regions[i]["id"]) == target_id:
			regions.remove_at(i)
			break
	_commit_mutation()
	_clear_selection()
	_after_mutation()


# ---------- 方向键移动 ----------

func _nudge_selected(keycode: int, shift: bool) -> void:
	if selected_node == null or not is_instance_valid(selected_node):
		return
	var step := 10.0 if shift else 1.0
	var d := Vector2.ZERO
	match keycode:
		KEY_LEFT:
			d = Vector2(-step, 0.0)
		KEY_RIGHT:
			d = Vector2(step, 0.0)
		KEY_UP:
			d = Vector2(0.0, -step)
		KEY_DOWN:
			d = Vector2(0.0, step)
	if d == Vector2.ZERO:
		return
	if not _nudge_pending:
		_begin_mutation("方向键移动组件")
		_nudge_pending = true
	var pos: Array = selected_node.comp_data["position"]
	pos[0] = float(pos[0]) + d.x
	pos[1] = float(pos[1]) + d.y
	selected_node.position = Geo.vec2(pos)
	_nudge_idle = 0.0


func _nudge_commit() -> void:
	if not _nudge_pending:
		return
	_commit_mutation()
	_nudge_pending = false
	_nudge_idle = 0.0


# ---------- 撤销 / 重做 ----------

## 提交前同步：把现场（含未走历史的改动，如坐标启停/实时位置）并入当前历史节点，
## 保证撤销不会把这类改动一并回退
func _begin_mutation(_action_name: String) -> void:
	if _nudge_pending:
		_nudge_commit()  # 方向键移动先落一条历史，避免污染新快照基线
	if _history_index >= 0 and _history_index < _history.size():
		_history[_history_index] = project_data.duplicate(true)


## 提交：把当前（已就地修改的）数据压入历史栈
func _commit_mutation() -> void:
	_mark_readout_dirty()
	_history = _history.slice(0, _history_index + 1)
	_history.append(project_data.duplicate(true))
	_history_index = _history.size() - 1


func has_undo() -> bool:
	return _history_index > 0


func has_redo() -> bool:
	return _history_index < _history.size() - 1


func _undo() -> void:
	_mark_readout_dirty()
	if not has_undo():
		return
	_history_index -= 1
	_apply_snapshot(_history[_history_index].duplicate(true))


func _redo() -> void:
	_mark_readout_dirty()
	if not has_redo():
		return
	_history_index += 1
	_apply_snapshot(_history[_history_index].duplicate(true))


## 仅撤销/重做路径使用：应用历史快照并整场重建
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
	_rebuild_bottom_panel()
	_rebuild_inspector()
	_rebuild_tip_card()


# ---------- 文件 ----------

func _open_file_dialog(purpose: String) -> void:
	_file_purpose = purpose
	if _file_dialog == null:
		_file_dialog = FilePicker.new()  # 自绘对话框：拼音排序 + 图片预览 + 不被埋
		_file_dialog.set_filters(PackedStringArray([
			"*.png ; PNG 图片",
			"*.jpg, *.jpeg ; JPG 图片",
			"*.webp ; WebP 图片",
		]))
		_file_dialog.file_selected.connect(_on_file_selected)
		add_child(_file_dialog)
	_file_dialog.open_dialog()


func _on_file_selected(path: String) -> void:
	match _file_purpose:
		"dim_background":
			var rel2 := Store.import_image(project_id, path)
			if rel2 == "":
				push_error("维度背景导入失败：%s" % path)
				return
			_current_dim_data()["background"]["image"] = rel2
			_refresh_all()
		"ref_add":
			var rel7 := Store.import_image(project_id, path)
			if rel7 == "":
				push_error("参考图导入失败：%s" % path)
				return
			var map_node := _current_map_node()
			if map_node == null:
				return
			_begin_mutation("添加参考图")
			if not map_node.map_data.has("reference_images"):
				map_node.map_data["reference_images"] = []
			var ref := Store.new_reference_image(rel7)
			ref["name"] = path.get_file()  # 原始文件名（导入后项目内为去重哈希名，仅显示用）
			map_node.map_data["reference_images"].append(ref)
			_commit_mutation()
			map_node.rebuild_reference_images()
			_refresh_ref_list()
			_clear_selection()
			_selected_ref_id = String(ref["id"])
			_rebuild_inspector()
			_set_status("参考图已添加：右侧可调透明度/位置/缩放/旋转")
		"icon_add":
			if selected_node == null:
				return
			var rel3 := Store.import_image(project_id, path)
			if rel3 == "":
				push_error("图标导入失败：%s" % path)
				return
			_begin_mutation("添加图标")
			selected_node.comp_data["icons"].append(Store.new_icon_item(rel3))
			_commit_mutation()
			Store.upsert_icon_library(project_data, rel3)  # 自动入库
			_after_mutation()
		"icon_replace":
			var rel4 := Store.import_image(project_id, path)
			if rel4 == "":
				push_error("图标导入失败：%s" % path)
				return
			_begin_mutation("更换图标")
			_icon_replace_items[_icon_replace_index]["path"] = rel4
			_commit_mutation()
			_after_mutation()
		"tip_icon_add":
			if selected_node == null:
				return
			var rel5 := Store.import_image(project_id, path)
			if rel5 == "":
				push_error("注释图标导入失败：%s" % path)
				return
			_begin_mutation("添加注释图标")
			var tip_el := Store.new_tip_element("icon")
			tip_el["path"] = rel5
			_ensure_tooltip(selected_node.comp_data)["elements"].append(tip_el)
			_commit_mutation()
			Store.upsert_icon_library(project_data, rel5)  # 自动入库
			_after_mutation()
			_refresh_hover_card()
		"tpl_icon_add":
			var tpl_i := _template_by_id(_editing_template_id)
			if tpl_i.is_empty():
				return
			var rel7 := Store.import_image(project_id, path)
			if rel7 == "":
				push_error("模板图标导入失败：%s" % path)
				return
			_begin_mutation("模板添加图标")
			tpl_i["icons"].append(Store.new_icon_item(rel7))
			_commit_mutation()
			Store.upsert_icon_library(project_data, rel7)  # 自动入库
			_after_mutation()
		"lib_add":
			var rel8 := Store.import_image(project_id, path)
			if rel8 == "":
				push_error("图标库导入失败：%s" % path)
				return
			Store.upsert_icon_library(project_data, rel8)
			Store.save_project(project_id, project_data)  # 立即落库（对话框打开期间不依赖编辑器保存）
			_refresh_icon_lib()
		"region_img_add":
			var rel9 := Store.import_image(project_id, path)
			if rel9 == "":
				push_error("区域图片导入失败：%s" % path)
				return
			var region9 := _bottom_region_by_id(_bottom_sel_id)
			if region9.is_empty():
				return
			_begin_mutation("添加区域图片")
			(region9["items"] as Array).append({"type": "image", "path": rel9,
				"scale": 1.0, "row": _bottom_next_row(region9)})
			_commit_mutation()
			Store.upsert_icon_library(project_data, rel9)
			_after_mutation()
		"tip_icon_replace":
			var rel6 := Store.import_image(project_id, path)
			if rel6 == "":
				push_error("注释图标导入失败：%s" % path)
				return
			_begin_mutation("更换注释图标")
			_tip_icon_items[_tip_icon_index]["path"] = rel6
			_commit_mutation()
			_after_mutation()


# ---------- 保存 / 返回 ----------

## 导出当前项目为 .gmproj 包（project.json + assets 打包）
func _on_export_project() -> void:
	_save_now()
	var proj_name := String(project_data.get("meta", {}).get("name", "项目"))
	_export_dialog.save_dialog("%s.gmproj" % proj_name)


func _on_export_path_selected(dest: String) -> void:
	if Store.export_project(project_id, dest):
		_set_status("项目已导出：%s" % dest)
	else:
		_set_status("导出失败：无法写入目标文件")


func _save_now() -> void:
	if project_data.is_empty():
		return
	if Store.save_project(project_id, project_data):
		title_label.text = "%s（已保存）" % String(project_data["meta"].get("name", "项目"))


func _back_to_menu() -> void:
	_save_now()
	get_tree().change_scene_to_file(MAIN_MENU_SCENE)


# ---------- 数据访问 ----------

func _current_dim_data() -> Dictionary:
	var dims: Array = project_data.get("dimensions", [])
	if dims.is_empty():
		return {}
	if current_dim_index < 0 or current_dim_index >= dims.size():
		current_dim_index = 0
	return dims[current_dim_index]


func _current_map_data() -> Dictionary:
	var dim := _current_dim_data()
	if dim.is_empty():
		return {}
	var maps: Array = dim.get("maps", [])
	for m: Dictionary in maps:
		if String(m["id"]) == current_map_id:
			return m
	if not maps.is_empty():
		current_map_id = String((maps[0] as Dictionary)["id"])
		return maps[0]
	current_map_id = ""
	return {}


func _current_map_node() -> MapNode:
	var map_id := current_map_id
	for node in map_nodes:
		if node.map_id() == map_id:
			return node
	return map_nodes[0] if not map_nodes.is_empty() else null


func _region_layer() -> RegionLayer:
	var map_node := _current_map_node()
	return map_node.region_layer if map_node != null else null


# ---------- 底部面板（图文/图例区域，可折叠、可分区调宽） ----------

func _build_bottom_panel() -> void:
	_bottom_panel = PanelContainer.new()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)

	_bottom_header = HBoxContainer.new()
	_bottom_header.add_theme_constant_override("separation", 6)
	_bottom_collapse_btn = Button.new()
	_bottom_collapse_btn.focus_mode = Control.FOCUS_NONE
	_bottom_collapse_btn.pressed.connect(_on_bottom_collapse_toggled)
	_bottom_header.add_child(_bottom_collapse_btn)
	_bottom_add_text_region_btn = Button.new()
	_bottom_add_text_region_btn.text = "+ 图文区域"
	_bottom_add_text_region_btn.tooltip_text = "在底部面板添加一个图文区域（文字 + 图片）"
	_bottom_add_text_region_btn.pressed.connect(_on_bottom_add_region.bind("text_image"))
	_bottom_header.add_child(_bottom_add_text_region_btn)
	_bottom_add_legend_btn = Button.new()
	_bottom_add_legend_btn.text = "+ 图例区域"
	_bottom_add_legend_btn.tooltip_text = "添加图例区域：展示主图标 → 说明（预览下点图标可列出对应组件）"
	_bottom_add_legend_btn.pressed.connect(_on_bottom_add_region.bind("legend"))
	_bottom_header.add_child(_bottom_add_legend_btn)
	# 不用 autowrap 的 _hint_label：HBox 中 autowrap 的 Label min 宽度是单字，
	# 会被挤成竖排并把面板 min 高度撑爆（面板底边锚定，向下溢出窗口）
	var bottom_hint := Label.new()
	bottom_hint.text = "编辑：点击区域选中后右侧编辑；拖区域间隙调宽度"
	bottom_hint.modulate = Color(1.0, 1.0, 1.0, 0.7)
	bottom_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	bottom_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bottom_header.add_child(bottom_hint)
	v.add_child(_bottom_header)

	_bottom_regions_box = HBoxContainer.new()
	_bottom_regions_box.add_theme_constant_override("separation", 4)
	_bottom_regions_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_bottom_regions_box)

	_bottom_panel.add_child(v)
	_main_panel.add_child(_bottom_panel)
	_bottom_resize_handle = ColorRect.new()
	_bottom_resize_handle.color = Color(1.0, 1.0, 1.0, 0.12)
	_bottom_resize_handle.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	_bottom_resize_handle.gui_input.connect(_on_bottom_resize_input)
	_main_panel.add_child(_bottom_resize_handle)
	_bottom_collapsed = bool(Store.get_editor_setting("bottom_panel_collapsed", false))
	_rebuild_bottom_panel()


func _on_bottom_collapse_toggled() -> void:
	_bottom_collapsed = not _bottom_collapsed
	Store.set_editor_setting("bottom_panel_collapsed", _bottom_collapsed)
	_rebuild_bottom_panel()
	_layout_bottom_panel()


## 底部面板布局：贴在状态栏上方；编辑模式避让左右面板，预览全宽
func _layout_bottom_panel() -> void:
	if _bottom_panel == null:
		return
	var h := BOTTOM_H_COLLAPSED if _bottom_collapsed else _bottom_h
	_bottom_panel.anchor_left = 0.0
	_bottom_panel.anchor_top = 1.0
	_bottom_panel.anchor_right = 1.0
	_bottom_panel.anchor_bottom = 1.0
	# 边界与侧面板右/左边界严格同一条边（同一来源，含 min 宽撑大的实际值），
	# 不随占角开关变化——占角开关只控制侧面板是否向下延伸，不改变这条边的 x。
	# 侧面板收起时下面板占全宽
	var left_w := 0.0 if _left_collapsed else _left_panel_width_eff()
	var right_w := 0.0 if _right_collapsed else _right_panel_width_eff()
	_bottom_panel.offset_left = left_w
	_bottom_panel.offset_right = -right_w
	_bottom_panel.offset_bottom = -32.0
	_bottom_panel.offset_top = -32.0 - h
	# 高度拖拽条贴面板上缘（折叠时隐藏；预览下也可调高度）
	if _bottom_resize_handle != null and is_instance_valid(_bottom_resize_handle):
		_bottom_resize_handle.visible = not _bottom_collapsed
		_bottom_resize_handle.position = Vector2(_bottom_panel.position.x, _bottom_panel.position.y - 3.0)
		_bottom_resize_handle.size = Vector2(_bottom_panel.size.x, 6.0)


func _bottom_regions_data() -> Array:
	var map_data := _current_map_data()
	if map_data.is_empty():
		return []
	if not map_data.has("bottom_panel"):
		map_data["bottom_panel"] = Store.new_bottom_region_data()
	var regions: Array = (map_data["bottom_panel"] as Dictionary).get("regions", [])
	for r: Dictionary in regions:
		_migrate_bottom_region(r)
	return regions


## 旧图文区域数据迁移:texts/images 两数组 → 统一有序 items(按行合并,行内
## 文本在前图片在后;旧 offset 数据按每 40px 纵向 ≈ 一行折算)。幂等。
func _migrate_bottom_region(region: Dictionary) -> void:
	if String(region.get("type", "")) != "text_image" or region.has("items"):
		return
	var texts: Array = region.get("texts", [])
	var images: Array = region.get("images", [])
	var rows := {}
	for t: Dictionary in texts:
		var r: int = _bottom_row_of(t)
		if not rows.has(r):
			rows[r] = true
	for img in images:
		var r2: int = _bottom_row_of(img)
		if not rows.has(r2):
			rows[r2] = true
	var sorted_rows: Array = rows.keys()
	sorted_rows.sort()
	var items: Array = []
	for r: int in sorted_rows:
		for t: Dictionary in texts:
			if _bottom_row_of(t) != r:
				continue
			var it: Dictionary = {"type": "text", "row": r, "content": String(t.get("content", "")),
				"font_size": int(t.get("font_size", 16)), "color": String(t.get("color", "#ffffff"))}
			if t.has("id"):
				it["id"] = t["id"]
			items.append(it)
		for img in images:
			if _bottom_row_of(img) != r:
				continue
			var it2: Dictionary = {"type": "image", "row": r,
				"path": _bottom_image_path(img), "scale": _bottom_image_scale(img)}
			items.append(it2)
	region["items"] = items
	region.erase("texts")
	region.erase("images")


func _bottom_region_by_id(region_id: String) -> Dictionary:
	if region_id == "":
		return {}
	for r: Dictionary in _bottom_regions_data():
		if String(r.get("id", "")) == region_id:
			return r
	return {}


func _bottom_regions_avail(region_count: int = -1) -> float:
	# 区域行可用内容宽：与 _layout_bottom_panel 的边界公式一致（同一条边，
	# 含收起侧不占宽）。稳定来源，禁止用 regions_box.size.x（正反馈加宽）
	var n := region_count if region_count >= 0 else _bottom_regions_data().size()
	var vp_w: float = get_viewport().get_visible_rect().size.x
	var left_w := 0.0 if _left_collapsed else _left_panel_width_eff()
	var right_w := 0.0 if _right_collapsed else _right_panel_width_eff()
	var panel_w: float = maxf(vp_w - left_w - right_w, 200.0)
	return maxf(panel_w - 40.0 - 6.0 * float(n - 1), 200.0)


func _rebuild_bottom_panel() -> void:
	if _bottom_panel == null:
		return
	_bottom_collapse_btn.text = "▸ 展开底部面板" if _bottom_collapsed else "▾ 收起底部面板"
	var edit_visible: bool = not preview_mode and not _bottom_collapsed
	_bottom_add_text_region_btn.visible = edit_visible
	_bottom_add_legend_btn.visible = edit_visible
	for c in _bottom_regions_box.get_children():
		_bottom_regions_box.remove_child(c)
		c.queue_free()
	if _bottom_collapsed:
		return
	var regions: Array = _bottom_regions_data()
	if regions.is_empty():
		var empty := Label.new()
		empty.text = "（底部面板为空：用上方按钮添加图文/图例区域）" if not preview_mode else "（无内容）"
		empty.modulate = Color(1, 1, 1, 0.5)
		_bottom_regions_box.add_child(empty)
		return
	# avail 必须用稳定来源（与 _layout_bottom_panel 的边界公式完全一致，含收起侧
	# 不占宽）。用 regions_box.size.x 会形成正反馈：区域 min 宽总和 = avail + 分隔
	# 条/间距 > avail → 撑大面板 → 下次 rebuild 用更大的 size → 每次点击/重建加宽
	var avail: float = _bottom_regions_avail(regions.size())
	var total_ratio := 0.0
	for r: Dictionary in regions:
		total_ratio += maxf(float(r.get("ratio", 1.0)), BOTTOM_REGION_MIN_RATIO)
	if total_ratio <= 0.0:
		total_ratio = 1.0
	for i in regions.size():
		var region: Dictionary = regions[i]
		if i > 0:
			_bottom_regions_box.add_child(_make_bottom_divider(i))
		_bottom_regions_box.add_child(_make_bottom_region_panel(region,
			avail * maxf(float(region.get("ratio", 1.0)), BOTTOM_REGION_MIN_RATIO) / total_ratio))


## 区域间的分隔条：拖拽调整相邻两区域宽度（实时写数据，不进历史）
func _make_bottom_divider(index: int) -> Control:
	var h := ColorRect.new()
	h.color = Color(1.0, 1.0, 1.0, 0.15)
	h.custom_minimum_size = Vector2(6, 0)
	h.size_flags_vertical = Control.SIZE_EXPAND_FILL
	h.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	h.gui_input.connect(_on_bottom_divider_input.bind(index))
	return h


func _on_bottom_divider_input(event: InputEvent, index: int) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()  # 分隔条上的点击不穿透画布
		if (event as InputEventMouseButton).pressed:
			var regions := _bottom_regions_data()
			if index < 1 or index >= regions.size():
				return
			_bottom_drag_idx = index
			_bottom_drag_x = (_bottom_regions_box.get_global_transform() * (event as InputEventMouseButton).position).x
			_bottom_drag_pair = Vector2(
				float((regions[index - 1] as Dictionary).get("ratio", 1.0)),
				float((regions[index] as Dictionary).get("ratio", 1.0)))
		elif _bottom_drag_idx >= 0:
			_bottom_drag_idx = -1
			Store.save_project(project_id, project_data)  # 拖拽结束落盘（同面板宽度，实时调参不进历史）
			_rebuild_bottom_panel()  # 拖拽中不重建（保指针捕获），松开校准一次
	elif event is InputEventMouseMotion and _bottom_drag_idx >= 0:
		# 鼠标拖出分隔条后松开，release 不会送达本控件 → _bottom_drag_idx 会卡住，
		# 之后鼠标每次划过分隔条都会触发一次拖拽（表现为"经过就加宽"）。
		# 双保险：motion 时必须仍按着左键；_process 兜底清除。
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_bottom_drag_idx = -1
			Store.save_project(project_id, project_data)
			return
		var gx: float = (_bottom_regions_box.get_global_transform() * (event as InputEventMouseMotion).position).x
		_bottom_apply_drag(_bottom_drag_idx, gx - _bottom_drag_x)


## 拖拽核心（独立成方法便于测试）：保持两区域 ratio 和不变，最小宽度钳制。
## 拖拽中禁止 _rebuild_bottom_panel——重建会销毁正在捕获指针的分隔条，
## 后续 motion 不再送达，拖一下就卡死（"区域无法调整宽度"的根因）。
## 改为直接更新两侧 panel 的最小宽度做实时视觉反馈。
func _bottom_apply_drag(index: int, dx: float) -> void:
	var regions := _bottom_regions_data()
	if index < 1 or index >= regions.size():
		return
	var box_w := maxf(_bottom_regions_avail(), 320.0)
	var pair_sum: float = _bottom_drag_pair.x + _bottom_drag_pair.y
	var r_left: float = clampf(_bottom_drag_pair.x + dx / box_w, BOTTOM_REGION_MIN_RATIO, pair_sum - BOTTOM_REGION_MIN_RATIO)
	var left: Dictionary = regions[index - 1]
	var right: Dictionary = regions[index]
	left["ratio"] = r_left
	right["ratio"] = pair_sum - r_left
	# 直接更新两侧 panel 宽度（children = [panel, divider, panel, ...]，panel_i = i*2）
	var total := 0.0
	for r: Dictionary in regions:
		total += maxf(float(r.get("ratio", 1.0)), BOTTOM_REGION_MIN_RATIO)
	var avail: float = _bottom_regions_avail()
	var ci_l := _bottom_regions_box.get_child((index - 1) * 2) as Control
	var ci_r := _bottom_regions_box.get_child(index * 2) as Control
	ci_l.custom_minimum_size.x = avail * maxf(float(left.get("ratio", 1.0)), BOTTOM_REGION_MIN_RATIO) / total
	ci_r.custom_minimum_size.x = avail * maxf(float(right.get("ratio", 1.0)), BOTTOM_REGION_MIN_RATIO) / total


func _make_bottom_region_panel(region: Dictionary, width: float) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(maxf(width, 60.0), 0)
	panel.clip_contents = true
	panel.tooltip_text = "点击选中区域（右侧编辑）" if not preview_mode else ""
	# 内容内边距（默认 stylebox 边距为 0，内容会贴边）
	var pad := StyleBoxFlat.new()
	pad.bg_color = Color(1, 1, 1, 0.03)
	pad.content_margin_left = 10.0
	pad.content_margin_right = 10.0
	pad.content_margin_top = 8.0
	pad.content_margin_bottom = 8.0
	panel.add_theme_stylebox_override("panel", pad)
	var selected: bool = String(region.get("id", "")) == _bottom_sel_id
	if selected:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.05)
		sb.border_color = Color(0.4, 0.8, 1.0)
		sb.set_border_width_all(2)
		sb.content_margin_left = 10.0
		sb.content_margin_right = 10.0
		sb.content_margin_top = 8.0
		sb.content_margin_bottom = 8.0
		panel.add_theme_stylebox_override("panel", sb)
	panel.gui_input.connect(_on_bottom_region_gui_input.bind(region))
	var kind := String(region.get("type", "text_image"))
	var content: Control = _make_legend_region_content(region) if kind == "legend" \
		else _make_text_image_region_content(region)
	# 内容超出区域时滚动：横向填充（行满转行）纵滚；纵向填充（列满转列）横滚
	var scroll := ScrollContainer.new()
	var vertical_fill: bool = kind == "legend" and String(region.get("fill_dir", "h")) == "v"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if vertical_fill \
		else ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED if vertical_fill \
		else ScrollContainer.SCROLL_MODE_AUTO
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if vertical_fill:
		# SC 默认把子控件压到 min size（VFlow min 高=一行 → 每列只放 1 条），
		# 必须标记 EXPAND 才会拉伸到可视高度，列满后才能转向下一列
		content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(scroll)
	if not preview_mode:
		# 编辑模式：内容全部不拦截鼠标（TextureRect 等默认 STOP 会吃掉点击，
		# 导致区域无法选中），点击统一落到面板 gui_input → 选中
		_set_mouse_ignore_recursive(content)
	return panel


## 鼠标当前是否悬停在编辑器 UI（顶栏/左右面板/底部面板）上。
## 悬停拾取走 _process 轮询不经过事件路由，UI 面板挡不住它——必须显式判断，
## 否则鼠标在面板上时会命中面板下方的地图组件（悬停放大/弹注释卡片）。
func _mouse_over_ui() -> bool:
	if _ui_root == null or not is_instance_valid(_ui_root):
		return false
	var hovered: Control = get_viewport().gui_get_hovered_control()
	return hovered != null and _ui_root.is_ancestor_of(hovered)


func _set_mouse_ignore_recursive(node: Node) -> void:
	if node is Control:
		# 标记 interactive 的控件（图例条目拖拽排序）保持可交互
		if not (node as Control).has_meta("interactive"):
			(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in node.get_children():
		_set_mouse_ignore_recursive(c)


func _on_bottom_region_gui_input(event: InputEvent, region: Dictionary) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
			and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
			and not preview_mode:
		_select_bottom_region(String(region.get("id", "")))
		# gui_input 信号触发后事件不会自动标记已处理（STOP 只挡 gui 内部传播），
		# 不 accept 会穿透到 _unhandled_input 的画布点击 → 点中面板下方组件
		get_viewport().set_input_as_handled()


func _select_bottom_region(region_id: String) -> void:
	_clear_selection()
	_bottom_sel_id = region_id
	_rebuild_bottom_panel()
	_rebuild_inspector()


func _on_bottom_add_region(kind: String) -> void:
	_begin_mutation("添加底部区域")
	var regions := _bottom_regions_data()
	var region := Store.new_bottom_region(kind)
	regions.append(region)
	_commit_mutation()
	_after_mutation()
	_bottom_sel_id = String(region["id"])
	_rebuild_inspector()
	_set_status("已添加%s区域（右侧编辑内容）" % ("图例" if kind == "legend" else "图文"))


func _on_bottom_region_delete() -> void:
	var region := _bottom_region_by_id(_bottom_sel_id)
	if region.is_empty():
		return
	_begin_mutation("删除底部区域")
	_bottom_regions_data().erase(region)
	_commit_mutation()
	_bottom_sel_id = ""
	_after_mutation()


# ---------- 区域内容渲染 ----------

## 兼容旧数据：images 元素曾是纯路径字符串，现迁移为 {path, scale}
func _bottom_image_path(img) -> String:
	return String(img.get("path", "")) if img is Dictionary else String(img)


func _bottom_image_scale(img) -> float:
	return float(img.get("scale", 1.0)) if img is Dictionary else 1.0


func _make_text_image_region_content(region: Dictionary) -> Control:
	# 统一 items 列表:数组顺序 = 显示顺序,row 变化处换行(同行元素横排)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	var items: Array = region.get("items", [])
	var h: HBoxContainer = null
	var prev_row := -1
	for it: Dictionary in items:
		var r: int = int(it.get("row", 0))
		if h == null or r != prev_row:
			h = HBoxContainer.new()
			h.add_theme_constant_override("separation", 8)
			v.add_child(h)
			prev_row = r
		if String(it.get("type", "text")) == "text":
			var lbl := Label.new()
			lbl.text = String(it.get("content", ""))
			lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			# HBox 中 autowrap Label 的 min 宽会退化成单字（撑爆布局），
			# 给最小宽度 + 平分剩余宽度
			lbl.custom_minimum_size = Vector2(120.0, float(it.get("font_size", 16)) * 1.4)
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lbl.add_theme_font_size_override("font_size", int(it.get("font_size", 16)))
			lbl.add_theme_color_override("font_color", Color(String(it.get("color", "#ffffff"))))
			h.add_child(lbl)
		else:
			var tr := TextureRect.new()
			tr.texture = Store.load_texture_from_project(project_id, String(it.get("path", "")))
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.custom_minimum_size = Vector2(48.0, 48.0) * maxf(float(it.get("scale", 1.0)), 0.05)
			h.add_child(tr)
	if items.is_empty():
		var hint := Label.new()
		hint.text = "（空图文区域：选中后右侧添加，拖拽条目排序）"
		hint.modulate = Color(1, 1, 1, 0.4)
		v.add_child(hint)
	return v


## 元素所在行号：优先 row 字段；旧 offset 数据按每 40px 纵向 ≈ 一行迁移
func _bottom_row_of(item) -> int:
	if item is Dictionary and item.has("row"):
		return int(item["row"])
	if item is Dictionary:
		return int(round(Geo.vec2(item.get("offset", [0.0, 0.0])).y / 40.0))
	return 0


## 新增元素的默认行号：最后一行的下一行
func _bottom_next_row(region: Dictionary) -> int:
	var r := 0
	for it: Dictionary in region.get("items", []):
		r = maxi(r, _bottom_row_of(it) + 1)
	return r


## 图例区域的拥有地图（source_map_id 指向其他地图时显示其图例）
func _legend_owner_map_id(region: Dictionary) -> String:
	var src := String(region.get("source_map_id", ""))
	if src != "" and not _find_map_data_by_id(src).is_empty():
		return src
	return current_map_id


func _find_map_data_by_id(map_id: String) -> Dictionary:
	for d: Dictionary in project_data.get("dimensions", []):
		for m: Dictionary in d.get("maps", []):
			if String(m.get("id", "")) == map_id:
				return m
	return {}


## 区域显示的图例条目（拥有地图的 legend.items）
func _legend_items_for(region: Dictionary) -> Array:
	var map_data := _find_map_data_by_id(_legend_owner_map_id(region))
	if map_data.is_empty():
		return []
	var legend: Variant = map_data.get("legend")
	if not (legend is Dictionary):
		return []
	return (legend as Dictionary).get("items", [])


## 图例显示盒：宽高独立上限（非 1:1），等比 fit——宽图标可显示到 48 宽，
## 高图标压回 24 高（不再把条目行撑高），行高对所有宽高比稳定
const LEGEND_ICON_BOX := Vector2(48.0, 24.0)

## 图例条目图标纹理：原图等比缩放进显示盒（结果缓存，避免每次重建重采样）。
## Button.icon 只有宽度上限（icon_max_width），无法限制高度——高图标会把
## 行高撑到原图高度，宽图标被压进 24px 方框预算；这里预先缩放成盒内尺寸
func _legend_icon_texture(path: String) -> Texture2D:
	if path == "":
		return null
	if _legend_icon_cache.has(path):
		return _legend_icon_cache[path]
	var tex := Store.load_texture_from_project(project_id, path)
	if tex == null:
		return null
	var ts := tex.get_size()
	var out: Texture2D = tex
	if ts.x > LEGEND_ICON_BOX.x or ts.y > LEGEND_ICON_BOX.y:
		var s := minf(LEGEND_ICON_BOX.x / ts.x, LEGEND_ICON_BOX.y / ts.y)
		var img := tex.get_image()
		if img.is_compressed():
			img.decompress()
		img.resize(maxi(int(ts.x * s), 1), maxi(int(ts.y * s), 1), Image.INTERPOLATE_LANCZOS)
		out = ImageTexture.create_from_image(img)
	_legend_icon_cache[path] = out
	return out


func _make_legend_region_content(region: Dictionary) -> Control:
	# 填充方向：h=行满转下一行（HFlow，纵向滚动）；v=列满转下一列（VFlow，水平滚动）
	var flow: Container
	if String(region.get("fill_dir", "h")) == "v":
		var vflow := VFlowContainer.new()
		vflow.add_theme_constant_override("h_separation", 10)
		vflow.add_theme_constant_override("v_separation", 4)
		flow = vflow
	else:
		var hflow := HFlowContainer.new()
		hflow.add_theme_constant_override("h_separation", 10)
		hflow.add_theme_constant_override("v_separation", 4)
		flow = hflow
	flow.mouse_filter = Control.MOUSE_FILTER_PASS  # 条目间隙的拖拽 motion 也能到达
	var items: Array = _legend_items_for(region)
	if items.is_empty():
		var hint := Label.new()
		hint.text = "（空图例：选中后右侧添加条目或一键读取地图主图标）" if not preview_mode else "（无图例）"
		hint.modulate = Color(1, 1, 1, 0.4)
		flow.add_child(hint)
		return flow
	var owner_id := _legend_owner_map_id(region)
	var region_id := String(region.get("id", ""))
	for i in items.size():
		var item: Dictionary = items[i]
		# 用 Button 自带 icon+text（自动 min size）；子节点方式 Button 不会为其
		# 计算最小尺寸，多个条目会全部叠在原点
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.set_meta("legend_item", true)
		btn.icon = _legend_icon_texture(String(item.get("icon_path", "")))
		btn.text = String(item.get("desc", ""))
		if preview_mode:
			btn.tooltip_text = "点击列出地图上所有使用该图标的组件（含主/副图标与悬浮注释图标）"
			btn.pressed.connect(_on_legend_item_clicked.bind(owner_id, item))
		else:
			btn.tooltip_text = "点击选中此图例区域（右侧编辑）；按住拖动可手动排序"
			# 编辑模式保持可交互：拖拽排序在 gui_input 实现；点击选中仍走 pressed
			btn.set_meta("interactive", true)
			btn.pressed.connect(_select_bottom_region.bind(region_id))
			btn.gui_input.connect(_on_legend_item_gui_input.bind(owner_id, i, flow))
		flow.add_child(btn)
	return flow


## 图例条目拖拽排序（编辑模式）：按下记录起点，位移超阈值后按最近条目中心
## 实时交换顺序；指针捕获保证拖拽全程事件都送达按下的按钮；松开落盘并重建
## （刷新按钮 bind 的索引）。点击（未拖动）仍由 pressed 信号选中区域。
func _on_legend_item_gui_input(event: InputEvent, owner_id: String, index: int, flow: Control) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()  # 条目上的按下/松开不穿透画布
		if (event as InputEventMouseButton).pressed:
			_legend_drag = {"owner": owner_id, "index": index,
				"start": (event as InputEventMouseButton).global_position,
				"moved": false, "flow": flow}
		elif _legend_drag.get("owner", "") == owner_id:
			if _legend_drag.get("moved", false):
				Store.save_project(project_id, project_data)  # 同面板宽度：实时调参不进历史
				_rebuild_bottom_panel()
			_legend_drag = {}
	elif event is InputEventMouseMotion and _legend_drag.get("owner", "") == owner_id \
			and _legend_drag.get("flow", null) == flow:
		var gp: Vector2 = (event as InputEventMouseMotion).global_position
		if not _legend_drag.get("moved", false):
			if gp.distance_to(_legend_drag.get("start", gp)) < 6.0:
				return
			_legend_drag["moved"] = true
		_legend_drag_to_nearest(gp, flow, owner_id)


## 把拖拽中的条目移动到鼠标最近的条目位置（flow 子节点顺序 = items 顺序）
func _legend_drag_to_nearest(gp: Vector2, flow: Control, owner_id: String) -> void:
	var buttons: Array = []
	for c in flow.get_children():
		if c is Button and (c as Button).has_meta("legend_item"):
			buttons.append(c)
	var map_data := _find_map_data_by_id(owner_id)
	if map_data.is_empty() or not map_data.has("legend"):
		return
	var items: Array = (map_data["legend"] as Dictionary).get("items", [])
	var cur_i := int(_legend_drag.get("index", 0))
	if cur_i < 0 or cur_i >= buttons.size() or cur_i >= items.size():
		return
	var best_i := cur_i
	var best_d := INF
	for b: Control in buttons:
		var d: float = (b.get_global_rect().get_center().distance_to(gp))
		if d < best_d:
			best_d = d
			best_i = buttons.find(b)
	if best_i == cur_i:
		return
	var item: Dictionary = items[cur_i]
	items.remove_at(cur_i)
	items.insert(best_i, item)
	_legend_drag["index"] = best_i
	flow.move_child(buttons[cur_i], best_i)  # 实时反馈，不重建（重建会丢指针捕获）


# ---------- 图例数据操作 ----------

## 一键读取：把拥有地图上所有组件的主图标（icons[0]）去重登记进图例
func _on_legend_scan(region: Dictionary) -> void:
	var owner_id := _legend_owner_map_id(region)
	var map_data := _find_map_data_by_id(owner_id)
	if map_data.is_empty():
		return
	if not map_data.has("legend"):
		map_data["legend"] = Store.new_legend_data()
	var items: Array = (map_data["legend"] as Dictionary)["items"]
	var existing := {}
	for it: Dictionary in items:
		existing[String(it.get("icon_path", ""))] = true
	_begin_mutation("读取地图主图标")
	var added := 0
	for c: Dictionary in map_data.get("components", []):
		var icons: Array = c.get("icons", [])
		if icons.is_empty():
			continue
		var icon_path := String((icons[0] as Dictionary).get("path", ""))
		if icon_path == "" or existing.has(icon_path):
			continue
		existing[icon_path] = true
		# 说明默认取该组件悬停注释的第一个文本（无注释则留空由用户填）
		items.append(Store.new_legend_item(icon_path, _comp_tooltip_first_text(c)))
		added += 1
	_commit_mutation()
	_after_mutation()
	_set_status("已读取 %d 个主图标进图例" % added)


## 组件悬停注释的第一个文本；无注释/无文本返回空串
func _comp_tooltip_first_text(comp: Dictionary) -> String:
	var tip: Variant = comp.get("tooltip")  # 注释移除后存 null，不能直接当 Dictionary 用
	if not (tip is Dictionary):
		return ""
	for e: Dictionary in _tip_elements(tip):
		if String(e.get("type", "")) == "text":
			return String(e.get("content", ""))
	return ""


func _on_legend_del_item(owner_map_id: String, index: int) -> void:
	var map_data := _find_map_data_by_id(owner_map_id)
	if map_data.is_empty() or not map_data.has("legend"):
		return
	var items: Array = (map_data["legend"] as Dictionary)["items"]
	if index < 0 or index >= items.size():
		return
	_begin_mutation("删除图例条目")
	items.remove_at(index)
	_commit_mutation()
	_after_mutation()


func _on_legend_desc_submitted(new_desc: String, owner_map_id: String, index: int) -> void:
	var map_data := _find_map_data_by_id(owner_map_id)
	if map_data.is_empty() or not map_data.has("legend"):
		return
	var items: Array = (map_data["legend"] as Dictionary)["items"]
	if index < 0 or index >= items.size():
		return
	_begin_mutation("修改图例说明")
	(items[index] as Dictionary)["desc"] = new_desc
	_commit_mutation()
	_after_mutation()


# ---------- 底部区域检查器 ----------

func _build_bottom_region_inspector() -> bool:
	var region := _bottom_region_by_id(_bottom_sel_id)
	if region.is_empty():
		_bottom_sel_id = ""
		return false
	var kind := String(region.get("type", "text_image"))

	var title := Label.new()
	title.text = "底部区域（%s）" % ("图例" if kind == "legend" else "图文")
	title.add_theme_font_size_override("font_size", _fs(18))
	_inspector_box.add_child(title)
	_inspector_box.add_child(_del_button(_on_bottom_region_delete))

	if kind == "legend":
		_build_legend_region_inspector(region)
	else:
		_build_text_image_region_inspector(region)
	return true


func _build_text_image_region_inspector(region: Dictionary) -> void:
	_section_header_into(_inspector_box, "内容（按住条目上下拖拽排序）")
	var items: Array = region.get("items", [])
	var list_box := VBoxContainer.new()
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspector_box.add_child(list_box)
	for i in items.size():
		var it: Dictionary = items[i]
		var is_text := String(it.get("type", "text")) == "text"
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		row.set_meta("bottom_item", true)
		# 拖拽排序:按住条目上下拖,底部面板显示同步
		row.gui_input.connect(_on_bottom_item_drag_input.bind(region, i, list_box))
		var drag_hint := Label.new()
		drag_hint.text = "⋮≡"
		drag_hint.tooltip_text = "按住拖拽排序（row 变化处换行）"
		drag_hint.modulate = Color(1, 1, 1, 0.5)
		row.add_child(drag_hint)
		var tag := Label.new()
		tag.text = "文" if is_text else "图"
		tag.tooltip_text = "文本条目" if is_text else "图片条目"
		tag.custom_minimum_size = Vector2(20, 0)
		row.add_child(tag)
		if is_text:
			var edit := LineEdit.new()
			edit.text = String(it.get("content", ""))
			edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			edit.text_submitted.connect(_on_bottom_text_submitted.bind(region, i))
			row.add_child(edit)
			var size_spin := SpinBox.new()
			size_spin.min_value = 8.0
			size_spin.max_value = 72.0
			size_spin.step = 1.0
			size_spin.value = float(it.get("font_size", 16))
			size_spin.custom_minimum_size = Vector2(52, 0)
			size_spin.tooltip_text = "文字大小"
			size_spin.value_changed.connect(_on_bottom_text_size_changed.bind(region, i))
			row.add_child(size_spin)
			var color_btn := ColorPickerButton.new()
			color_btn.color = Color(String(it.get("color", "#ffffff")))
			color_btn.custom_minimum_size = Vector2(28, 28)
			color_btn.tooltip_text = "文字颜色"
			color_btn.color_changed.connect(_on_bottom_text_color_changed.bind(region, i))
			row.add_child(color_btn)
		else:
			var name_lbl := Label.new()
			name_lbl.text = String(it.get("path", "")).get_file()
			name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			row.add_child(name_lbl)
			var sc_spin := SpinBox.new()
			sc_spin.min_value = 0.1
			sc_spin.max_value = 4.0
			sc_spin.step = 0.1
			sc_spin.value = float(it.get("scale", 1.0))
			sc_spin.custom_minimum_size = Vector2(52, 0)
			sc_spin.tooltip_text = "图片缩放（基准 48px）"
			sc_spin.value_changed.connect(_on_bottom_img_scale_changed.bind(region, i))
			row.add_child(sc_spin)
		row.add_child(_del_button(_on_bottom_item_del.bind(region, i)))
		list_box.add_child(row)
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 4)
	var add_text_btn := Button.new()
	add_text_btn.text = "+ 文本"
	add_text_btn.pressed.connect(_on_bottom_add_text.bind(region))
	btn_row.add_child(add_text_btn)
	var lib_btn := Button.new()
	lib_btn.text = "+ 图片（图标库）"
	lib_btn.pressed.connect(_open_icon_lib.bind("region"))
	btn_row.add_child(lib_btn)
	var file_btn := Button.new()
	file_btn.text = "+ 图片（文件）"
	file_btn.pressed.connect(_open_file_dialog.bind("region_img_add"))
	btn_row.add_child(file_btn)
	_inspector_box.add_child(btn_row)


func _build_legend_region_inspector(region: Dictionary) -> void:
	_section_header_into(_inspector_box, "填充方向")
	var dir_opt := OptionButton.new()
	dir_opt.add_item("横向（行满转下一行，纵向滚动）")
	dir_opt.add_item("纵向（列满转下一列，水平滚动）")
	dir_opt.select(1 if String(region.get("fill_dir", "h")) == "v" else 0)
	dir_opt.item_selected.connect(_on_bottom_fill_dir_selected.bind(region))
	_inspector_box.add_child(dir_opt)

	_section_header_into(_inspector_box, "图例来源")
	var map_ids: Array = []
	var source_opt := OptionButton.new()
	source_opt.add_item("本地图例")
	var cur_idx := 0
	for d: Dictionary in project_data.get("dimensions", []):
		for m: Dictionary in d.get("maps", []):
			var mid := String(m.get("id", ""))
			map_ids.append(mid)
			source_opt.add_item("%s / %s" % [String(d.get("name", "")), String(m.get("name", ""))])
			if mid == String(region.get("source_map_id", "")):
				cur_idx = map_ids.size()
	source_opt.select(cur_idx)
	source_opt.item_selected.connect(_on_bottom_source_selected.bind(region, map_ids))
	_inspector_box.add_child(source_opt)

	var owner_id := _legend_owner_map_id(region)
	var owner_name := String(_find_map_data_by_id(owner_id).get("name", ""))
	if owner_id != current_map_id:
		_inspector_box.add_child(_hint_label(
			"图例来自地图「%s」：条目请在对应地图的图例区域编辑（或切到该地图）" % owner_name))
		return
	_section_header_into(_inspector_box, "图例条目（图标 → 说明）")
	var items: Array = _legend_items_for(region)
	for i in items.size():
		var item: Dictionary = items[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var tr := TextureRect.new()
		tr.texture = _legend_icon_texture(String(item.get("icon_path", "")))
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.custom_minimum_size = Vector2(LEGEND_ICON_BOX.x, LEGEND_ICON_BOX.y)
		row.add_child(tr)
		var edit := LineEdit.new()
		edit.text = String(item.get("desc", ""))
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.placeholder_text = "说明…"
		edit.text_submitted.connect(_on_legend_desc_submitted.bind(owner_id, i))
		row.add_child(edit)
		row.add_child(_del_button(_on_legend_del_item.bind(owner_id, i)))
		_inspector_box.add_child(row)
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 4)
	var scan_btn := Button.new()
	scan_btn.text = "读取地图所有主图标"
	scan_btn.tooltip_text = "扫描本地图上所有组件的主图标（icons[0]），去重后加入图例"
	scan_btn.pressed.connect(_on_legend_scan.bind(region))
	btn_row.add_child(scan_btn)
	var add_btn := Button.new()
	add_btn.text = "+ 手动添加（图标库）"
	add_btn.pressed.connect(_open_icon_lib.bind("legend_item"))
	btn_row.add_child(add_btn)
	_inspector_box.add_child(btn_row)


func _on_bottom_text_submitted(new_text: String, region: Dictionary, index: int) -> void:
	var items: Array = region.get("items", [])
	if index < 0 or index >= items.size():
		return
	_begin_mutation("修改区域文本")
	(items[index] as Dictionary)["content"] = new_text
	_commit_mutation()
	_after_mutation()


func _on_bottom_add_text(region: Dictionary) -> void:
	_begin_mutation("区域添加文本")
	(region["items"] as Array).append({"type": "text", "id": Store.gen_id("btx"),
		"content": "新文本", "font_size": 16, "color": "#ffffff",
		"row": _bottom_next_row(region)})
	_commit_mutation()
	_after_mutation()


## 检查器统一条目列表:按住上下拖拽排序(指针捕获,拖拽中 move_child 不重建)
var _bottom_item_drag := {}  # {region, index, start_y, moved, box}

func _on_bottom_item_drag_input(event: InputEvent, region: Dictionary, index: int,
		list_box: VBoxContainer) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()  # 条目上的按下/松开不穿透画布
		if (event as InputEventMouseButton).pressed:
			_bottom_item_drag = {"region": region, "index": index,
				"start_y": (event as InputEventMouseButton).global_position.y,
				"moved": false, "box": list_box}
		elif _bottom_item_drag.get("region", {}) == region:
			if _bottom_item_drag.get("moved", false):
				Store.save_project(project_id, project_data)  # 实时调参不进历史
				_rebuild_bottom_panel()
				_rebuild_inspector()  # 刷新条目 bind 的 index
			_bottom_item_drag = {}
	elif event is InputEventMouseMotion and _bottom_item_drag.get("region", {}) == region 			and _bottom_item_drag.get("box", null) == list_box:
		var gy: float = (event as InputEventMouseMotion).global_position.y
		if not _bottom_item_drag.get("moved", false):
			if absf(gy - float(_bottom_item_drag.get("start_y", gy))) < 5.0:
				return
			_bottom_item_drag["moved"] = true
		_bottom_item_drag_to_nearest(gy, list_box, region)


## 把拖拽中的条目移到鼠标最近条目处(row 继承目标位置相邻元素,底部显示同步)
func _bottom_item_drag_to_nearest(gy: float, list_box: VBoxContainer, region: Dictionary) -> void:
	var rows: Array = []
	for c in list_box.get_children():
		if c is Control and (c as Control).has_meta("bottom_item"):
			rows.append(c)
	var items: Array = region.get("items", [])
	var cur_i := int(_bottom_item_drag.get("index", 0))
	if cur_i < 0 or cur_i >= rows.size() or cur_i >= items.size():
		return
	var best_i := cur_i
	var best_d := INF
	for r: Control in rows:
		var d: float = absf(r.get_global_rect().get_center().y - gy)
		if d < best_d:
			best_d = d
			best_i = rows.find(r)
	if best_i == cur_i:
		return
	var item: Dictionary = items[cur_i]
	items.remove_at(cur_i)
	items.insert(best_i, item)
	# row 继承目标位置相邻元素（拖到哪行就归哪行）
	var neighbor := -1
	if best_i > 0:
		neighbor = int((items[best_i - 1] as Dictionary).get("row", 0))
	elif best_i < items.size() - 1:
		neighbor = int((items[best_i + 1] as Dictionary).get("row", 0))
	if neighbor >= 0:
		item["row"] = neighbor
	_bottom_item_drag["index"] = best_i
	list_box.move_child(rows[cur_i], best_i)  # 实时反馈,不重建(重建会丢指针捕获)
	_rebuild_bottom_panel()  # 底部显示同步


func _on_bottom_item_del(region: Dictionary, index: int) -> void:
	var items: Array = region.get("items", [])
	if index < 0 or index >= items.size():
		return
	_begin_mutation("删除区域条目")
	items.remove_at(index)
	_commit_mutation()
	_after_mutation()


func _on_bottom_text_size_changed(value: float, region: Dictionary, index: int) -> void:
	var items: Array = region.get("items", [])
	if index < 0 or index >= items.size():
		return
	# 与组件图标微调同模式：直接改数据 + 只刷显示，不重建检查器
	# （SpinBox 拖动中重建会销毁控件打断输入）；落盘随 Ctrl+S
	(items[index] as Dictionary)["font_size"] = int(value)
	_rebuild_bottom_panel()


func _on_bottom_text_color_changed(color: Color, region: Dictionary, index: int) -> void:
	var items: Array = region.get("items", [])
	if index < 0 or index >= items.size():
		return
	(items[index] as Dictionary)["color"] = color.to_html(false)
	_rebuild_bottom_panel()


func _on_bottom_img_scale_changed(value: float, region: Dictionary, index: int) -> void:
	var items: Array = region.get("items", [])
	if index < 0 or index >= items.size():
		return
	(items[index] as Dictionary)["scale"] = value
	_rebuild_bottom_panel()


func _on_bottom_source_selected(index: int, region: Dictionary, map_ids: Array) -> void:
	_begin_mutation("切换图例来源")
	region["source_map_id"] = "" if index == 0 else String(map_ids[index - 1])
	_commit_mutation()
	_after_mutation()


func _on_bottom_fill_dir_selected(index: int, region: Dictionary) -> void:
	_begin_mutation("修改图例填充方向")
	region["fill_dir"] = "v" if index == 1 else "h"
	_commit_mutation()
	_after_mutation()


# ---------- 预览：图例点击 → 组件列表 → 飞行定位 ----------

func _on_legend_item_clicked(owner_map_id: String, item: Dictionary) -> void:
	if not preview_mode:
		return
	_legend_list_active = true
	_legend_list_map_id = owner_map_id
	_legend_list_icon = String(item.get("icon_path", ""))
	if _right_collapsed:
		_preview_right_was_collapsed = true
		_right_collapsed = false
		_layout_panel_handles()
	_layout_bottom_panel()
	_rebuild_inspector()


## 地图上所有使用 icon_path 的组件 [{id, name, main_icon}]：
## 匹配主图标、副图标（icons 任意项）与悬浮注释中的图标；
## name = 第一个文本（无则占位），main_icon = 主图标路径（列表条目显示用）
func _components_with_main_icon(map_id: String, icon_path: String) -> Array:
	var out: Array = []
	var map_data := _find_map_data_by_id(map_id)
	for c: Dictionary in map_data.get("components", []):
		var hit := false
		for ic: Dictionary in c.get("icons", []):
			if String(ic.get("path", "")) == icon_path:
				hit = true
				break
		if not hit:
			var tip: Variant = c.get("tooltip")  # 注释移除后存 null，不能直接当 Dictionary 用
			if tip is Dictionary:
				for e: Dictionary in _tip_elements(tip):
					if String(e.get("type", "")) == "icon" and String(e.get("path", "")) == icon_path:
						hit = true
						break
		if not hit:
			continue
		var main_icon := ""
		var icons: Array = c.get("icons", [])
		if not icons.is_empty():
			main_icon = String((icons[0] as Dictionary).get("path", ""))
		var name := "(无文本)"
		var texts: Array = c.get("texts", [])
		if not texts.is_empty():
			name = String((texts[0] as Dictionary).get("content", name))
		out.append({"id": String(c.get("id", "")), "name": name, "main_icon": main_icon})
	return out


func _build_legend_list_inspector() -> void:
	var title := Label.new()
	title.text = "图例 · 组件列表"
	title.add_theme_font_size_override("font_size", _fs(18))
	_inspector_box.add_child(title)
	var back_btn := Button.new()
	back_btn.text = "× 关闭列表"
	back_btn.pressed.connect(_on_legend_list_close)
	_inspector_box.add_child(back_btn)
	_inspector_box.add_child(_hint_label("点击条目移动到该组件所在位置"))

	var comps: Array = _components_with_main_icon(_legend_list_map_id, _legend_list_icon)
	if comps.is_empty():
		_inspector_box.add_child(_hint_label("（地图上没有使用该图标的组件）"))
	for c: Dictionary in comps:
		var btn := Button.new()
		# 条目显示组件主图标（fit 显示盒：宽图标更宽，高图标不撑行）
		var main_icon := String(c.get("main_icon", ""))
		if main_icon != "":
			btn.icon = _legend_icon_texture(main_icon)
		btn.text = String(c["name"])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.pressed.connect(_goto_legend_component.bind(_legend_list_map_id, String(c["id"])))
		_inspector_box.add_child(btn)


func _on_legend_list_close() -> void:
	_legend_list_active = false
	if _preview_right_was_collapsed:
		_preview_right_was_collapsed = false
		_right_collapsed = true  # 恢复点击图例前的收起状态
	_layout_panel_handles()
	_layout_bottom_panel()


func _goto_legend_component(map_id: String, comp_id: String) -> void:
	var dim_idx := -1
	var dims: Array = project_data.get("dimensions", [])
	for i in dims.size():
		for m: Dictionary in (dims[i] as Dictionary).get("maps", []):
			if String(m.get("id", "")) == map_id:
				dim_idx = i
				break
		if dim_idx >= 0:
			break
	if dim_idx < 0:
		return
	if dim_idx != current_dim_index or current_map_id != map_id:
		current_dim_index = dim_idx
		current_map_id = map_id
		_refresh_all()
	var map_node := _current_map_node()
	if map_node == null:
		return
	for cn: ComponentNode in map_node.component_nodes:
		if String(cn.comp_data.get("id", "")) == comp_id:
			_fly_camera_to(map_node.to_global(cn.position))
			_set_status("已定位到「%s」" % String(cn.comp_data.get("texts", [{}])[0].get("content", "(无文本)")) if not (cn.comp_data.get("texts", []) as Array).is_empty() else "已定位到组件")
			return
