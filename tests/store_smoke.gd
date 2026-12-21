extends SceneTree
## 数据层冒烟测试（headless 运行）：
##   godot --headless --script res://tests/store_smoke.gd
## 覆盖：创建项目 → 列表 → 加载 → 追加组件并保存 → 重新加载校验 → 删除（回收站）

var _failures := 0


func _init() -> void:
	# 等待 autoload 就绪后再执行
	call_deferred("_run")


func _run() -> void:
	var store: Node = root.get_node("/root/Store")
	if store == null:
		_fail("Store autoload 未注册")
		_finish()
		return

	# 1. 创建项目
	var pid: String = store.create_project("冒烟测试项目")
	if pid == "":
		_fail("create_project 未返回 id")
		_finish()
		return
	_ok("创建项目：%s" % pid)

	# 2. 列表中可见
	var found := false
	for info: Dictionary in store.list_projects():
		if String(info["id"]) == pid:
			found = true
	if not found:
		_fail("list_projects 未包含新项目")
	_ok("list_projects 包含新项目" if found else "")

	# 3. 加载并检查默认结构
	var data: Dictionary = store.load_project(pid)
	if data.is_empty():
		_fail("load_project 返回空")
		_finish()
		return
	var dims: Array = data.get("dimensions", [])
	if dims.is_empty() or (dims[0].get("maps", []) as Array).is_empty():
		_fail("默认维度/地图缺失")
	_ok("默认结构完整（1 维度 / 1 地图）")

	# 4. 追加组件/区域/模板并保存
	var comp: Dictionary = store.new_component(Vector2(128, 256))
	comp["texts"].append(store.new_text_item("物资点"))
	(dims[0]["maps"][0] as Dictionary)["components"].append(comp)
	(dims[0]["maps"][0] as Dictionary)["regions"].append(
		store.new_region("rect", {"a": [0.0, 0.0], "b": [100.0, 80.0]}, Color(0.2, 0.5, 0.9), "water"))
	if not data.has("templates"):
		data["templates"] = []
	data["templates"].append(store.new_template(comp, "物资点模板"))
	data["meta"]["name"] = "冒烟测试项目-改名"
	if not store.save_project(pid, data):
		_fail("save_project 失败")
	_ok("保存成功")

	# 5. 重新加载校验
	var data2: Dictionary = store.load_project(pid)
	var comps: Array = (data2["dimensions"][0]["maps"][0] as Dictionary)["components"]
	var regions: Array = (data2["dimensions"][0]["maps"][0] as Dictionary)["regions"]
	var templates: Array = data2.get("templates", [])
	if comps.size() != 1:
		_fail("重载后组件数量 != 1")
	elif String(comps[0]["id"]) != String(comp["id"]):
		_fail("重载后组件 id 不一致")
	elif (comps[0]["texts"] as Array).size() != 1:
		_fail("重载后文本丢失")
	else:
		_ok("重载后组件/文本完整，坐标 %s" % str(comps[0]["position"]))
	if regions.size() != 1:
		_fail("重载后区域数量 != 1")
	elif String(regions[0]["kind"]) != "rect" or String(regions[0]["tag"]) != "water":
		_fail("重载后区域 kind/tag 不一致")
	elif RegionLayer.hit_region(regions[0], Vector2(50, 40)) != true \
			or RegionLayer.hit_region(regions[0], Vector2(150, 40)) != false:
		_fail("矩形区域命中检测错误")
	else:
		_ok("区域存读与命中检测正确")
	if templates.size() != 1:
		_fail("重载后模板数量 != 1")
	else:
		var inst: Dictionary = store.component_from_template(templates[0], Vector2(10, 20))
		if String(inst["id"]) == String(comp["id"]) or not inst.has("texts"):
			_fail("模板实例化异常")
		elif inst["position"][0] != 10.0:
			_fail("模板实例化位置错误")
		elif inst.has("name"):
			_fail("实例化后不应带模板 name 字段")
		else:
			_ok("模板实例化正确（新 id / 新位置 / 无 name）")

	# 6. 资产去重：导入复用 + 存量重复清理（引用改写 + 删除重复文件）
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.5, 0.6, 0.7))
	var src_path := ProjectSettings.globalize_path("user://smoke_src.png")
	img.save_png(src_path)
	var rel1: String = store.import_image(pid, src_path)
	var rel2: String = store.import_image(pid, src_path)
	if rel1 == "" or rel1 != rel2:
		_fail("同图重复导入未复用资产（%s vs %s）" % [rel1, rel2])
	else:
		_ok("同图重复导入复用同一资产文件")
	# 项目引用 rel1 并保存（保存时清理未引用资产；此时还没有重复文件）
	var assets_abs: String = ProjectSettings.globalize_path(store.assets_dir(pid))
	var ic: Dictionary = store.new_icon_item(rel1)
	(data["dimensions"][0]["maps"][0]["components"][0]["icons"] as Array).append(ic)
	if not store.save_project(pid, data):
		_fail("保存引用重复资产的存档失败")
	# 保存后再手工造一个内容相同的重复文件（名字字典序更小 → 去重时保留它），
	# 加载时应改写引用到保留文件并删掉原文件（不在保存路径上，避免被清理先删）
	DirAccess.copy_absolute(
		ProjectSettings.globalize_path("%s/%s" % [store.project_dir(pid), rel1]),
		assets_abs + "/aaa_dup.png")
	var data3: Dictionary = store.load_project(pid)  # 加载时自动去重
	var icon_path: String = String(((((data3["dimensions"] as Array)[0] as Dictionary)["maps"][0]["components"][0]["icons"] as Array)[0] as Dictionary)["path"])
	var dup_gone: bool = not FileAccess.file_exists(
		ProjectSettings.globalize_path("%s/%s" % [store.project_dir(pid), rel1]))
	var keep_alive: bool = FileAccess.file_exists(assets_abs + "/aaa_dup.png")
	if icon_path == "assets/aaa_dup.png" and dup_gone and keep_alive:
		_ok("存量重复清理：引用改写到保留文件 + 重复文件删除")
	else:
		_fail("去重失败 icon_path=%s dup_gone=%s keep_alive=%s" % [icon_path, dup_gone, keep_alive])

	# 7. 项目导出 / 导入（.gmproj 打包链路）
	var export_path: String = ProjectSettings.globalize_path("user://smoke_export.gmproj")
	if not store.export_project(pid, export_path):
		_fail("export_project 失败")
	else:
		var imp: Dictionary = store.import_project(export_path)
		if not bool(imp.get("ok", false)):
			_fail("import_project 失败: %s" % str(imp))
		else:
			var imp_id: String = String(imp["id"])
			var data4: Dictionary = store.load_project(imp_id)
			var imp_comps: Array = ((data4["dimensions"] as Array)[0]["maps"][0] as Dictionary)["components"]
			if String(imp_id) != pid \
					and (imp_comps as Array).size() == 1 \
					and String((((imp_comps[0] as Dictionary)["texts"] as Array)[0] as Dictionary)["content"]) == "物资点":
				_ok("导出→导入：组件数据一致，导入生成新项目 id")
			else:
				_fail("导入数据不一致 id=%s comps=%d" % [imp_id, (imp_comps as Array).size()])
			# 回归：导入必须落盘图片资产（曾因 assets/ 父目录未创建而静默失败，
			# 表现为导入后所有背景图/图标失效）
			var imp_asset_n := 0
			var imp_assets := DirAccess.open(store.assets_dir(imp_id))
			if imp_assets != null:
				imp_assets.list_dir_begin()
				var af := imp_assets.get_next()
				while af != "":
					if not imp_assets.current_is_dir():
						imp_asset_n += 1
					af = imp_assets.get_next()
			var imp_failed: Array = imp.get("failed_files", [])
			if imp_asset_n > 0 and imp_failed.is_empty():
				_ok("导出→导入：图片资产落盘（%d 个，无写入失败）" % imp_asset_n)
			else:
				_fail("导入后资产缺失 count=%d failed=%s" % [imp_asset_n, str(imp_failed)])
			store.delete_project(imp_id)
			var gone: bool = not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(store.project_dir(imp_id)))
			if gone:
				_ok("导入的测试项目已清理")
			else:
				_fail("导入项目清理失败")

	# 8. 保存时清理未使用资源（B：保留撤销历史引用；A：导出只打包引用资产）
	var prune_pid: String = store.create_project("资产清理测试")
	var pa := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	pa.fill(Color(1.0, 0.0, 0.0))
	var pb := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	pb.fill(Color(0.0, 1.0, 0.0))
	var pc := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	pc.fill(Color(0.0, 0.0, 1.0))
	var pa_path := ProjectSettings.globalize_path("user://prune_a.png")
	var pb_path := ProjectSettings.globalize_path("user://prune_b.png")
	var pc_path := ProjectSettings.globalize_path("user://prune_c.png")
	pa.save_png(pa_path)
	pb.save_png(pb_path)
	pc.save_png(pc_path)
	var rel_a: String = store.import_image(prune_pid, pa_path)
	var rel_b: String = store.import_image(prune_pid, pb_path)
	var rel_c: String = store.import_image(prune_pid, pc_path)
	var pdata: Dictionary = store.load_project(prune_pid)
	# 数据只引用 a（地图底图）与 b（底部面板图片条目），c 不引用
	((pdata["dimensions"] as Array)[0]["maps"][0] as Dictionary)["background_image"] = rel_a
	pdata["bottom_panel"] = {"regions": [{"id": "r1", "type": "text_image", "ratio": 1.0,
		"items": [{"type": "image", "path": rel_b, "scale": 1.0, "row": 0}]}]}
	var dir_p := ProjectSettings.globalize_path(store.project_dir(prune_pid))
	# B 逻辑：keep_refs 带 c（撤销历史里有）→ 保存后 c 保留
	store.save_project(prune_pid, pdata, {rel_c: true})
	var c_kept := FileAccess.file_exists("%s/%s" % [dir_p, rel_c])
	if c_kept:
		_ok("B 逻辑：撤销历史里的引用被保留（c 未删）")
	else:
		_fail("B 逻辑失效：keep_refs 里的 c 被删了")
	# A 逻辑：普通保存（无 keep）→ 未引用的 c 被清理
	store.save_project(prune_pid, pdata)
	var a_ok := FileAccess.file_exists("%s/%s" % [dir_p, rel_a])
	var b_ok := FileAccess.file_exists("%s/%s" % [dir_p, rel_b])
	var c_gone := not FileAccess.file_exists("%s/%s" % [dir_p, rel_c])
	if a_ok and b_ok and c_gone:
		_ok("A 逻辑：保存时清理未使用资源（引用保留 / 未引用删除）")
	else:
		_fail("资产清理错误 a=%s b=%s c已删=%s" % [a_ok, b_ok, c_gone])
	# 幂等：再次清理不再删
	if store.prune_unused_assets(prune_pid, pdata) == 0:
		_ok("重复保存不重复清理（幂等）")
	else:
		_fail("幂等性破坏")
	# 导出只打包被引用的资产：磁盘上放一个未引用的 d，导出包内不应出现
	DirAccess.copy_absolute("%s/%s" % [dir_p, rel_b], "%s/assets/unused_d.png" % dir_p)
	var prune_pack := ProjectSettings.globalize_path("user://prune_export.gmproj")
	if not store.export_project(prune_pid, prune_pack):
		_fail("清理测试项目导出失败")
	else:
		var zr := ZIPReader.new()
		if zr.open(prune_pack) == OK:
			var pack_files: PackedStringArray = zr.get_files()
			var has_d := false
			var has_ab := 0
			for pf in pack_files:
				if pf == "assets/unused_d.png":
					has_d = true
				elif pf == rel_a or pf == rel_b:
					has_ab += 1
			zr.close()
			if not has_d and has_ab == 2:
				_ok("导出只打包被引用的资产（未引用文件不进包）")
			else:
				_fail("导出过滤错误 has_d=%s 引用资产数=%d" % [has_d, has_ab])
		else:
			_fail("导出包无法读取")
	store.delete_project(prune_pid)

	# 6. 删除（移入回收站）
	if not store.delete_project(pid):
		_fail("delete_project 失败")
	else:
		_ok("项目已移入回收站")

	_finish()


func _ok(msg: String) -> void:
	print("PASS: %s" % msg)


func _fail(msg: String) -> void:
	_failures += 1
	print("FAIL: %s" % msg)


func _finish() -> void:
	if _failures == 0:
		print("SMOKE RESULT: ALL PASS")
		quit(0)
	else:
		print("SMOKE RESULT: %d FAILURES" % _failures)
		quit(1)
