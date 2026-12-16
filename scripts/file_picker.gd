class_name FilePicker
extends ConfirmationDialog

## 自绘文件选择对话框：汉字文件名按拼音排序、图片预览、Windows 磁盘列表。
## 替代 Godot FileDialog（其内部列表无法定制排序/预览），且始终位于主窗口内
## 不被其他窗口埋住。信号与 FileDialog 一致（file_selected），可无缝替换。

signal file_selected(path: String)

var picker_mode := "open"  # "open" / "save"（mode 与原生类成员重名，故改名）
var dialog_title := "选择文件"

var _filters: Array = []  # [{ "label": String, "exts": PackedStringArray }]
var _all_exts: Dictionary = {}
var _cur_dir := ""
var _selected_path := ""  # open 模式下选中的文件
var _ready_built := false

var _drive_opt: OptionButton
var _dir_edit: LineEdit
var _tree: Tree
var _name_row: HBoxContainer
var _name_edit: LineEdit
var _preview_rect: TextureRect
var _preview_label: Label
const IMG_EXTS := ["png", "jpg", "jpeg", "webp", "bmp", "tga", "svg"]
const PREVIEW_MAX := 256.0


func _ready() -> void:
	if _ready_built:
		return
	_ready_built = true
	title = dialog_title
	ok_button_text = "确定"
	cancel_button_text = "取消"
	min_size = Vector2(780, 540)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)

	# 导航行：磁盘 | 上级 | 路径 | 刷新
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 6)
	_drive_opt = OptionButton.new()
	_drive_opt.custom_minimum_size = Vector2(110, 0)
	_drive_opt.item_selected.connect(_on_drive_selected)
	nav.add_child(_drive_opt)
	var up_btn := Button.new()
	up_btn.text = "上级"
	up_btn.pressed.connect(_go_up)
	nav.add_child(up_btn)
	_dir_edit = LineEdit.new()
	_dir_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dir_edit.text_submitted.connect(_on_dir_submitted)
	nav.add_child(_dir_edit)
	var refresh_btn := Button.new()
	refresh_btn.text = "刷新"
	refresh_btn.pressed.connect(func() -> void: _navigate(_cur_dir))
	nav.add_child(refresh_btn)
	box.add_child(nav)

	# 主体：左文件列表 + 右预览
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(split)

	_tree = Tree.new()
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.columns = 2
	_tree.set_column_titles_visible(true)
	_tree.set_column_title(0, "名称")
	_tree.set_column_title(1, "类型")
	_tree.item_selected.connect(_on_tree_selected)
	_tree.item_activated.connect(_on_tree_activated)
	split.add_child(_tree)

	var preview := VBoxContainer.new()
	preview.custom_minimum_size = Vector2(250, 0)
	_preview_rect = TextureRect.new()
	_preview_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview_rect.custom_minimum_size = Vector2(250, 250)
	_preview_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.add_child(_preview_rect)
	_preview_label = Label.new()
	_preview_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	preview.add_child(_preview_label)
	split.add_child(preview)

	# 保存模式：文件名输入行
	_name_row = HBoxContainer.new()
	_name_row.add_theme_constant_override("separation", 6)
	var name_label := Label.new()
	name_label.text = "文件名"
	_name_row.add_child(name_label)
	_name_edit = LineEdit.new()
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_row.add_child(_name_edit)
	box.add_child(_name_row)

	confirmed.connect(_on_confirmed)
	_fill_drives()


## 打开文件模式（与 FileDialog.file_selected 信号兼容）
func open_dialog(default_dir := "") -> void:
	picker_mode = "open"
	_name_row.visible = false
	_popup_with(default_dir)


## 保存文件模式：可预填默认文件名
func save_dialog(file_name := "", default_dir := "") -> void:
	picker_mode = "save"
	_name_row.visible = true
	_name_edit.text = file_name
	_popup_with(default_dir)


## Godot 风格过滤器："*.png ; PNG 图片"、"*.jpg, *.jpeg ; JPG 图片"
func set_filters(list: PackedStringArray) -> void:
	_filters = []
	_all_exts = {}
	for f in list:
		var parts := f.split(";")
		var main_part := parts[0].strip_edges()
		var label := parts[1].strip_edges() if parts.size() > 1 else main_part
		var exts := PackedStringArray()
		for token in main_part.split(","):
			token = token.strip_edges()
			if token.begins_with("*."):
				exts.append(token.substr(2).to_lower())
		_filters.append({"label": label, "exts": exts})
		for e in exts:
			_all_exts[e] = true


func _popup_with(default_dir: String) -> void:
	var start := default_dir
	if start == "":
		start = String(Store.get_editor_setting("file_picker_last_dir", ""))
	if start == "" or DirAccess.open(start) == null:
		start = _default_dir()
	_navigate(start)
	popup_centered(Vector2i(min_size))


func _default_dir() -> String:
	var pic := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pic != "" and DirAccess.open(pic) != null:
		return pic
	if OS.has_feature("windows"):
		return "C:/"
	return "/"


func _fill_drives() -> void:
	_drive_opt.clear()
	var drives: Array = []
	if OS.has_feature("windows"):
		for i in range(65, 91):  # 'A'..'Z' 逐个探测
			var letter := String.chr(i)
			if DirAccess.open(letter + ":/") != null:
				drives.append(letter + ":/")
	else:
		drives.append("/")
	for d in drives:
		_drive_opt.add_item(d)


func _sync_drive_selection() -> void:
	for i in _drive_opt.item_count:
		if _cur_dir.begins_with(_drive_opt.get_item_text(i)):
			_drive_opt.select(i)
			return


## 列举目录：文件夹在前，其余按拼音排序键；按过滤器排除不匹配文件
func _navigate(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	_cur_dir = dir.simplify_path()
	var dirs: Array = []
	var files: Array = []
	d.list_dir_begin()
	var f := d.get_next()
	while f != "":
		if d.current_is_dir():
			dirs.append(f)
		elif _allowed(f):
			files.append(f)
		f = d.get_next()
	d.list_dir_end()
	dirs.sort_custom(func(a: String, b: String) -> bool: return PinyinDB.sort_key(a) < PinyinDB.sort_key(b))
	files.sort_custom(func(a: String, b: String) -> bool: return PinyinDB.sort_key(a) < PinyinDB.sort_key(b))

	_tree.clear()
	var root := _tree.create_item()
	for dir_name: String in dirs:
		var item := _tree.create_item(root)
		item.set_text(0, dir_name)
		item.set_text(1, "文件夹")
		item.set_meta("type", "dir")
	for file_name: String in files:
		var item := _tree.create_item(root)
		item.set_text(0, file_name)
		var ext := file_name.get_extension().to_lower()
		item.set_text(1, ext.to_upper() + " 文件" if ext != "" else "文件")
		item.set_meta("type", "file")
	_dir_edit.text = _cur_dir
	_selected_path = ""
	_preview_rect.texture = null
	_preview_label.text = ""
	_sync_drive_selection()


func _allowed(file_name: String) -> bool:
	if _all_exts.is_empty():
		return true
	return _all_exts.has(file_name.get_extension().to_lower())


func _full_path(item_name: String) -> String:
	return _cur_dir.path_join(item_name)


func _on_dir_submitted(text: String) -> void:
	var d := DirAccess.open(text)
	if d != null:
		_navigate(text)
	else:
		_preview_label.text = "路径不存在：%s" % text


func _on_drive_selected(index: int) -> void:
	_navigate(_drive_opt.get_item_text(index))


func _go_up() -> void:
	_navigate(_cur_dir.path_join(".."))


func _on_tree_selected() -> void:
	_handle_selection(_tree.get_selected())


func _on_tree_activated() -> void:
	var it := _tree.get_selected()
	if it == null:
		return
	if String(it.get_meta("type")) == "dir":
		_navigate(_full_path(it.get_text(0)))
	else:
		_handle_selection(it)
		_on_confirmed()  # 双击文件 = 直接确认


func _handle_selection(item: TreeItem) -> void:
	if item == null:
		return
	if String(item.get_meta("type")) == "dir":
		return
	var path := _full_path(item.get_text(0))
	_selected_path = path
	if picker_mode == "save":
		_name_edit.text = item.get_text(0)
	_show_preview(path)


## 图片预览：读盘解码后等比压到 256px 显示
func _show_preview(path: String) -> void:
	var ext := path.get_extension().to_lower()
	if not IMG_EXTS.has(ext):
		_preview_rect.texture = null
		_preview_label.text = "（该类型无预览）"
		return
	var img := Image.load_from_file(path)
	if img == null:
		_preview_rect.texture = null
		_preview_label.text = "（无法预览）"
		return
	var w := img.get_width()
	var h := img.get_height()
	if maxf(w, h) > PREVIEW_MAX:
		if w >= h:
			img.resize(PREVIEW_MAX, maxf(1.0, roundf(h * PREVIEW_MAX / w)))
		else:
			img.resize(maxf(1.0, roundf(w * PREVIEW_MAX / h)), PREVIEW_MAX)
	_preview_rect.texture = ImageTexture.create_from_image(img)
	_preview_label.text = "%s（%d×%d）" % [path.get_file(), w, h]


func _on_confirmed() -> void:
	if picker_mode == "save":
		var fname := _name_edit.text.strip_edges()
		if fname == "":
			return  # 未填文件名：不发信号（对话框已关闭，可重开）
		Store.set_editor_setting("file_picker_last_dir", _cur_dir)
		file_selected.emit(_full_path(fname))
	else:
		if _selected_path != "" and FileAccess.file_exists(_selected_path):
			Store.set_editor_setting("file_picker_last_dir", _cur_dir)
			file_selected.emit(_selected_path)
