extends Control
## 主菜单：项目的 新建 / 浏览 / 打开 / 删除

const EDITOR_SCENE := "res://scenes/editor.tscn"

var _list_box: VBoxContainer
var _root_box: VBoxContainer
var _import_dialog: FilePicker
var _new_dialog: AcceptDialog
var _name_input: LineEdit
var _delete_target := ""
var _font_scale := 1.0
var _about_dialog: AcceptDialog
var _about_text: RichTextLabel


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
	_root_box = vbox
	vbox.add_theme_constant_override("separation", 12)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "通用游戏地图引擎"
	title.add_theme_font_size_override("font_size", _fs(28))
	vbox.add_child(title)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	var new_btn := Button.new()
	new_btn.text = "新建项目"
	new_btn.pressed.connect(_on_new_project)
	new_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_row.add_child(new_btn)
	var import_btn := Button.new()
	import_btn.text = "导入项目"
	import_btn.tooltip_text = "从 .gmproj / .zip 项目包导入"
	import_btn.pressed.connect(_on_import_project)
	btn_row.add_child(import_btn)
	var about_btn := Button.new()
	about_btn.text = "关于"
	about_btn.tooltip_text = "版本与说明"
	about_btn.pressed.connect(_on_about)
	btn_row.add_child(about_btn)
	vbox.add_child(btn_row)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_list_box)

	# 关于对话框
	_about_dialog = AcceptDialog.new()
	_about_dialog.title = "关于"
	_about_dialog.ok_button_text = "关闭"
	var about_box := VBoxContainer.new()
	about_box.add_theme_constant_override("separation", 8)
	# 富文本：支持 [url] 点击打开（meta_clicked → 系统浏览器）
	_about_text = RichTextLabel.new()
	_about_text.bbcode_enabled = true
	_about_text.fit_content = true
	_about_text.scroll_active = false
	_about_text.custom_minimum_size = Vector2(420, 0)
	_about_text.meta_clicked.connect(func(meta: Variant) -> void:
		OS.shell_open(str(meta)))
	about_box.add_child(_about_text)
	_about_dialog.add_child(about_box)
	add_child(_about_dialog)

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

	# 导入项目文件对话框
	_import_dialog = FilePicker.new()  # 自绘对话框：拼音排序 + 不被埋
	_import_dialog.dialog_title = "导入项目"
	_import_dialog.set_filters(PackedStringArray(["*.gmproj ; 项目包", "*.zip ; 项目包(zip)"]))
	_import_dialog.file_selected.connect(_on_import_file_selected)
	add_child(_import_dialog)


func _on_about() -> void:
	var ver := String(ProjectSettings.get_setting("application/config/version", "1.0.0"))
	var engine_ver := String(Engine.get_version_info().get("string", ""))
	_about_text.text = (
		"通用游戏地图引擎\n"
		+ "[font_size=15]版本：%s\n" % ver
		+ "引擎：Godot %s[/font_size]\n\n" % engine_ver
		+ "[font_size=14]把游戏世界整理成「维度 → 地图 → 组件 / 区域」的层级结构，"
		+ "给地图打点、标坐标、配图例，并导出为可分享的项目包。[/font_size]\n\n"
		+ "[color=#6ab0f3][url=https://github.com/glowstone314/Universal-Game-Map-Engine]"
		+ "https://github.com/glowstone314/Universal-Game-Map-Engine[/url][/color]\n\n"
		+ "[font_size=14]数据目录：%s[/font_size]" % ProjectSettings.globalize_path("user://"))
	_about_dialog.popup_centered()


func _on_import_project() -> void:
	_import_dialog.open_dialog()


func _on_import_file_selected(path: String) -> void:
	var result: Dictionary = Store.import_project(path)
	if bool(result.get("ok", false)):
		_refresh_list()
		var failed_files: Array = result.get("failed_files", [])
		if failed_files.is_empty():
			_set_menu_status("已导入项目「%s」" % String(result.get("name", "")))
		else:
			_set_menu_status("已导入「%s」，但 %d 个文件写入失败（图片可能失效）" % [
				String(result.get("name", "")), failed_files.size()])
	else:
		_set_menu_status("导入失败：%s" % String(result.get("error", "未知错误")))


var _menu_status_label: Label

func _set_menu_status(text: String) -> void:
	if _menu_status_label == null:
		_menu_status_label = Label.new()
		_menu_status_label.modulate = Color(1, 1, 1, 0.7)
		_root_box.add_child(_menu_status_label)
	_menu_status_label.text = text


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
