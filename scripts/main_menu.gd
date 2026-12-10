extends Control
## 主菜单：项目的 新建 / 浏览 / 打开 / 删除

const EDITOR_SCENE := "res://scenes/editor.tscn"

var _list_box: VBoxContainer
var _new_dialog: AcceptDialog
var _name_input: LineEdit
var _delete_target := ""
var _font_scale := 1.0


## 显式字号按用户设置的字体缩放换算
func _fs(size: float) -> int:
	return int(round(size * _font_scale))


func _ready() -> void:
	_font_scale = Store.get_ui_font_scale()
	_build_ui()
	_refresh_list()


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color("#17171f")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(660, 500)
	center.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 24)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "通用游戏地图引擎"
	title.add_theme_font_size_override("font_size", _fs(28))
	vbox.add_child(title)

	var new_btn := Button.new()
	new_btn.text = "新建项目"
	new_btn.pressed.connect(_on_new_project)
	vbox.add_child(new_btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_list_box)

	# 新建项目对话框
	_new_dialog = AcceptDialog.new()
	_new_dialog.title = "新建项目"
	_new_dialog.ok_button_text = "创建"
	var dialog_box := VBoxContainer.new()
	var dialog_label := Label.new()
	dialog_label.text = "项目名称："
	dialog_box.add_child(dialog_label)
	_name_input = LineEdit.new()
	_name_input.placeholder_text = "我的地图项目"
	_name_input.custom_minimum_size = Vector2(320, 0)
	dialog_box.add_child(_name_input)
	_new_dialog.add_child(dialog_box)
	_new_dialog.confirmed.connect(_on_create_confirmed)
	add_child(_new_dialog)


func _refresh_list() -> void:
	for child in _list_box.get_children():
		child.queue_free()
	for info in Store.list_projects():
		_list_box.add_child(_make_row(info))


func _make_row(info: Dictionary) -> Control:
	var panel := PanelContainer.new()
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	panel.add_child(hbox)

	var text_box := VBoxContainer.new()
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_label := Label.new()
	name_label.text = String(info["name"])
	name_label.add_theme_font_size_override("font_size", _fs(18))
	text_box.add_child(name_label)
	var time_label := Label.new()
	time_label.text = "最后修改：%s" % _format_time(int(info["modified_at"]))
	time_label.modulate = Color(1.0, 1.0, 1.0, 0.55)
	text_box.add_child(time_label)
	hbox.add_child(text_box)

	var open_btn := Button.new()
	open_btn.text = "打开"
	open_btn.pressed.connect(_on_open.bind(String(info["id"])))
	hbox.add_child(open_btn)

	var del_btn := Button.new()
	del_btn.text = "删除"
	del_btn.pressed.connect(_on_delete_request.bind(String(info["id"])))
	hbox.add_child(del_btn)
	return panel


func _format_time(unix: int) -> String:
	if unix <= 0:
		return "-"
	var d := Time.get_datetime_dict_from_unix_time(unix)
	return "%04d-%02d-%02d %02d:%02d" % [d.year, d.month, d.day, d.hour, d.minute]


func _on_new_project() -> void:
	_name_input.text = ""
	_new_dialog.popup_centered()


func _on_create_confirmed() -> void:
	var project_name := _name_input.text.strip_edges()
	if project_name == "":
		project_name = "未命名项目"
	Store.current_project_id = Store.create_project(project_name)
	get_tree().change_scene_to_file(EDITOR_SCENE)


func _on_open(project_id: String) -> void:
	Store.current_project_id = project_id
	get_tree().change_scene_to_file(EDITOR_SCENE)


func _on_delete_request(project_id: String) -> void:
	_delete_target = project_id
	var dlg := ConfirmationDialog.new()
	dlg.title = "删除项目"
	dlg.dialog_text = "项目将移入系统回收站，确定删除吗？"
	dlg.ok_button_text = "删除"
	dlg.confirmed.connect(_on_delete_confirmed)
	add_child(dlg)
	dlg.visibility_changed.connect(func() -> void:
		if not dlg.visible:
			dlg.queue_free())
	dlg.popup_centered()


func _on_delete_confirmed() -> void:
	if _delete_target != "":
		Store.delete_project(_delete_target)
		_delete_target = ""
		_refresh_list()
