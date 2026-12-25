class_name ComponentNode
extends Node2D
## 组件节点：图标 + 文本 的容器。
## 数据变化后整体重建子节点，简单可靠（组件数量级很小，不做增量更新）。

var comp_data: Dictionary
var project_id := ""
var parent_map: MapNode = null  # 所属地图节点，用于点击聚焦/跨地图选择
var view_camera: Camera2D = null  # 视图旋转补偿用，由编辑器注入
var scale_with_view := true  # 是否随视角缩放（false 时保持屏幕大小恒定）
var hover_target := 1.0  # 悬停目标倍率（编辑器每帧设置：悬停 1.25 / 否则 1.0）
var _hover_anim := 1.0   # 当前悬停倍率（过渡动画）

const HOVER_ANIM_SPEED := 14.0

## 视图旋转时组件保持屏幕竖直：地图/区域随视图转，图标与文字不转；
## 悬停时平滑放大到目标倍率
func _process(delta: float) -> void:
	if view_camera != null and is_instance_valid(view_camera) and not comp_data.is_empty():
		global_rotation = view_camera.rotation + float(comp_data.get("rotation", 0.0))
	_hover_anim = lerpf(_hover_anim, hover_target, 1.0 - exp(-HOVER_ANIM_SPEED * delta))
	# 关闭「随视角缩放」时按 1/zoom 补偿，组件保持屏幕大小恒定
	var view_comp := 1.0
	if not scale_with_view and view_camera != null and is_instance_valid(view_camera):
		view_comp = 1.0 / maxf(view_camera.zoom.x, 0.0001)
	scale = Vector2.ONE * float(comp_data.get("scale", 1.0)) * _hover_anim * view_comp

var selected := false:
	set(value):
		selected = value
		queue_redraw()


func setup(data: Dictionary, owner_project_id: String) -> void:
	comp_data = data
	project_id = owner_project_id
	position = Geo.vec2(data.get("position", [0.0, 0.0]))
	rotation = float(data.get("rotation", 0.0))
	scale = Vector2.ONE * float(data.get("scale", 1.0))
	_rebuild_children()
	call_deferred("_center_labels")


func refresh_visual() -> void:
	_rebuild_children()
	call_deferred("_center_labels")


func _rebuild_children() -> void:
	for child in get_children():
		child.queue_free()
	# 图标：第一个为主图标，之后为副图标。
	# 副图标可自定义偏移/旋转，并可选择是否随主图标旋转（绕主图标中心转）
	var main_rot := 0.0
	var main_pos := Vector2.ZERO
	var icons: Array = comp_data.get("icons", [])
	for i in icons.size():
		var item: Dictionary = icons[i]
		var sprite := _make_icon(item)
		var off := Geo.vec2(item.get("offset", [0.0, 0.0]))
		var own_rot := float(item.get("rotation", 0.0))
		if i == 0:
			main_rot = own_rot
			main_pos = off
			sprite.position = off
			sprite.rotation_degrees = own_rot
		elif bool(item.get("follow_rotation", true)):
			sprite.position = main_pos + off.rotated(deg_to_rad(main_rot))
			sprite.rotation_degrees = own_rot + main_rot
		else:
			sprite.position = main_pos + off
			sprite.rotation_degrees = own_rot
		add_child(sprite)
	for text in comp_data.get("texts", []):
		add_child(_make_label(text))


func _make_icon(item: Dictionary) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.name = "Icon"
	var tex := Store.load_texture_from_project(project_id, String(item.get("path", "")))
	sprite.texture = tex
	if tex != null:
		var want := float(item.get("size", 32.0))
		var longest := maxf(float(tex.get_width()), float(tex.get_height()))
		# 基础适配比例（长边压到 size）× 用户缩放
		var base := want / longest if longest > 0.0 else 1.0
		sprite.scale = Vector2.ONE * base * float(item.get("scale", 1.0))
	# 镜像：水平 / 垂直翻转（Sprite2D 原生 flip，不影响缩放与旋转）
	sprite.flip_h = bool(item.get("flip_h", false))
	sprite.flip_v = bool(item.get("flip_v", false))
	# 位置与旋转由 _rebuild_children 统一处理（涉及主/副图标跟随逻辑）
	return sprite


func _make_label(item: Dictionary) -> Label:
	var label := Label.new()
	label.name = "Text"
	label.text = String(item.get("content", ""))
	label.position = Geo.vec2(item.get("offset", [0.0, 24.0]))
	label.add_theme_font_size_override("font_size", int(item.get("font_size", 16)))
	label.add_theme_color_override("font_color", Color(String(item.get("color", "#ffffff"))))
	# 描边：可开关/自定义颜色与粗细（默认开，深色描边保证在浅色背景图上可读）
	if bool(item.get("outline_enabled", true)):
		label.add_theme_color_override("font_outline_color",
			Color(String(item.get("outline_color", "#000000d9"))))
		label.add_theme_constant_override("outline_size", int(item.get("outline_size", 4)))
	# 阴影：可开关/自定义颜色与偏移（默认关）
	if bool(item.get("shadow_enabled", false)):
		label.add_theme_color_override("font_shadow_color",
			Color(String(item.get("shadow_color", "#00000080"))))
		var soff := Geo.vec2(item.get("shadow_offset", [2.0, 2.0]))
		label.add_theme_constant_override("shadow_offset_x", int(round(soff.x)))
		label.add_theme_constant_override("shadow_offset_y", int(round(soff.y)))
	return label


## Label 默认左上角对齐 offset，这里改为以 offset 为中心
func _center_labels() -> void:
	for child in get_children():
		if child is Label:
			child.position -= child.size * 0.5


func _draw() -> void:
	# 跳转组件标识：绿色圆环 + 出口箭头
	if comp_data.get("jump") != null:
		var green := Color(0.3, 0.9, 0.5, 0.9)
		draw_arc(Vector2.ZERO, 20.0, 0.0, TAU, 32, green, 2.0, true)
		draw_colored_polygon(
			PackedVector2Array([Vector2(16.0, -4.0), Vector2(28.0, 0.0), Vector2(16.0, 4.0)]), green)
	if selected:
		draw_arc(Vector2.ZERO, 28.0, 0.0, TAU, 40, Color(0.4, 0.8, 1.0, 0.9), 2.0, true)
		draw_circle(Vector2.ZERO, 3.0, Color(0.4, 0.8, 1.0, 0.9))
