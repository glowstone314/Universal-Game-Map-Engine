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

var _background: Sprite2D
var _placeholder: Polygon2D
var _component_layer: Node2D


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

	_component_layer = Node2D.new()
	_component_layer.name = "ComponentLayer"
	add_child(_component_layer)

	var img_path := String(data.get("background_image", ""))
	if img_path != "":
		_background.texture = Store.load_texture_from_project(project_id, img_path)
	_placeholder.visible = _background.texture == null
	if _background.texture != null:
		bg_size = Vector2(_background.texture.get_size())


func set_background_image(rel_path: String) -> void:
	map_data["background_image"] = rel_path
	if rel_path == "":
		_background.texture = null
		_placeholder.visible = true
		bg_size = PLACEHOLDER_SIZE
		return
	_background.texture = Store.load_texture_from_project(project_id, rel_path)
	_placeholder.visible = _background.texture == null
	if _background.texture != null:
		bg_size = Vector2(_background.texture.get_size())


func rebuild_components() -> void:
	for node in component_nodes:
		node.queue_free()
	component_nodes.clear()
	var comps: Array = map_data.get("components", [])
	for comp_data: Dictionary in comps:
		var node := ComponentNode.new()
		_component_layer.add_child(node)
		node.setup(comp_data, project_id)
		component_nodes.append(node)


## 地图中心的世界坐标（用于打开时把视图对准地图）
func center_world() -> Vector2:
	return to_global(bg_size * 0.5)
