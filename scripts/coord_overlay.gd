class_name CoordOverlay
extends Node2D
## 坐标系统覆盖层：原点十字 + 轴方向箭头 + 标定点标记（不画网格，地图无蒙层）。
## 轴方向箭头由两个标定点自动推导；仅在 coordinate_system.enabled 时可见。

var enabled := false
var origin := Vector2.ZERO  # 纯视觉锚点：只标记坐标轴方向，不参与映射计算
var bg_size := Vector2.ZERO
var calib_points: Array = []  # 标定点 [{pixel, game}, ...]
var axis_x_pixel_dir := Vector2.RIGHT  # +游戏X 的像素方向（由两点标定自动推导）
var axis_y_pixel_dir := Vector2.DOWN   # +游戏Y 的像素方向

const ORIGIN_COLOR := Color(1.0, 0.9, 0.3, 0.9)
const AXIS_X_COLOR := Color(0.4, 0.8, 1.0, 0.9)
const AXIS_Y_COLOR := Color(0.5, 1.0, 0.5, 0.9)


func configure(cs: Dictionary, map_bg_size: Vector2) -> void:
	enabled = bool(cs.get("enabled", false))
	var o: Array = cs.get("origin", [0.0, 0.0])
	origin = Vector2(float(o[0]), float(o[1]))
	bg_size = map_bg_size
	calib_points = cs.get("calibration_points", [])
	var ax: Dictionary = cs.get("axis", {"x": 1, "y": 1, "swapped": false})
	var swapped: bool = bool(ax.get("swapped", false))
	# 轴方向箭头：优先由两个标定点推导（游戏坐标增大的像素方向）；
	# 不足两点时退回 axis 标志（默认右/下）
	axis_x_pixel_dir = Vector2(float(int(ax.get("x", 1))), 0.0)
	axis_y_pixel_dir = Vector2(0.0, float(int(ax.get("y", 1))))
	if calib_points.size() >= 2:
		var p1 := Geo.vec2(calib_points[0]["pixel"])
		var p2 := Geo.vec2(calib_points[1]["pixel"])
		var g1 := Geo.vec2(calib_points[0]["game"])
		var g2 := Geo.vec2(calib_points[1]["game"])
		var dgx := g2.x - g1.x
		var dgy := g2.y - g1.y
		if swapped:
			if absf(dgx) > 0.0001:
				axis_x_pixel_dir = Vector2(0.0, signf((p2.y - p1.y) / dgx))
			if absf(dgy) > 0.0001:
				axis_y_pixel_dir = Vector2(signf((p2.x - p1.x) / dgy), 0.0)
		else:
			if absf(dgx) > 0.0001:
				axis_x_pixel_dir = Vector2(signf((p2.x - p1.x) / dgx), 0.0)
			if absf(dgy) > 0.0001:
				axis_y_pixel_dir = Vector2(0.0, signf((p2.y - p1.y) / dgy))
	queue_redraw()


func _draw() -> void:
	if not enabled or bg_size == Vector2.ZERO:
		return
	# 原点十字（纯视觉锚点，可拖拽；不参与映射计算）
	if Rect2(Vector2.ZERO, bg_size).has_point(origin):
		draw_line(origin + Vector2(-14, 0), origin + Vector2(14, 0), ORIGIN_COLOR, 2.0, true)
		draw_line(origin + Vector2(0, -14), origin + Vector2(0, 14), ORIGIN_COLOR, 2.0, true)
		draw_arc(origin, 6.0, 0.0, TAU, 24, ORIGIN_COLOR, 1.5, true)
	# 轴方向箭头（+X / +Y 指向，由两点标定自动推导）
	_draw_axis_arrow(origin, axis_x_pixel_dir, AXIS_X_COLOR, "+X")
	_draw_axis_arrow(origin, axis_y_pixel_dir, AXIS_Y_COLOR, "+Y")
	# 标定点：圆圈 + 游戏坐标文字
	for i in calib_points.size():
		var p: Dictionary = calib_points[i]
		var px := Geo.vec2(p.get("pixel", [0.0, 0.0]))
		var g := Geo.vec2(p.get("game", [0.0, 0.0]))
		draw_arc(px, 10.0, 0.0, TAU, 32, ORIGIN_COLOR, 2.0, true)
		draw_circle(px, 3.0, ORIGIN_COLOR)
		draw_string(ThemeDB.fallback_font, px + Vector2(14.0, -10.0),
			"P%d (%0.1f, %0.1f)" % [i + 1, g.x, g.y],
			HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ORIGIN_COLOR)


## 从 origin 画一条指向 dir 的带箭头短轴，并标注轴名
func _draw_axis_arrow(from: Vector2, dir: Vector2, color: Color, axis_name: String) -> void:
	var tip := from + dir * 28.0
	draw_line(from, tip, color, 2.0, true)
	var side := Vector2(dir.y, -dir.x)  # 垂直方向
	draw_line(tip, tip - dir * 8.0 + side * 5.0, color, 2.0, true)
	draw_line(tip, tip - dir * 8.0 - side * 5.0, color, 2.0, true)
	draw_string(ThemeDB.fallback_font, tip + dir * 4.0 + Vector2(2.0, 4.0),
		axis_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)
