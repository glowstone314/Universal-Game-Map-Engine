class_name CoordOverlay
extends Node2D
## 坐标系统覆盖层：背景图上按 origin + step 画参考网格，origin 处画十字标记。
## 仅在 coordinate_system.enabled 时可见。

var enabled := false
var origin := Vector2.ZERO
var step := Vector2(100.0, 100.0)
var bg_size := Vector2.ZERO

const GRID_COLOR := Color(1.0, 1.0, 1.0, 0.25)
const GRID_WIDTH := 1.5
const ORIGIN_COLOR := Color(1.0, 0.9, 0.3, 0.9)


func configure(cs: Dictionary, map_bg_size: Vector2) -> void:
	enabled = bool(cs.get("enabled", false))
	var o: Array = cs.get("origin", [0.0, 0.0])
	var s: Array = cs.get("step", [100.0, 100.0])
	origin = Vector2(float(o[0]), float(o[1]))
	step = Vector2(maxf(float(s[0]), 1.0), maxf(float(s[1]), 1.0))
	bg_size = map_bg_size
	queue_redraw()


func _draw() -> void:
	if not enabled or bg_size == Vector2.ZERO:
		return
	# 网格：从 origin 向两侧按 step 铺满背景区域
	var x := origin.x - ceilf(origin.x / step.x) * step.x
	while x <= bg_size.x:
		if x >= 0.0:
			draw_line(Vector2(x, 0.0), Vector2(x, bg_size.y), GRID_COLOR, GRID_WIDTH, true)
		x += step.x
	var y := origin.y - ceilf(origin.y / step.y) * step.y
	while y <= bg_size.y:
		if y >= 0.0:
			draw_line(Vector2(0.0, y), Vector2(bg_size.x, y), GRID_COLOR, GRID_WIDTH, true)
		y += step.y
	# 原点十字
	if Rect2(Vector2.ZERO, bg_size).has_point(origin):
		draw_line(origin + Vector2(-14, 0), origin + Vector2(14, 0), ORIGIN_COLOR, 2.0, true)
		draw_line(origin + Vector2(0, -14), origin + Vector2(0, 14), ORIGIN_COLOR, 2.0, true)
		draw_arc(origin, 6.0, 0.0, TAU, 24, ORIGIN_COLOR, 1.5, true)
