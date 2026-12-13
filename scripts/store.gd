extends Node
## 项目存档管理（Autoload: Store）
##
## 项目目录：user://projects/<project_id>/
##   project.json — 全部数据
##   assets/      — 导入的图片资源（数据中只存相对路径，保证目录迁移不失效）

const PROJECTS_ROOT := "user://projects"
const SETTINGS_FILE := "user://editor_settings.json"
const FORMAT_VERSION := 1

## 当前在编辑器中打开的项目 id；空串表示未选
var current_project_id := ""

## 编辑器全局设置（跨项目共享）：界面字体缩放等
var editor_settings: Dictionary = {"ui_font_scale": 1.0}


func _ready() -> void:
	randomize()
	DirAccess.make_dir_recursive_absolute(_projects_root_abs())
	_load_editor_settings()


# ---------- 编辑器设置 ----------

func _load_editor_settings() -> void:
	var data := _read_json(SETTINGS_FILE)
	if data.is_empty():
		return
	for key: String in data.keys():
		editor_settings[key] = data[key]


func save_editor_settings() -> void:
	_write_json(SETTINGS_FILE, editor_settings)


func get_ui_font_scale() -> float:
	return clampf(float(editor_settings.get("ui_font_scale", 1.0)), 0.5, 3.0)


func set_ui_font_scale(v: float) -> void:
	editor_settings["ui_font_scale"] = clampf(v, 0.5, 3.0)
	save_editor_settings()


func get_editor_setting(key: String, def_val: Variant) -> Variant:
	return editor_settings.get(key, def_val)


func set_editor_setting(key: String, value: Variant) -> void:
	editor_settings[key] = value
	save_editor_settings()


# ---------- 路径 ----------

func _projects_root_abs() -> String:
	return ProjectSettings.globalize_path(PROJECTS_ROOT)


func project_dir(project_id: String) -> String:
	return "%s/%s" % [PROJECTS_ROOT, project_id]


func assets_dir(project_id: String) -> String:
	return "%s/assets" % project_dir(project_id)


# ---------- 项目 CRUD ----------

## 浏览所有项目，按最后修改时间倒序
func list_projects() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var root := DirAccess.open(PROJECTS_ROOT)
	if root == null:
		return result
	root.list_dir_begin()
	var dir_name := root.get_next()
	while dir_name != "":
		if root.current_is_dir() and not dir_name.begins_with("."):
			var data := _read_json("%s/project.json" % project_dir(dir_name))
			if not data.is_empty():
				var meta: Dictionary = data.get("meta", {})
				result.append({
					"id": dir_name,
					"name": String(meta.get("name", dir_name)),
					"modified_at": int(meta.get("modified_at", 0)),
				})
		dir_name = root.get_next()
	root.list_dir_end()
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["modified_at"]) > int(b["modified_at"]))
	return result


## 新建项目（含一个默认维度和一张空地图），返回项目 id
func create_project(project_name: String) -> String:
	var id := gen_id("proj")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(assets_dir(id)))
	var data := _default_data(id, project_name)
	save_project(id, data)
	return id


## 删除项目：移入系统回收站（可恢复），不做物理删除
## 实测（Godot 4.7.2 / Windows）：move_to_trash 移入回收站成功但返回 false，
## 返回值不可靠，以"目录已从原位置消失"为判定标准
func delete_project(project_id: String) -> bool:
	var abs_path := ProjectSettings.globalize_path(project_dir(project_id))
	if not DirAccess.dir_exists_absolute(abs_path):
		return false
	OS.move_to_trash(abs_path)
	return not DirAccess.dir_exists_absolute(abs_path)


func load_project(project_id: String) -> Dictionary:
	return _read_json("%s/project.json" % project_dir(project_id))


func save_project(project_id: String, data: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(project_dir(project_id)))
	var meta: Dictionary = data.get("meta", {})
	meta["modified_at"] = now()
	data["meta"] = meta
	return _write_json("%s/project.json" % project_dir(project_id), data)


# ---------- 数据构造 ----------

func gen_id(prefix: String) -> String:
	var hex := "0123456789abcdef"
	var out := ""
	for i in range(8):
		out += hex[randi() % hex.length()]
	return "%s_%s" % [prefix, out]


func now() -> int:
	return int(Time.get_unix_time_from_system())


func new_text_item(content: String) -> Dictionary:
	return {
		"id": gen_id("txt"),
		"content": content,
		"offset": [0.0, 24.0],
		"font_size": 16,
		"color": "#ffffff",
	}


func new_icon_item(path: String) -> Dictionary:
	return {"id": gen_id("icon"), "path": path, "offset": [0.0, 0.0], "size": 32.0, "scale": 1.0}


## 注释元素构造（悬浮注释有序元素流：text / icon / newline / separator）
func new_tip_element(kind: String) -> Dictionary:
	match kind:
		"text":
			var t := new_text_item("注释文本")
			t["type"] = "text"
			return t
		"icon":
			var i := new_icon_item("")
			i["type"] = "icon"
			return i
		"newline":
			return {"id": gen_id("nl"), "type": "newline"}
		"separator":
			return {
				"id": gen_id("sep"),
				"type": "separator",
				"length": 120.0,
				"width": 2.0,
				"color": "#ffffff",
			}
	return {}


func new_component(pos: Vector2) -> Dictionary:
	return {
		"id": gen_id("cmp"),
		"template_id": null,
		"position": [pos.x, pos.y],
		"rotation": 0.0,
		"scale": 1.0,
		"icons": [],
		"texts": [],
		"jump": null,
	}


## 模板 = 一份组件数据 + 名字，项目级共享
func new_template(comp_data: Dictionary, template_name: String) -> Dictionary:
	var tpl: Dictionary = comp_data.duplicate(true)
	tpl["name"] = template_name
	tpl["id"] = gen_id("cmp")
	tpl["template_id"] = null
	tpl["jump"] = null
	return tpl


## 从模板实例化组件：新 id、落到指定位置，其余内容复制
func component_from_template(template_data: Dictionary, pos: Vector2) -> Dictionary:
	var comp: Dictionary = template_data.duplicate(true)
	comp.erase("name")
	comp["id"] = gen_id("cmp")
	comp["template_id"] = String(template_data.get("id", ""))  # 记录来源模板，供同步
	comp["position"] = [pos.x, pos.y]
	return comp


func new_region(kind: String, data: Dictionary, color: Color, tag: String) -> Dictionary:
	return {
		"id": gen_id("reg"),
		"kind": kind,  # "rect" / "polygon" / "brush"
		"color": color.to_html(false),
		"tag": tag,
		"data": data,
	}


## 坐标标定点：地图像素位置 + 该处在游戏中的坐标
## 步长由 原点(游戏坐标 0,0) 与标定点两点计算
func new_calibration_point(pixel: Vector2, game: Vector2) -> Dictionary:
	return {
		"id": gen_id("cal"),
		"pixel": [pixel.x, pixel.y],
		"game": [game.x, game.y],
	}


# ---------- 资源 ----------

## 从项目 assets 加载图片为纹理；路径为项目内相对路径
func load_texture_from_project(project_id: String, rel_path: String) -> Texture2D:
	if rel_path == "":
		return null
	var abs := ProjectSettings.globalize_path("%s/%s" % [project_dir(project_id), rel_path])
	if not FileAccess.file_exists(abs):
		return null
	var img := Image.load_from_file(abs)
	if img == null:
		return null
	return ImageTexture.create_from_image(img)


## 把外部图片复制进项目 assets，返回相对路径；失败返回空串
func import_image(project_id: String, src_abs_path: String) -> String:
	var ext := src_abs_path.get_extension().to_lower()
	var dest_rel := "assets/img_%s.%s" % [gen_id("f"), ext]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(assets_dir(project_id)))
	var dest_abs := ProjectSettings.globalize_path("%s/%s" % [project_dir(project_id), dest_rel])
	if DirAccess.copy_absolute(src_abs_path, dest_abs) == OK:
		return dest_rel
	return ""


# ---------- 私有 ----------

func _default_data(id: String, project_name: String) -> Dictionary:
	var dim_id := gen_id("dim")
	return {
		"version": FORMAT_VERSION,
		"meta": {"id": id, "name": project_name, "created_at": now(), "modified_at": now()},
		"templates": [],
		"dimensions": [_new_dimension(dim_id, "主维度")],
	}


## 新地图数据（供项目默认结构与运行时"新建地图"共用）
func new_map_data(map_name: String, pos: Vector2) -> Dictionary:
	return {
		"id": gen_id("map"),
		"name": map_name,
		"background_image": "",
		"transform": {"position": [pos.x, pos.y], "rotation": 0.0, "scale": 1.0},
		"coordinate_system": {
			"enabled": false,
			"origin": [0.0, 0.0],
			"step": [100.0, 100.0],
			"axis": {"x": 1, "y": 1, "swapped": false},  # 1=右/下，-1=左/上；swapped=X/Y 互换
		},
		"reference_images": [],  # 参考图 [{id, path, opacity, position, rotation, scale, visible}]
		"regions": [],
		"components": [],
	}


## 参考图：叠在地图上的辅助图（如游戏截图），可调透明度/位置/缩放/旋转
func new_reference_image(path: String) -> Dictionary:
	return {
		"id": gen_id("ref"),
		"path": path,
		"opacity": 0.5,
		"position": [0.0, 0.0],
		"rotation": 0.0,
		"scale": 1.0,
		"visible": true,
	}


func _new_dimension(dim_id: String, dim_name: String) -> Dictionary:
	return {
		"id": dim_id,
		"name": dim_name,
		"background": {"image": "", "color": "#1c1c26"},
		"maps": [new_map_data("地图 1", Vector2.ZERO)],
	}


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func _write_json(path: String, data: Dictionary) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "\t"))
	return true
