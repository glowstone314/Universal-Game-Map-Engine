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
var editor_settings: Dictionary = {"ui_font_scale": 1.0, "comp_scale_with_view": true}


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
	_settings_dirty = true


func get_editor_setting(key: String, def_val: Variant) -> Variant:
	return editor_settings.get(key, def_val)


## 编辑器设置写入：内存立即生效，落盘防抖。
## 拖拽面板宽度/高度时每帧会写 6 个设置，每次落盘 ~4ms（JSON 写盘），
## 合并为停止操作 0.5s 后一次写盘；退出/切场景时 flush。
const SETTINGS_SAVE_DELAY := 0.5
var _settings_dirty := false
var _settings_save_timer := 0.0

func set_editor_setting(key: String, value: Variant) -> void:
	editor_settings[key] = value
	_settings_dirty = true


func _process(delta: float) -> void:
	if _settings_dirty:
		_settings_save_timer += delta
		if _settings_save_timer >= SETTINGS_SAVE_DELAY:
			flush_editor_settings()


func flush_editor_settings() -> void:
	if not _settings_dirty:
		return
	_settings_dirty = false
	_settings_save_timer = 0.0
	save_editor_settings()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		flush_editor_settings()


func _exit_tree() -> void:
	flush_editor_settings()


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
	_texture_cache.clear()  # 项目级纹理缓存随项目删除一并清理
	_asset_hash_cache.erase(project_id)
	var abs_path := ProjectSettings.globalize_path(project_dir(project_id))
	if not DirAccess.dir_exists_absolute(abs_path):
		return false
	OS.move_to_trash(abs_path)
	return not DirAccess.dir_exists_absolute(abs_path)


func load_project(project_id: String) -> Dictionary:
	var data: Dictionary = _read_json("%s/project.json" % project_dir(project_id))
	# 静默数据规范化：清理历史遗留的重复资产（引用改写 + 删除重复文件）
	if not data.is_empty():
		if dedupe_assets(project_id, data):
			save_project(project_id, data)
		# 图标库自动回填：把项目里已使用的图标全部登记进库（旧项目一次到位）
		var lib_changed := false
		for dim: Dictionary in data.get("dimensions", []):
			for m: Dictionary in dim.get("maps", []):
				for c: Dictionary in m.get("components", []):
					for icon: Dictionary in c.get("icons", []):
						lib_changed = upsert_icon_library(data, String(icon.get("path", ""))) or lib_changed
					var tip: Variant = c.get("tooltip")
					if tip is Dictionary:
						for e: Dictionary in (tip as Dictionary).get("elements", []):
							if String(e.get("type", "")) == "icon":
								lib_changed = upsert_icon_library(data, String(e.get("path", ""))) or lib_changed
		for t: Dictionary in data.get("templates", []):
			for icon: Dictionary in t.get("icons", []):
				lib_changed = upsert_icon_library(data, String(icon.get("path", ""))) or lib_changed
		if lib_changed:
			save_project(project_id, data)
	return data


# ---------- 项目导入 / 导出 ----------

## 项目导出：打包 project.json + assets 为 zip 包（自定义扩展名 .gmproj）
func export_project(project_id: String, dest_abs: String) -> bool:
	var data := load_project(project_id)
	if data.is_empty():
		return false
	var packer := ZIPPacker.new()
	if packer.open(dest_abs) != OK:
		return false
	packer.start_file("project.json")
	packer.write_file(JSON.stringify(data, "\t").to_utf8_buffer())
	packer.close_file()
	# 导出用 A 逻辑：只打包当前数据引用的资产，未使用资源不进包（磁盘上保留，
	# 供撤销恢复使用）
	var refs := {}
	_collect_asset_refs(data, refs)
	var dir := DirAccess.open(assets_dir(project_id))
	if dir != null:
		dir.list_dir_begin()
		var f := dir.get_next()
		while f != "":
			if not dir.current_is_dir() and refs.has("assets/%s" % f):
				var bytes := FileAccess.get_file_as_bytes(
					ProjectSettings.globalize_path("%s/%s" % [assets_dir(project_id), f]))
				packer.start_file("assets/%s" % f)
				packer.write_file(bytes)
				packer.close_file()
			f = dir.get_next()
	packer.close()
	return true


## 项目导入：解压 .gmproj/.zip 为新项目（生成新 id，避免与现有项目冲突）
## 返回 {ok, id, name, error}
func import_project(src_abs: String) -> Dictionary:
	var reader := ZIPReader.new()
	if reader.open(src_abs) != OK:
		return {"ok": false, "error": "无法读取文件（需要 .gmproj / .zip 项目包）"}
	if not reader.file_exists("project.json"):
		reader.close()
		return {"ok": false, "error": "包内缺少 project.json（不是本引擎的项目包）"}
	var parsed: Variant = JSON.parse_string(reader.read_file("project.json").get_string_from_utf8())
	if parsed == null or not (parsed is Dictionary):
		reader.close()
		return {"ok": false, "error": "project.json 解析失败"}
	reader.close()
	var data: Dictionary = parsed
	var proj_name := String(data.get("meta", {}).get("name", "导入项目"))
	var new_id := gen_id("proj")
	var dest_dir := project_dir(new_id)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dest_dir))
	# 二次读取以解压全部内容（project.json 稍后以新 id 重写）
	var reader2 := ZIPReader.new()
	if reader2.open(src_abs) != OK:
		return {"ok": false, "error": "无法读取文件"}
	var failed: Array = []  # 写入失败的文件（导入后资产缺失会表现为图片失效）
	for file_path in reader2.get_files():
		if file_path.ends_with("/") or file_path.contains(".."):
			continue  # 跳过目录项与越界路径（zip 安全）
		var content := reader2.read_file(file_path)
		var abs_dest := ProjectSettings.globalize_path("%s/%s" % [dest_dir, file_path])
		# 必须先建父目录：zip 包内没有目录项，assets/ 不存在时 FileAccess.open
		# 会静默失败，导致导入后所有图片资产（背景图/图标）全部失效
		DirAccess.make_dir_recursive_absolute(abs_dest.get_base_dir())
		var gd := FileAccess.open(abs_dest, FileAccess.WRITE)
		if gd == null:
			failed.append(file_path)
			continue
		gd.store_buffer(content)
		gd.close()
	reader2.close()
	data["meta"]["id"] = new_id
	save_project(new_id, data)
	return {"ok": true, "id": new_id, "name": proj_name, "failed_files": failed}


# ---------- 图标库 ----------

func new_icon_library_item(path: String) -> Dictionary:
	return {"id": gen_id("lib"), "path": path, "name": path.get_file().get_basename()}


## 图标入库：按路径去重（同一资产只登记一次）；返回是否有变更
func upsert_icon_library(data: Dictionary, path: String) -> bool:
	if path == "" or not path.begins_with("assets/"):
		return false
	var lib: Array = data.get("icon_library", [])
	if not data.has("icon_library"):
		data["icon_library"] = lib
	for item: Dictionary in lib:
		if String(item.get("path", "")) == path:
			return false
	lib.append(new_icon_library_item(path))
	return true


## keep_refs：额外保留的资产引用（编辑器传入撤销历史里的引用，保证
## 「删除 → 保存 → 撤销」恢复的组件图片不失效）
func save_project(project_id: String, data: Dictionary, keep_refs: Dictionary = {}) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(project_dir(project_id)))
	var meta: Dictionary = data.get("meta", {})
	meta["modified_at"] = now()
	data["meta"] = meta
	prune_unused_assets(project_id, data, keep_refs)  # 保存时清理未被引用的资产文件
	return _write_json("%s/project.json" % project_dir(project_id), data)


# ---------- 资产清理 ----------

## 递归收集项目数据里所有资产引用（以 "assets/" 开头的字符串）
func _collect_asset_refs(v: Variant, out: Dictionary) -> void:
	if v is Dictionary:
		for k: Variant in v:
			_collect_asset_refs((v as Dictionary)[k], out)
	elif v is Array:
		for e: Variant in v:
			_collect_asset_refs(e, out)
	elif v is String and (v as String).begins_with("assets/"):
		out[v] = true


## 删除 assets/ 下未被项目数据引用的文件；返回删除数量。
## 引用集合从整棵项目数据树收集（图标/底图/参考图/模板/底部面板/图标库等
## 全部字段），不依赖具体字段名，新增引用点无需改这里。
func prune_unused_assets(project_id: String, data: Dictionary, keep_refs: Dictionary = {}) -> int:
	var refs := keep_refs.duplicate()  # 额外保留（撤销历史等）
	_collect_asset_refs(data, refs)
	var dir_abs := ProjectSettings.globalize_path(assets_dir(project_id))
	var dir := DirAccess.open(assets_dir(project_id))
	if dir == null:
		return 0
	var removed := 0
	var stale: Array = []
	dir.list_dir_begin()
	var f := dir.get_next()
	while f != "":
		if not dir.current_is_dir():
			var rel := "assets/%s" % f
			if not refs.has(rel):
				if DirAccess.remove_absolute("%s/%s" % [dir_abs, f]) == OK:
					removed += 1
					stale.append(rel)
		f = dir.get_next()
	if removed > 0:
		_invalidate_asset_cache(project_id)  # 哈希去重表按目录现算，失效即可
		for rel: String in stale:
			_texture_cache.erase("%s|%s" % [project_id, rel])  # 清掉已删文件的纹理缓存
	return removed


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
		"font_size": 36,
		"color": "#ffffff",
		"outline_enabled": false,      # 描边默认关
		"outline_color": "#000000d9",  # 描边颜色
		"outline_size": 4,             # 描边粗细
		"shadow_enabled": false,       # 阴影开关（默认关）
		"shadow_color": "#00000080",   # 阴影颜色
		"shadow_offset": [2.0, 2.0],   # 阴影偏移
	}


func new_icon_item(path: String) -> Dictionary:
	return {
		"id": gen_id("icon"),
		"path": path,
		"offset": [0.0, 0.0],
		"size": 32.0,
		"scale": 1.0,
		"rotation": 0.0,          # 图标自身旋转（度）
		"flip_h": false,          # 水平镜像
		"flip_v": false,          # 垂直镜像
		"follow_rotation": true,  # 副图标：是否随主图标旋转（主图标忽略此字段）
	}


## 注释元素构造（悬浮注释有序元素流：text / icon / newline / separator）
func new_tip_element(kind: String) -> Dictionary:
	match kind:
		"text":
			var t := new_text_item("注释文本")
			t["type"] = "text"
			t["color"] = "#000000"  # 注释卡片白底，文字默认黑色
			t["font_size"] = 24     # 注释文本默认字号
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
				"color": "#000000",  # 白底卡片上默认黑线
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
## 纹理缓存（会话级）：key = 项目id + 资产路径。
## 组件/背景图层频繁重建（每次属性调整都 rebuild），无缓存则每次都从磁盘解码
var _texture_cache := {}

func load_texture_from_project(project_id: String, rel_path: String) -> Texture2D:
	if rel_path == "":
		return null
	var key := "%s|%s" % [project_id, rel_path]
	if _texture_cache.has(key):
		return _texture_cache[key]
	var abs := ProjectSettings.globalize_path("%s/%s" % [project_dir(project_id), rel_path])
	if not FileAccess.file_exists(abs):
		return null
	var img := Image.load_from_file(abs)
	if img == null:
		return null
	# 开启 mipmap：视角大幅缩小时避免摩尔纹/闪烁（显示层用 Linear with Mipmaps）
	if img.is_compressed():
		img.decompress()
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_texture_cache[key] = tex
	return tex


## 把外部图片复制进项目 assets，返回相对路径；失败返回空串
func import_image(project_id: String, src_abs_path: String) -> String:
	# 按内容哈希去重：同一张图重复导入时复用已有资产，不产生重复文件
	var src_hash := FileAccess.get_sha256(src_abs_path)
	if src_hash != "":
		var existing: String = _asset_hash_map(project_id).get(src_hash, "")
		if existing != "":
			return existing
	var ext := src_abs_path.get_extension().to_lower()
	var dest_rel := "assets/img_%s.%s" % [gen_id("f"), ext]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(assets_dir(project_id)))
	var dest_abs := ProjectSettings.globalize_path("%s/%s" % [project_dir(project_id), dest_rel])
	if DirAccess.copy_absolute(src_abs_path, dest_abs) == OK:
		if src_hash != "":
			_asset_hash_map(project_id)[src_hash] = dest_rel
		return dest_rel
	return ""


## 资产去重：按内容哈希找出重复图片，引用改指向保留文件后删除重复文件
## 返回 true 表示数据有变更（调用方负责保存）
func dedupe_assets(project_id: String, data: Dictionary) -> bool:
	var groups := {}  # sha256 -> [rel_path, ...]
	var dir := DirAccess.open(assets_dir(project_id))
	if dir != null:
		dir.list_dir_begin()
		var f := dir.get_next()
		while f != "":
			if not dir.current_is_dir():
				var abs_path := ProjectSettings.globalize_path("%s/%s" % [assets_dir(project_id), f])
				var h := FileAccess.get_sha256(abs_path)
				if h != "":
					if not groups.has(h):
						groups[h] = []
					groups[h].append("assets/%s" % f)
			f = dir.get_next()
	var rewrite := {}  # 重复 rel -> 保留 rel（按文件名排序取第一个）
	for h: String in groups:
		var rels: Array = groups[h]
		if rels.size() < 2:
			continue
		rels.sort()
		var keep: String = rels[0]
		for i in range(1, rels.size()):
			rewrite[rels[i]] = keep
	if rewrite.is_empty():
		_invalidate_asset_cache(project_id)
		return false
	_rewrite_asset_refs(data, rewrite)
	for old_rel: String in rewrite:
		DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s" % [project_dir(project_id), old_rel]))
	_invalidate_asset_cache(project_id)
	return true


## 递归改写数据中的资产路径引用（icons/tooltip 的 path、背景图等）
func _rewrite_asset_refs(node: Variant, rewrite: Dictionary) -> bool:
	var changed := false
	if node is Dictionary:
		for key: String in (node as Dictionary).keys():
			var v: Variant = (node as Dictionary)[key]
			if (key == "path" or key == "background_image" or key == "image") \
					and v is String and rewrite.has(v):
				(node as Dictionary)[key] = rewrite[v]
				changed = true
			elif _rewrite_asset_refs(v, rewrite):
				changed = true
	elif node is Array:
		for v: Variant in (node as Array):
			if _rewrite_asset_refs(v, rewrite):
				changed = true
	return changed


## 项目资产哈希索引（会话内缓存）：sha256 -> 相对路径
var _asset_hash_cache := {}

func _asset_hash_map(project_id: String) -> Dictionary:
	if _asset_hash_cache.has(project_id):
		return _asset_hash_cache[project_id]
	var map := {}
	var dir := DirAccess.open(assets_dir(project_id))
	if dir != null:
		dir.list_dir_begin()
		var f := dir.get_next()
		while f != "":
			if not dir.current_is_dir():
				var h := FileAccess.get_sha256(
					ProjectSettings.globalize_path("%s/%s" % [assets_dir(project_id), f]))
				if h != "" and not map.has(h):
					map[h] = "assets/%s" % f
			f = dir.get_next()
	_asset_hash_cache[project_id] = map
	return map


func _invalidate_asset_cache(project_id: String) -> void:
	_asset_hash_cache.erase(project_id)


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
		"legend": {"items": []},      # 地图图例栏 [{id, icon_path, desc}]（主图标 → 说明）
		"bottom_panel": {"regions": []},  # 底部面板区域（图文/图例，横向排列可调宽）
	}


## 参考图：叠在地图上的辅助图（如游戏截图），可调透明度/位置/缩放/旋转
# ---------- 底部面板 / 图例 ----------

## 底部面板区域：kind = "text_image"（图文）/ "legend"（图例）
func new_bottom_region(kind: String) -> Dictionary:
	var r := {"id": gen_id("br"), "type": kind, "ratio": 1.0}
	if kind == "text_image":
		r["items"] = []  # 统一有序条目:{type:"text"/"image", row, ...}
	else:
		r["source_map_id"] = ""  # 空 = 本地图例；否则调用其他地图的图例
	return r


func new_bottom_text(content: String) -> Dictionary:
	return {"id": gen_id("btx"), "content": content}


func new_legend_item(icon_path: String, desc: String) -> Dictionary:
	return {"id": gen_id("li"), "icon_path": icon_path, "desc": desc}


func new_bottom_region_data() -> Dictionary:
	return {"regions": []}


func new_legend_data() -> Dictionary:
	return {"items": []}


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
