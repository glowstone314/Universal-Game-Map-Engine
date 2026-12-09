extends SceneTree
## 探针：验证 OS.move_to_trash 在窗口模式（非 headless）下是否可用
##   godot --script res://tests/trash_probe.gd

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var store: Node = root.get_node("/root/Store")
	var pid: String = store.create_project("回收站探针")
	var abs := ProjectSettings.globalize_path(store.project_dir(pid))
	print("probe dir: %s exists=%s" % [abs, DirAccess.dir_exists_absolute(abs)])
	var ok: bool = OS.move_to_trash(abs)
	print("move_to_trash -> %s" % ok)
	print("after: dir_exists=%s" % DirAccess.dir_exists_absolute(abs))
	# 若失败则清理测试残留（探针数据，直接删）
	if DirAccess.dir_exists_absolute(abs):
		_rmtree(abs)
	quit(0 if ok else 1)


func _rmtree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var n := dir.get_next()
	while n != "":
		var full := path.path_join(n)
		if dir.current_is_dir():
			_rmtree(full)
		else:
			DirAccess.remove_absolute(full)
		n = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
