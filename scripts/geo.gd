class_name Geo
extends RefCounted
## 纯几何/数据换算工具。不引用任何 autoload，保证在任何脚本环境
## （含 --script 测试模式）都能独立编译。

## 数据里 [x, y] 数组 → Vector2
static func vec2(arr: Variant) -> Vector2:
	var a: Array = arr
	return Vector2(float(a[0]), float(a[1]))


## PackedVector2Array → [[x,y], ...]（JSON 可存）
static func points_to_arr(pts: PackedVector2Array) -> Array:
	var arr: Array = []
	for p in pts:
		arr.append([p.x, p.y])
	return arr


## [[x,y], ...] → PackedVector2Array
static func arr_to_points(arr: Array) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for p: Array in arr:
		pts.append(Vector2(float(p[0]), float(p[1])))
	return pts
