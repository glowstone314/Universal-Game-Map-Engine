class_name CoordOverlay
extends Node2D
## 坐标系统覆盖层：背景图上按 origin + step 画参考网格，origin 处画十字标记。
## 仅在 coordinate_system.enabled 时可见。

var enabled := false
var origin := Vector2.ZERO
var step := Vector2(100.0, 100.0)
var bg_size := Vector2.ZERO
var calib_points: Array = []  # 标定点 [{pixel, game}, ...]
var dir_x := 1  # 轴方向：1=右  -1=左
var dir_y := 1  # 轴方向：1=下  -1=上
var swapped := false  # XY 互换：游戏 X 沿屏幕纵向、游戏 Y 沿屏幕横向
var show_grid := false  # 网格参考线（默认不画：用户要求地图上无半透明蒙层）

const GRID_COLOR := Color(1.0, 1.0, 1.0, 0.25)
const GRID_WIDTH := 1.5
const ORIGIN_COLOR := Color(1.0, 0.9, 0.3, 0.9)
const AXIS_X_COLOR := Color(0.4, 0.8, 1.0, 0.9)
const AXIS_Y_COLOR := Color(0.5, 1.0, 0.5, 0.9)


func configure(cs: Dictionary, map_bg_size: Vector2) -> void:
	enabled = bool(cs.get("enabled", false))
	var o: Array = cs.get("origin", [0.0, 0.0])
	var s: Array = cs.get("step", [100.0, 100.0])
	origin = Vector2(float(o[0]), float(o[1]))
	step = Vector2(maxf(float(s[0]), 1.0), maxf(float(s[1]), 1.0))
	bg_size = map_bg_size
	calib_points = cs.get("calibration_points", [])
	var ax: Dictionary = cs.get("axis", {"x": 1, "y": 1})
	dir_x = int(ax.get("x", 1))
	dir_y = int(ax.get("y", 1))
	swapped = bool(ax.get("swapped", false))
	queue_redraw()


func _draw() -> void:
	if not enabled or bg_size == Vector2.ZERO:
		return
	# 网格参考线（show_grid 默认关闭，地图上不蒙半透明层）
	if show_grid:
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
	# 轴方向箭头（+X / +Y 指向；XY 互换时 +X 沿屏幕纵向、+Y 沿屏幕横向）
	if swapped:
		_draw_axis_arrow(origin, Vector2(0.0, dir_y), AXIS_X_COLOR, "+X")
		_draw_axis_arrow(origin, Vector2(dir_x, 0.0), AXIS_Y_COLOR, "+Y")
	else:
		_draw_axis_arrow(origin, Vector2(dir_x, 0.0), AXIS_X_COLOR, "+X")
		_draw_axis_arrow(origin, Vector2(0.0, dir_y), AXIS_Y_COLOR, "+Y")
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
