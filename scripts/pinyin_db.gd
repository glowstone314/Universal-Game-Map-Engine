class_name PinyinDB
extends RefCounted

## 拼音排序辅助：把含汉字的字符串转为「读音排序键」。
## 数据来自 res://data/pinyin.txt（来源 mozillazg/pinyin-data，44440 字，
## 已去声调、取首读音、纯 ASCII）。数据缺失时退化为原字符排序，不崩溃。

const DB_PATH := "res://data/pinyin.txt"

static var _db: Dictionary = {}
static var _loaded := false


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(DB_PATH, FileAccess.READ)
	if f == null:
		push_warning("拼音数据缺失：%s（汉字将按码点排序）" % DB_PATH)
		return
	while not f.eof_reached():
		var line := f.get_line()
		var sp := line.find(" ")
		if sp < 2:
			continue
		var cp := line.substr(0, sp).hex_to_int()
		if cp > 0:
			_db[String.chr(cp)] = line.substr(sp + 1)


## 生成排序键：汉字替换为其拼音（无声调），其余字符原样小写。
## 例：「安徽」→ "anhui"，"中国.png" → "zhongguo.png"
static func sort_key(text: String) -> String:
	_ensure_loaded()
	var out := ""
	for ch in text:
		if _db.has(ch):
			out += _db[ch]
		else:
			out += ch.to_lower()
	return out
