class_name RegionLayer
extends Node2D
## 区域填色渲染层：绘制所属地图的全部区域（rect / polygon / brush），
## 并负责命中检测；编辑中的预览形状由编辑器每帧写入 preview。

var region_data: Array = []  # 指向 map_data["regions"]，引用同源
var preview: Dictionary = {}  # {kind, color, points / a,b, width}
var selected_id := ""  # 当前选中区域的 id（绘制编辑手柄）


func setup(regions: Array) -> void:
	region_data = regions
	queue_redraw()


func clear_preview() -> void:
	if not preview.is_empty():
		preview = {}
		queue_redraw()


func _to_points(arr: Array) -> PackedVector2Array:
	return Geo.arr_to_points(arr)


func _draw() -> void:
	for r: Dictionary in region_data:
		_draw_region(r, false)
	if not preview.is_empty():
		_draw_region(preview, true)
	if selected_id != "":
		for r: Dictionary in region_data:
			if String(r.get("id", "")) == selected_id:
				_draw_handles(r)
				break


## 选中区域的编辑手柄：矩形 = a/b 两个对角点；多边形 = 每个顶点
func _draw_handles(r: Dictionary) -> void:
	var kind := String(r.get("kind", ""))
	if kind != "rect" and kind != "polygon":
		return
	var cam := get_viewport().get_camera_2d()
	var zoom := cam.zoom.x if cam != null else 1.0
	var handle_r := 8.0 / maxf(zoom * absf(global_scale.x), 0.0001)
	var data: Dictionary = r.get("data", {})
	var handle_color := Color(1.0, 1.0, 1.0, 0.95)
	var outline := Color(0.0, 0.0, 0.0, 0.8)
	var pts := PackedVector2Array()
	if kind == "rect":
		pts.append(Geo.vec2(data.get("a", [0.0, 0.0])))
		pts.append(Geo.vec2(data.get("b", [0.0, 0.0])))
	else:
		pts = Geo.arr_to_points(data.get("points", []))
	for p in pts:
		draw_circle(p, handle_r, handle_color)
		draw_arc(p, handle_r, 0.0, TAU, 20, outline, maxf(handle_r * 0.15, 1.0), true)


func _draw_region(r: Dictionary, is_preview: bool) -> void:
	var color := Color(String(r.get("color", "#808080")))
	if is_preview:
		color.a *= 0.6
	var kind := String(r.get("kind", ""))
	var data: Dictionary = r.get("data", {})
	match kind:
		"rect":
			var a := Geo.vec2(data.get("a", [0.0, 0.0]))
			var b := Geo.vec2(data.get("b", [0.0, 0.0]))
			var rect := Rect2(a, b - a).abs()
			draw_rect(rect, color)
			if is_preview:
				draw_rect(rect, Color(color, 1.0) if color.a < 1.0 else color.lightened(0.3), false, 1.5)
		"polygon":
			var pts := _to_points(data.get("points", []))
			if pts.size() >= 3:
				draw_colored_polygon(pts, color)
			if is_preview:
				for p in pts:
					draw_circle(p, 3.0, Color(1.0, 1.0, 1.0, 0.8))
		"brush":
			var width := float(data.get("width", 24.0))
			var pts := _to_points(data.get("points", []))
			if pts.size() >= 2:
				draw_polyline(pts, color, width, true)
				# 补端点圆头
				draw_circle(pts[0], width * 0.5, color)
				draw_circle(pts[pts.size() - 1], width * 0.5, color)
			elif pts.size() == 1:
				draw_circle(pts[0], width * 0.5, color)


# ---------- 命中检测 ----------

## 返回命中的区域字典（后画的优先），未命中返回空字典
func region_at(local_pos: Vector2) -> Dictionary:
	for i in range(region_data.size() - 1, -1, -1):
		var r: Dictionary = region_data[i]
		if hit_region(r, local_pos):
			return r
	return {}


static func hit_region(r: Dictionary, local_pos: Vector2) -> bool:
	var kind := String(r.get("kind", ""))
	var data: Dictionary = r.get("data", {})
	match kind:
		"rect":
			var a := Geo.vec2(data.get("a", [0.0, 0.0]))
			var b := Geo.vec2(data.get("b", [0.0, 0.0]))
			return Rect2(a, b - a).abs().has_point(local_pos)
		"polygon":
			var pts := _to_points_static(data.get("points", []))
			return pts.size() >= 3 and Geometry2D.is_point_in_polygon(local_pos, pts)
		"brush":
			var width := float(data.get("width", 24.0))
			var pts := _to_points_static(data.get("points", []))
			var threshold := width * 0.5 + 8.0
			for i in pts.size():
				if pts[i].distance_to(local_pos) < threshold:
					return true
			for i in range(pts.size() - 1):
				if Geometry2D.get_closest_point_to_segment(local_pos, pts[i], pts[i + 1]).distance_to(local_pos) < threshold:
					return true
			return false
	return false


static func _to_points_static(arr: Array) -> PackedVector2Array:
	return Geo.arr_to_points(arr)
