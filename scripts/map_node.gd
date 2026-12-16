class_name MapNode
extends Node2D
## 一张地图的运行时节点：背景图（或占位色块）+ 组件层。
## position/rotation/scale 来自地图数据 transform。

const PLACEHOLDER_COLOR := Color("#262637")
const PLACEHOLDER_SIZE := Vector2(1920, 1080)

var map_data: Dictionary
var project_id := ""
var component_nodes: Array[ComponentNode] = []
var bg_size := PLACEHOLDER_SIZE
var bg_image: Image = null  # 保留原始像素，供吸管取色

var _background: Sprite2D
var _placeholder: Polygon2D
var ref_layer: Node2D  # 参考图层：背景之上、组件/区域之下
var _component_layer: Node2D
var region_layer: RegionLayer
var coord_overlay: CoordOverlay


func setup(data: Dictionary, owner_project_id: String) -> void:
	map_data = data
	project_id = owner_project_id

	var t: Dictionary = data.get("transform", {})
	var pos: Array = t.get("position", [0.0, 0.0])
	position = Vector2(float(pos[0]), float(pos[1]))
	rotation = float(t.get("rotation", 0.0))
	scale = Vector2.ONE * float(t.get("scale", 1.0))

	_placeholder = Polygon2D.new()
	_placeholder.polygon = PackedVector2Array([
		Vector2.ZERO,
		Vector2(PLACEHOLDER_SIZE.x, 0.0),
		PLACEHOLDER_SIZE,
		Vector2(0.0, PLACEHOLDER_SIZE.y),
	])
	_placeholder.color = PLACEHOLDER_COLOR
	add_child(_placeholder)

	_background = Sprite2D.new()
	_background.centered = false  # 背景图左上角对齐地图原点，坐标系统按像素定位
	add_child(_background)

	ref_layer = Node2D.new()
	ref_layer.name = "RefLayer"
	add_child(ref_layer)
	rebuild_reference_images()

	_component_layer = Node2D.new()
	_component_layer.name = "ComponentLayer"
	add_child(_component_layer)

	region_layer = RegionLayer.new()
	region_layer.name = "RegionLayer"
	add_child(region_layer)
	region_layer.setup(data.get("regions", []))

	coord_overlay = CoordOverlay.new()
	coord_overlay.name = "CoordOverlay"
	add_child(coord_overlay)
	coord_overlay.configure(data.get("coordinate_system", {}), PLACEHOLDER_SIZE)

	var img_path := String(data.get("background_image", ""))
	if img_path != "":
		_load_background(img_path)


func _load_background(rel_path: String) -> void:
	_background.texture = Store.load_texture_from_project(project_id, rel_path)
	_placeholder.visible = _background.texture == null
	if _background.texture != null:
		bg_size = Vector2(_background.texture.get_size())
		coord_overlay.configure(map_data.get("coordinate_system", {}), bg_size)
		# 保留原始 Image 供吸管取像素
		var abs := ProjectSettings.globalize_path("%s/%s" % [Store.project_dir(project_id), rel_path])
		bg_image = Image.load_from_file(abs)


func set_background_image(rel_path: String) -> void:
	map_data["background_image"] = rel_path
	if rel_path == "":
		_background.texture = null
		_placeholder.visible = true
		bg_size = PLACEHOLDER_SIZE
		bg_image = null
		coord_overlay.configure(map_data.get("coordinate_system", {}), bg_size)
		return
	_load_background(rel_path)


## 吸管：取背景图某像素颜色；越界或无图返回 Color.TRANSPARENT
func sample_pixel(local_pos: Vector2) -> Color:
	if bg_image == null:
		return Color.TRANSPARENT
	var px := Vector2i(local_pos.floor())
	if px.x < 0 or px.y < 0 or px.x >= bg_image.get_width() or px.y >= bg_image.get_height():
		return Color.TRANSPARENT
	return bg_image.get_pixelv(px)


func rebuild_components() -> void:
	for node in component_nodes:
		node.queue_free()
	component_nodes.clear()
	var comps: Array = map_data.get("components", [])
	for comp_data: Dictionary in comps:
		var node := ComponentNode.new()
		node.parent_map = self
		_component_layer.add_child(node)
		node.setup(comp_data, project_id)
		component_nodes.append(node)


## 参考图层重建：每张参考图一个 Sprite2D，属性来自数据
func rebuild_reference_images() -> void:
	for child in ref_layer.get_children():
		child.queue_free()
	var refs: Array = map_data.get("reference_images", [])
	for ref: Dictionary in refs:
		var tex := Store.load_texture_from_project(project_id, String(ref.get("path", "")))
		if tex == null:
			continue
		var spr := Sprite2D.new()
		spr.centered = false
		spr.texture = tex
		spr.position = Geo.vec2(ref.get("position", [0.0, 0.0]))
		spr.rotation = float(ref.get("rotation", 0.0))
		spr.scale = Vector2.ONE * float(ref.get("scale", 1.0))
		spr.modulate = Color(1.0, 1.0, 1.0, float(ref.get("opacity", 0.5)))
		spr.visible = bool(ref.get("visible", true))
		spr.set_meta("ref_id", String(ref.get("id", "")))
		ref_layer.add_child(spr)


## 按 id 取参考图节点
func ref_sprite_by_id(id: String) -> Sprite2D:
	for child in ref_layer.get_children():
		if child is Sprite2D and String((child as Sprite2D).get_meta("ref_id", "")) == id:
			return child
	return null


## 地图中心的世界坐标（用于打开时把视图对准地图）
func center_world() -> Vector2:
	return to_global(bg_size * 0.5)


## 地图内容（参考图/组件）包围盒中心的世界坐标；无内容时回退地图中心。
## 用于初始视口对准实际内容（有底图时 bg_size 占位中心会偏离内容）。
func content_center_world() -> Vector2:
	var points: Array = []
	for spr: Sprite2D in ref_layer.get_children():
		if spr.texture != null:
			var sz: Vector2 = spr.texture.get_size() * spr.scale
			points.append(spr.position + sz * 0.5)
	for cn: ComponentNode in component_nodes:
		points.append(cn.position)
	if points.is_empty():
		return center_world()
	var lo: Vector2 = points[0]
	var hi: Vector2 = points[0]
	for p: Vector2 in points:
		lo = lo.min(p)
		hi = hi.max(p)
	return to_global((lo + hi) * 0.5)


func map_id() -> String:
	return String(map_data.get("id", ""))
