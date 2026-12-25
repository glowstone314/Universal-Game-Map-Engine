extends Node
## 编辑器集成测试（真实场景树，headless 运行）：
##   godot --headless res://tests/editor_integration.tscn
## 覆盖：编辑器实例化、图层挂载、背景导入+吸管采样、坐标系统启用与读数、
##       区域创建+命中+撤销/重做、组件放置、模板放置

var failures := 0


func _ready() -> void:
	await get_tree().process_frame
	_run()


func _ok(msg: String) -> void:
	print("PASS: %s" % msg)


func _fail(msg: String) -> void:
	failures += 1
	print("FAIL: %s" % msg)


func _check(cond: bool, msg: String) -> void:
	if cond:
		_ok(msg)
	else:
		_fail(msg)


func _run() -> void:
	var store: Node = get_node("/root/Store")

	# 准备项目
	var pid: String = store.create_project("编辑器集成测试")
	store.current_project_id = pid

	# 实例化编辑器
	var editor: Node2D = (load("res://scenes/editor.tscn") as PackedScene).instantiate()
	add_child(editor)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor.preview_mode == true, "打开项目后默认为预览模式")
	editor._set_preview_mode(false)  # 后续用例在编辑模式下进行
	# 项目名称可修改（顶栏标题点击 → 重命名对话框）
	# 回归：Label 默认 mouse_filter=IGNORE 收不到点击，必须 STOP
	_check(editor.title_label.mouse_filter == Control.MOUSE_FILTER_STOP,
		"顶栏标题可接收点击（mouse_filter=STOP）")
	var title_click := InputEventMouseButton.new()
	title_click.button_index = MOUSE_BUTTON_LEFT
	title_click.pressed = true
	editor._on_title_clicked(title_click)
	_check(editor._rename_kind == "project", "点击标题进入项目改名")
	editor._on_rename_project()
	editor._rename_input.text = "  改名后的项目  "
	editor._on_rename_confirmed()
	_check(String(editor.project_data["meta"]["name"]) == "改名后的项目"
		and editor.title_label.text == "改名后的项目",
		"项目名称可修改并同步顶栏标题（去首尾空格）")
	editor._rename_input.text = "   "
	editor._on_rename_confirmed()
	_check(String(editor.project_data["meta"]["name"]) == "改名后的项目", "空名称不覆盖原项目名")

	# 1. 地图节点与图层
	var map_node: MapNode = editor._current_map_node()
	_check(map_node != null, "MapNode 存在")
	_check(map_node.coord_overlay != null and map_node.coord_overlay.is_inside_tree(), "CoordOverlay 已挂载")
	_check(map_node.region_layer != null and map_node.region_layer.is_inside_tree(), "RegionLayer 已挂载")

	# 1.5 状态栏可见性回归：曾因底边锚定 + min_size 向下生长到窗口外
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	var bar_rect: Rect2 = editor._status_label.get_global_rect()
	_check(bar_rect.position.y >= 0.0 and bar_rect.end.y <= vp_size.y + 0.01
		and bar_rect.position.x >= 0.0 and bar_rect.end.x <= vp_size.x + 0.01,
		"状态栏在视口内 %s（视口 %s）" % [bar_rect, vp_size])

	# 2. 背景导入 + 吸管采样
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(1.0, 0.0, 0.0))
	img.set_pixel(10, 10, Color(0.0, 1.0, 0.0))
	var tmp_path := ProjectSettings.globalize_path("user://uitest_bg.png")
	img.save_png(tmp_path)
	var rel: String = store.import_image(pid, tmp_path)
	_check(rel != "", "背景图导入 assets")
	map_node.set_background_image(rel)
	_check(map_node.bg_image != null, "背景原始 Image 已加载")
	_check(map_node.sample_pixel(Vector2(10, 10)).is_equal_approx(Color(0.0, 1.0, 0.0)), "吸管采样(10,10)=绿")
	_check(map_node.sample_pixel(Vector2(5, 5)).is_equal_approx(Color(1.0, 0.0, 0.0)), "吸管采样(5,5)=红")
	_check(map_node.sample_pixel(Vector2(100, 100)) == Color.TRANSPARENT, "越界取样返回透明")

	# 3. 坐标系统：启用 + 实时读数
	editor._on_coord_enabled(true)
	_check(map_node.coord_overlay.enabled == true, "启用后 overlay.enabled=true")
	_check(map_node.coord_overlay.bg_size == Vector2(64, 64), "overlay 网格尺寸随背景图更新")
	editor._update_coord_readout(map_node.to_global(Vector2(150.0, 250.0)))
	var status: Label = editor._status_label
	_check(status.text.contains("1.5") and status.text.contains("2.5"),
		"坐标读数=(1.5, 2.5)，实际: %s" % status.text)

	# 4. 区域：创建 + 命中 + 撤销/重做
	editor._fill_color = Color(0.0, 0.5, 1.0)
	editor._rect_corner = Vector2.ZERO
	editor._rect_has_corner = true
	editor._finish_rect(Vector2(100.0, 100.0))
	var regions: Array = editor._current_map_data()["regions"]
	_check(regions.size() == 1, "矩形区域已创建")
	_check(not editor._region_layer().region_at(Vector2(50.0, 50.0)).is_empty(), "区域内命中")
	_check(editor._region_layer().region_at(Vector2(150.0, 50.0)).is_empty(), "区域外未命中")
	_check(editor.has_undo(), "区域创建进入撤销历史")
	editor._undo()
	await get_tree().process_frame
	var map_node2: MapNode = editor._current_map_node()
	_check(editor._current_map_data()["regions"].is_empty(), "撤销后区域为空")
	_check(map_node2.coord_overlay.enabled == true, "撤销/重建后坐标系统仍启用")
	editor._redo()
	await get_tree().process_frame
	_check(editor._current_map_data()["regions"].size() == 1, "重做后区域恢复")

	# 5. 组件放置 + 模板放置
	editor._place_component_from_pending(Vector2(30.0, 40.0))
	var comps: Array = editor._current_map_data()["components"]
	_check(comps.size() == 1, "组件已放置")
	_check(editor.selected_node != null, "放置后自动选中")
	_check(editor.active_tool == editor.Tool.SELECT, "放置后回到选择工具")

	var sel_comp: Dictionary = editor.selected_node.comp_data
	sel_comp["texts"].append(store.new_text_item("物资点"))
	if not editor.project_data.has("templates"):
		editor.project_data["templates"] = []
	editor.project_data["templates"].append(store.new_template(sel_comp, "测试模板"))
	editor._refresh_templates()
	_check(editor._template_box.get_child_count() == 1, "模板列表出现 1 行")
	editor._on_place_template(0)
	_check(editor.active_tool == editor.Tool.PLACE and not editor._pending_template.is_empty(), "点击模板进入放置模式")
	editor._place_component_from_pending(Vector2(60.0, 20.0))
	_check(editor._current_map_data()["components"].size() == 2, "模板放置生成第二个组件")
	_check((editor._current_map_data()["components"][1] as Dictionary)["texts"].size() == 1,
		"模板实例保留了文本内容")

	# 6. 坐标标定：两个标定点确定 地图↔游戏 映射（非对称数据：dx=200, dy=400）
	editor._set_tool(editor.Tool.CALIBRATE)
	_check(editor.active_tool == editor.Tool.CALIBRATE, "标定工具已激活")
	editor._add_calibration_point(Vector2(200.0, 100.0), Vector2(2.0, 1.0))
	var cs2: Dictionary = editor._current_map_data()["coordinate_system"]
	_check((cs2["calibration_points"] as Array).size() == 1, "第一个标定点就位")
	editor._add_calibration_point(Vector2(400.0, 500.0), Vector2(4.0, 3.0))
	_check(editor._current_map_node().coord_overlay.calib_points.size() == 2,
		"添加标定点后 overlay 数据即时同步")
	var cs3: Dictionary = editor._current_map_data()["coordinate_system"]
	_check((cs3["calibration_points"] as Array).size() == 2, "两个标定点就位")
	# 两点映射读数：sx=200/2=100, sy=400/2=200 → 像素(150,250) → game=(2-0.5, 1+150/200)=(1.5, 1.75)
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 250.0)))
	var precise6: Vector2 = editor._pixel_to_game(editor._current_map_node(), Vector2(150.0, 250.0))
	_check(precise6.distance_to(Vector2(1.5, 1.75)) < 0.001, "两点映射像素→游戏精确换算(1.5, 1.75)")
	var st6: Label = editor._status_label
	_check(st6.text.contains("1.5") and st6.text.contains("1.8"),
		"两点映射读数(1.5, 1.75)一位小数显示，实际: %s" % st6.text)
	# 删除一个点 → 退回旧模型（仍可换算）
	editor._on_del_calibration_point(1)
	_check((cs3["calibration_points"] as Array).size() == 1, "删除后剩一个标定点")
	_check(editor._current_map_node().coord_overlay.calib_points.size() == 1,
		"删除标定点后 overlay 数据即时同步")

	# 7. Y 轴向上：由两点的游戏坐标隐含（game y 随像素 y 增大而减小）
	editor._add_calibration_point(Vector2(400.0, 500.0), Vector2(4.0, 3.0))
	var pts7: Array = editor._current_map_data()["coordinate_system"]["calibration_points"]
	editor._begin_mutation("修改标定")
	(pts7[0] as Dictionary)["game"] = [2.0, -1.0]
	(pts7[1] as Dictionary)["game"] = [4.0, -3.0]
	editor._commit_mutation()
	editor._current_map_node().coord_overlay.configure(
		editor._current_map_data()["coordinate_system"], editor._current_map_node().bg_size)
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 250.0)))
	var precise7: Vector2 = editor._pixel_to_game(editor._current_map_node(), Vector2(150.0, 250.0))
	_check(precise7.distance_to(Vector2(1.5, -1.75)) < 0.001, "Y 向上像素→游戏精确换算(1.5, -1.75)")
	var st7: Label = editor._status_label
	_check(st7.text.contains("1.5") and st7.text.contains("-1.8"),
		"Y 向上映射读数(1.5, -1.75)一位小数显示，实际: %s" % st7.text)
	_check(editor._current_map_node().coord_overlay.axis_y_pixel_dir == Vector2(0.0, -1.0),
		"+Y 箭头自动朝上")
	_check(editor._current_map_node().coord_overlay.axis_x_pixel_dir == Vector2(1.0, 0.0),
		"+X 箭头仍朝右")
	# 恢复正向 game 坐标
	editor._begin_mutation("修改标定")
	(pts7[0] as Dictionary)["game"] = [2.0, 1.0]
	(pts7[1] as Dictionary)["game"] = [4.0, 3.0]
	editor._commit_mutation()

	# 8. XY 互换：游戏 X 取屏幕纵向分量、游戏 Y 取屏幕横向分量
	editor._on_axis_swap_toggled(true)
	var cs9: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(editor._axis_swapped(cs9), "XY 互换已开启")
	_check(editor._current_map_node().coord_overlay.axis_x_pixel_dir == Vector2(0.0, 1.0),
		"XY 互换后 overlay 箭头即时换向（+X 沿屏幕纵向）")
	# 无帧等待：映射即时按互换配对换算
	# 互换：游戏 X 配像素 Y（400/2=200 px/单位），游戏 Y 配像素 X（200/2=100 px/单位）
	# 像素(150,250) → game.x = 2+(250-100)/200 = 2.75, game.y = 1+(150-200)/100 = 0.5
	var swapped_game: Vector2 = editor._pixel_to_game(editor._current_map_node(), Vector2(150.0, 250.0))
	_check(swapped_game.distance_to(Vector2(2.75, 0.5)) < 0.001,
		"互换后像素→游戏换算即时生效（%s）" % swapped_game)
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 250.0)))
	var st9: Label = editor._status_label
	_check(st9.text.contains("2.8") and st9.text.contains("0.5"),
		"互换读数(2.75, 0.5)一位小数显示，实际: %s" % st9.text)
	editor._on_axis_swap_toggled(false)
	_check(not editor._axis_swapped(editor._current_map_data()["coordinate_system"]), "XY 互换已关闭")

	# 9. M3：多地图 —— 新建/聚焦/重命名/变换
	var map1_id: String = editor.current_map_id
	editor._on_add_map()
	await get_tree().process_frame
	var dim1: Dictionary = editor._current_dim_data()
	_check((dim1["maps"] as Array).size() == 2, "新建地图后维度含 2 张地图")
	_check(editor.current_map_id != map1_id and editor.current_map_id != "", "新建地图自动聚焦")
	_check(editor._current_map_node().z_index == editor.FOCUSED_Z, "聚焦地图 z_index 置顶")
	var map2_id: String = editor.current_map_id
	# 新地图与现有地图同位置(不再自动右移);两图重叠时点击命中视觉最上层
	_check(Vector2(editor._current_map_node().position) == Vector2.ZERO,
		"新增地图不再自动偏移 x（叠放于原点）")
	editor._rename_kind = "map"
	editor._rename_input.text = "暗影森林"
	editor._on_rename_confirmed()
	_check(String(editor._current_map_data()["name"]) == "暗影森林", "地图重命名生效")
	# 地图点击命中:重叠时视觉最上层优先(聚焦地图 z 置顶 → 点重叠区切回聚焦图)
	var map2_node: MapNode = editor._current_map_node()
	editor._focus_map(map1_id)
	# 两图都在原点(内容包围盒重叠),点击其中心 → 命中视觉最上层(聚焦的 map1 z 高)
	# 探测点取 map1 底图中心（两图内容包围盒的重叠区）
	var map1_node: MapNode = null
	for n2: MapNode in editor.map_nodes:
		if n2.map_id() == map1_id:
			map1_node = n2
			break
	var probe_pt: Vector2 = map1_node.content_center_world()
	var hit_map: MapNode = editor._pick_map_at(probe_pt)
	_check(hit_map != null and hit_map.map_id() == map1_id,
		"重叠地图点击命中视觉最上层（当前聚焦图, hit=%s）" % (hit_map.map_id() if hit_map != null else "null"))
	# 清理:切回地图 2,后续用例（组件放置/标定）仍作用于地图 2
	editor._focus_map(map2_id)
	# 地图变换实时应用
	editor._map_pos_x.set_value_no_signal(500.0)
	editor._map_pos_y.set_value_no_signal(300.0)
	editor._on_map_transform_changed(0.0)
	_check(editor._current_map_node().position == Vector2(500.0, 300.0), "地图变换实时应用到节点")
	_check(float((editor._current_map_data()["transform"]["position"] as Array)[0]) == 500.0,
		"地图变换写入数据")
	# 在新地图放一个组件；随后选中它应自动聚焦回地图 2
	editor._place_component_from_pending(Vector2(40.0, 40.0))
	var comp2_id: String = String(editor.selected_node.comp_data["id"])
	editor._focus_map(map1_id)
	_check(editor.current_map_id == map1_id, "聚焦切回地图 1")
	editor._select_by_id(comp2_id)
	_check(editor.current_map_id == map2_id, "选中其他地图的组件自动聚焦其所属地图")

	# 10. M3：多维度 + 跳转组件
	editor._on_add_dimension()
	await get_tree().process_frame
	_check(editor.project_data["dimensions"].size() == 2, "新建维度后项目含 2 个维度")
	var dim2_id: String = String(editor._current_dim_data()["id"])
	var dim2_map_id: String = editor.current_map_id
	# 回到维度 1 的地图 2，给组件启用跳转并指向维度 2 的地图 (3,5)
	editor._on_dim_selected(0)
	await get_tree().process_frame
	editor._focus_map(map2_id)
	editor._select_by_id(comp2_id)
	editor._on_jump_toggled(true)
	var jump: Dictionary = editor.selected_node.comp_data["jump"]
	_check(jump != null, "启用跳转生成 jump 数据")
	editor._begin_mutation("修改跳转目标")
	jump["dimension_id"] = dim2_id
	jump["map_id"] = dim2_map_id
	jump["position"] = [3.0, 5.0]
	editor._commit_mutation()
	# 前往目标：切到维度 2；给目标地图启用坐标系统后，相机应飞往游戏坐标 (3,5) 对应的世界位置
	editor._goto_jump_target(jump)
	await get_tree().process_frame
	editor._on_coord_enabled(true)  # 目标地图 origin(0,0) step(100,100) → (3,5) = 本地 (300,500)
	editor._goto_jump_target(jump)
	await get_tree().create_timer(0.9).timeout
	_check(editor.current_map_id == dim2_map_id, "跳转后当前地图为目标地图")
	_check(String(editor._current_dim_data()["id"]) == dim2_id, "跳转后当前维度为目标维度")
	var target_node: MapNode = editor._current_map_node()
	var expect_world: Vector2 = target_node.to_global(Vector2(300.0, 500.0)) \
		+ editor._visible_center_offset_world()  # 跳转目标落在未被面板遮挡区域的中心
	_check(editor.camera.global_position.distance_to(expect_world) < 5.0,
		"相机已飞抵目标位置 %s（期望 %s）" % [editor.camera.global_position, expect_world])
	# 删除目标地图 → 指向它的跳转被清空
	editor._delete_map_id = dim2_map_id
	editor._on_delete_map_confirmed()
	var jump_alive := false
	for d: Dictionary in editor.project_data["dimensions"]:
		for m: Dictionary in d["maps"]:
			for c: Dictionary in m["components"]:
				if String(c["id"]) == comp2_id:
					jump_alive = (c.get("jump") != null)
	_check(not jump_alive, "删除目标地图后指向它的跳转被清空")

	# 11. M4：预览模式（隐藏面板 / 左键拖拽授权 / 点击跳转标记导航）
	editor._on_dim_selected(0)
	await get_tree().process_frame
	editor._focus_map(map2_id)
	editor._select_by_id(comp2_id)
	editor._on_jump_toggled(true)
	var jump11: Dictionary = editor.selected_node.comp_data["jump"]
	editor._begin_mutation("修改跳转目标")
	jump11["map_id"] = map1_id  # 指向同维度的地图 1
	editor._commit_mutation()
	var comp_world: Vector2 = editor.selected_node.global_position
	# 测试基线：收起状态跨运行持久化，先归位
	editor.panel_system.left_collapsed = false
	editor.panel_system.right_collapsed = false
	editor._set_preview_mode(true)
	_check(editor.preview_mode == true, "进入预览模式")
	_check(editor.panel_system.left_panel.visible == false and editor.panel_system.left_collapsed == true,
		"预览下左面板始终收起")
	_check(editor.panel_system.right_panel.visible == true and editor.panel_system.right_collapsed == false,
		"预览下右面板保留（图例/组件列表需要）")
	_check(editor.selected_node == null, "进入预览清空选中")
	# 点击跳转标记 → 导航到地图 1
	editor._on_preview_click(comp_world)
	await get_tree().process_frame
	_check(editor.current_map_id == map1_id, "预览点击跳转标记 → 切换到目标地图")
	# 点击空白处 → 仅授权平移，不切图
	editor._on_preview_click(Vector2(-99999.0, -99999.0))
	_check(editor.current_map_id == map1_id, "预览点击空白不切图")
	# 预览下点击另一张地图 → 切换到该地图
	var map2_node11: MapNode = null
	for n11: MapNode in editor.map_nodes:
		if n11.map_id() == map2_id:
			map2_node11 = n11
			break
	editor._on_preview_click(map2_node11.to_global(Vector2(100.0, 100.0)))
	await get_tree().process_frame
	_check(editor.current_map_id == map2_id, "预览下点击地图 → 切换到该地图")
	editor._focus_map(map1_id)
	editor._set_preview_mode(false)
	_check(editor.preview_mode == false and editor.panel_system.left_panel.visible == true
		and editor.panel_system.left_collapsed == false, "退出预览恢复编辑面板（左面板收起状态还原）")
	_check(editor.active_tool == editor.Tool.SELECT, "退出预览回到选择工具")

	# 12. M5：组件拖动移动
	editor._on_dim_selected(0)
	await get_tree().process_frame
	editor._focus_map(map2_id)
	editor._select_by_id(comp2_id)
	var comp_pos_before: Vector2 = editor.selected_node.position
	editor._comp_drag_start(editor.selected_node.global_position)
	editor._comp_drag_to(editor.selected_node.parent_map.to_global(Vector2(120.0, 80.0)))
	editor._comp_drag_end()
	_check(editor.selected_node.position == Vector2(120.0, 80.0), "组件拖动到新位置")
	_check(editor.has_undo(), "拖动进入撤销历史")
	editor._undo()
	await get_tree().process_frame
	var restored := Vector2.ZERO
	for c: Dictionary in editor._current_map_data()["components"]:
		if String(c["id"]) == comp2_id:
			restored = Geo.vec2(c["position"])
	_check(restored == comp_pos_before, "撤销恢复拖动前位置")
	editor._redo()
	await get_tree().process_frame

	# 12b. 组件移动到其他地图：在维度中的位置不变（世界坐标保持）
	editor._select_by_id(comp2_id)
	var mv_world_before: Vector2 = editor.selected_node.global_position
	editor._on_move_comp_request()
	var mv_idx: int = editor._move_map_ids.find(map1_id)
	_check(mv_idx >= 0, "移动对话框列出其他地图")
	editor._move_map_opt.select(mv_idx)
	editor._on_move_comp_confirmed()
	await get_tree().process_frame
	_check(editor.current_map_id == map1_id, "移动后聚焦目标地图")
	_check(editor.selected_node != null and is_instance_valid(editor.selected_node)
		and String(editor.selected_node.comp_data["id"]) == comp2_id
		and editor.selected_node.parent_map.map_id() == map1_id,
		"组件归属目标地图且保持选中")
	_check(editor.selected_node.global_position.distance_to(mv_world_before) < 0.01,
		"移动后维度内位置不变（世界坐标 %s → %s）" % [mv_world_before, editor.selected_node.global_position])
	var mv_in_src := false
	for c: Dictionary in editor._find_map_data_by_id(map2_id)["components"]:
		if String(c["id"]) == comp2_id:
			mv_in_src = true
	_check(not mv_in_src, "源地图不再包含该组件")
	# 撤销恢复回原地图
	editor._undo()
	await get_tree().process_frame
	var mv_back := false
	for c: Dictionary in editor._find_map_data_by_id(map2_id)["components"]:
		if String(c["id"]) == comp2_id:
			mv_back = true
	_check(mv_back, "撤销后组件回到原地图")
	editor._redo()
	await get_tree().process_frame
	# 还原：把组件移回 map2（维度位置不变 → 回到原局部坐标），后续用例依赖它在 map2
	editor._select_by_id(comp2_id)
	editor._on_move_comp_request()
	editor._move_map_opt.select(editor._move_map_ids.find(map2_id))
	editor._on_move_comp_confirmed()
	await get_tree().process_frame
	_check(editor.selected_node != null and is_instance_valid(editor.selected_node)
		and editor.selected_node.parent_map.map_id() == map2_id
		and editor.selected_node.global_position.distance_to(mv_world_before) < 0.01,
		"移回原地图后位置与最初一致")

	# 12d. 图标镜像（水平 / 垂直翻转）
	editor._select_by_id(comp2_id)
	var icons_f: Array = editor.selected_node.comp_data.get("icons", [])
	var had_icons_f := not icons_f.is_empty()
	if icons_f.is_empty():
		icons_f.append(store.new_icon_item("assets/none.png"))
		editor.selected_node.comp_data["icons"] = icons_f
		editor.selected_node.refresh_visual()
	editor._on_icon_flip_toggled(true, icons_f, 0, "flip_h")
	editor._on_icon_flip_toggled(true, icons_f, 0, "flip_v")
	var sp_flip: Sprite2D = null
	for c_f in editor.selected_node.find_children("*", "Sprite2D", true, false):
		sp_flip = c_f as Sprite2D  # rebuild 用 queue_free，旧节点仍在树中 → 取最后一个
	_check(bool(icons_f[0]["flip_h"]) and bool(icons_f[0]["flip_v"])
		and sp_flip != null and sp_flip.flip_h and sp_flip.flip_v,
		"图标水平/垂直镜像写入数据并生效")
	editor._on_icon_flip_toggled(false, icons_f, 0, "flip_h")
	editor._on_icon_flip_toggled(false, icons_f, 0, "flip_v")
	_check(not bool(icons_f[0]["flip_h"]) and not bool(icons_f[0]["flip_v"]), "镜像可取消")
	if not had_icons_f:
		icons_f.clear()
		editor.selected_node.refresh_visual()

	# 12c. 右下角实时显示当前地图
	_check(editor._map_label != null
		and editor._map_label.text.contains(String(editor._current_map_data().get("name", ""))),
		"右下角显示当前地图（%s）" % (editor._map_label.text if editor._map_label != null else "null"))
	editor._focus_map(map1_id)
	_check(editor._map_label.text.contains(String(editor._find_map_data_by_id(map1_id).get("name", "")))
		and editor._map_label.text.contains(String(editor._current_dim_data().get("name", ""))),
		"切换地图后右下角同步更新（含维度名，%s）" % editor._map_label.text)
	editor._focus_map(map2_id)

	# 13. M5：区域几何编辑（多边形顶点拖动 + 插入顶点）
	editor._begin_mutation("建测试区域")
	var poly_region: Dictionary = store.new_region("polygon",
		{"points": [[0.0, 0.0], [100.0, 0.0], [50.0, 100.0]]}, Color(1.0, 0.0, 0.0), "test")
	editor._current_map_data()["regions"].append(poly_region)
	editor._commit_mutation()
	await get_tree().process_frame
	editor.selected_region = poly_region
	editor._selected_region_map = editor._current_map_node()
	editor._current_map_node().region_layer.selected_id = String(poly_region["id"])
	_check(editor._region_handle_at(editor._current_map_node().to_global(Vector2(50.0, 100.0))) == 2,
		"多边形顶点手柄命中")
	_check(editor._region_handle_at(editor._current_map_node().to_global(Vector2(500.0, 500.0))) == -1,
		"远离顶点未命中")
	editor._region_drag_start(2)
	editor._region_drag_to(editor._current_map_node().to_global(Vector2(60.0, 150.0)))
	editor._region_drag_end()
	var moved_pt: Array = poly_region["data"]["points"][2]
	_check(absf(float(moved_pt[0]) - 60.0) < 0.001 and absf(float(moved_pt[1]) - 150.0) < 0.001,
		"顶点拖动写入数据 %s" % str(moved_pt))
	editor._region_insert_vertex()
	_check((poly_region["data"]["points"] as Array).size() == 4, "最长边插入顶点后共 4 个顶点")

	# 14. 视图旋转时组件保持屏幕竖直（相机旋转补偿）
	editor.camera.rotation = 0.7
	await get_tree().process_frame
	await get_tree().process_frame
	var upright_comp: ComponentNode = editor._current_map_node().component_nodes[0]
	var ang_diff: float = wrapf(upright_comp.global_rotation - editor.camera.rotation, -PI, PI)
	_check(absf(ang_diff) < 0.01,
		"视图旋转 %f 时组件 global_rotation 对齐（差值 %f）" % [editor.camera.rotation, ang_diff])
	editor.camera.rotation = 0.0

	# 15. 设置界面：字体缩放（上一轮运行可能持久化了非默认值，先复位）
	editor._apply_font_scale(1.0)
	await get_tree().process_frame
	_check(editor._ui_theme.default_font_size == 16, "默认主题字体基准 16")
	editor._apply_font_scale(1.5)
	await get_tree().process_frame
	_check(editor._ui_theme.default_font_size == 24, "缩放 1.5 后主题字体 24")
	_check(editor.title_label.get_theme_font_size("font_size") == 27, "标题字号 18→27")
	_check(absf(Store.get_ui_font_scale() - 1.5) < 0.001, "缩放设置持久化到 editor_settings")
	_check(editor.panel_system.left_panel != null and editor.panel_system.left_panel.visible == true,
		"重建后编辑面板恢复可见")
	_check(editor._status_label.text != "", "重建后状态栏就位")
	editor._apply_font_scale(1.0)
	await get_tree().process_frame
	_check(editor._ui_theme.default_font_size == 16, "恢复默认缩放 1.0")
	# 回归：重建后 ui_layer 下不允许残留孤儿面板（曾因右面板/状态栏挂在
	# ui_layer 而非 UIRoot，缩放重建后旧检查器沉底成为新检查器的背景）
	var orphans := 0
	for c in editor.ui_layer.get_children():
		if c != editor._ui_root:
			orphans += 1
	_check(orphans == 0 and editor.ui_layer.get_child_count() == 1,
		"字体缩放重建后无孤儿面板残留（右面板/状态栏归属 UIRoot）")

	# 16. 悬停放大 + 注释卡片
	editor.hover_pick_enabled = false  # 关闭自动悬停，手动驱动
	editor._select_by_id(comp2_id)
	var hover_comp: ComponentNode = editor.selected_node
	editor._hovered_comp = hover_comp
	editor._on_tip_add_clicked("text", hover_comp.comp_data)
	editor._on_tip_add_clicked("newline", hover_comp.comp_data)
	editor._on_tip_add_clicked("separator", hover_comp.comp_data)
	var tip16: Dictionary = hover_comp.comp_data["tooltip"]
	var els16: Array = tip16["elements"]
	_check(els16.size() == 3 and String((els16[0] as Dictionary)["type"]) == "text"
		and String((els16[1] as Dictionary)["type"]) == "newline"
		and String((els16[2] as Dictionary)["type"]) == "separator",
		"悬停注释有序元素创建（文本+换行+分隔线，按添加顺序）")
	# 顺序调整：分隔线上移一位再下移还原
	editor._tip_move(els16, 2, -1)
	_check(String((els16[1] as Dictionary)["type"]) == "separator"
		and String((els16[2] as Dictionary)["type"]) == "newline", "注释元素顺序可调整（上移）")
	editor._tip_move(els16, 1, 1)
	_check(String((els16[2] as Dictionary)["type"]) == "separator", "注释元素顺序可调整（下移还原）")
	# 对齐设置
	editor._on_tip_align_selected(1, hover_comp.comp_data)
	_check(String(tip16["align"]) == "center", "注释对齐写入数据（居中）")
	editor._on_tip_align_selected(0, hover_comp.comp_data)
	_check(String(tip16["align"]) == "left", "注释对齐改回左对齐")
	# 放大过渡动画
	hover_comp.hover_target = editor.HOVER_SCALE
	await get_tree().create_timer(0.5).timeout
	_check(hover_comp.scale.x > 1.2,
		"悬停放大动画趋近 1.25（当前 %f）" % hover_comp.scale.x)
	# 移开：目标回落 1.0（真实运行中由编辑器每帧设置，此处手动驱动）
	editor._hovered_comp = null
	hover_comp.hover_target = 1.0
	await get_tree().create_timer(0.5).timeout
	_check(hover_comp.scale.x < 1.05,
		"移开后缩放回落（当前 %f）" % hover_comp.scale.x)
	# 注释卡片内容与显隐
	editor._hovered_comp = hover_comp
	editor._rebuild_tip_card()
	_check(editor._tip_card.visible and editor._tip_box.get_child_count() == 2,
		"悬停显示注释卡片（文本行 + 分隔线行，换行折行）")
	editor._hovered_comp = null
	editor._rebuild_tip_card()
	_check(not editor._tip_card.visible, "移开后隐藏注释卡片")
	editor.hover_pick_enabled = true

	# 17. 坐标手柄拖拽 + 标定点修改 + 按钮迁移 + 网格透明
	_check(editor.tool_buttons.size() == 2, "填色工具已从 UI 移除（工具组只剩 选择/添加组件）")
	_check(editor._calib_btn != null and editor._calib_btn.is_inside_tree(), "添加标定点按钮在坐标系统区")
	editor._on_coord_enabled(true)
	_check(not (editor._current_map_node().coord_overlay as Node2D).has_meta("show_grid"),
		"网格绘制已从 overlay 移除（地图无半透明蒙层）")
	# 原点拖拽（走真实事件路径 _on_canvas_motion，回归防护：曾漏接运动分支导致拖不动）
	editor._set_tool(editor.Tool.SELECT)
	editor._coord_drag_start(0)
	editor._on_canvas_motion(editor._current_map_node().to_global(Vector2(123.0, 45.0)))
	editor._coord_drag_end()
	var cs_o: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs_o["origin"][0]) - 123.0) < 0.001 and absf(float(cs_o["origin"][1]) - 45.0) < 0.001,
		"原点拖拽写入数据")
	_check(absf(float(editor._coord_spins["origin_0"].value) - 123.0) < 0.001, "原点 SpinBox 同步更新")
	editor._add_calibration_point(Vector2(200.0, 100.0), Vector2(2.0, 1.0))
	editor._add_calibration_point(Vector2(400.0, 300.0), Vector2(4.0, 3.0))
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 250.0)))
	var st17a: Label = editor._status_label
	_check(st17a.text.contains("1.5") and st17a.text.contains("2.5"),
		"两点映射读数(1.5, 2.5)，实际: %s" % st17a.text)
	# 拖动原点 → 读数不变（原点纯视觉锚点，不参与映射）
	editor._coord_drag_start(0)
	editor._on_canvas_motion(editor._current_map_node().to_global(Vector2(300.0, 300.0)))
	editor._coord_drag_end()
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 250.0)))
	var st17b: Label = editor._status_label
	_check(st17b.text.contains("1.5") and st17b.text.contains("2.5"),
		"拖动原点后读数不变（原点只作轴方向锚点），实际: %s" % st17b.text)
	# 拖标定点 P1 → 映射随两点更新
	editor._coord_drag_start(1)
	editor._on_canvas_motion(editor._current_map_node().to_global(Vector2(300.0, 100.0)))
	editor._coord_drag_end()
	var cs_c: Dictionary = editor._current_map_data()["coordinate_system"]
	var cpix: Array = (cs_c["calibration_points"][0] as Dictionary)["pixel"]
	_check(absf(float(cpix[0]) - 300.0) < 0.001, "标定点拖拽更新像素位置")
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 250.0)))
	var st17c: Label = editor._status_label
	_check(st17c.text.contains("1.0") and st17c.text.contains("2.5"),
		"拖标定点后映射更新：读数(1.0, 2.5)，实际: %s" % st17c.text)
	# 标定点修改：地图像素 + 游戏坐标双改（对话框），映射随之更新
	editor._on_calib_edit(0)
	_check(editor._calib_edit_index == 0, "进入标定编辑模式")
	editor._calib_px.set_value_no_signal(350.0)
	editor._calib_py.set_value_no_signal(100.0)
	editor._calib_gx.set_value_no_signal(4.0)
	editor._calib_gy.set_value_no_signal(1.0)
	editor._on_calib_confirmed()
	var cpix2: Array = (cs_c["calibration_points"][0] as Dictionary)["pixel"]
	var cgame: Array = (cs_c["calibration_points"][0] as Dictionary)["game"]
	_check(absf(float(cpix2[0]) - 350.0) < 0.001 and absf(float(cpix2[1]) - 100.0) < 0.001,
		"标定点地图像素已修改")
	_check(absf(float(cgame[0]) - 4.0) < 0.001 and absf(float(cgame[1]) - 1.0) < 0.001, "标定点游戏坐标已修改")
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 250.0)))
	var st17d: Label = editor._status_label
	_check(st17d.text.contains("4.0") and st17d.text.contains("2.5"),
		"改坐标后映射更新（P1/P2 游戏 X 相同 → X 恒为 4.0，Y=2.5），实际: %s" % st17d.text)

	# 18. 维度大背景可编辑：颜色实时更新 + 大背景图导入/移除
	editor._on_dim_bg_color_changed(Color(0.2, 0.3, 0.4))
	var bg18: Dictionary = editor._current_dim_data()["background"]
	var c18 := Color(String(bg18["color"]))
	var c18_target := Color(0.2, 0.3, 0.4)
	_check(absf(c18.r - c18_target.r) < 0.02 and absf(c18.g - c18_target.g) < 0.02
		and absf(c18.b - c18_target.b) < 0.02, "维度大背景颜色写入数据（hex 往返容差）")
	_check(editor._dim_bg_node.color.is_equal_approx(Color(0.2, 0.3, 0.4)), "大背景色块实时更新")
	editor._file_purpose = "dim_background"
	editor._on_file_selected(tmp_path)
	_check(String(editor._current_dim_data()["background"]["image"]) != "", "大背景图导入并写入数据")
	editor._on_dim_bg_image_remove()
	_check(String(editor._current_dim_data()["background"]["image"]) == "", "移除大背景图")
	_check(editor._dim_bg_node != null and is_instance_valid(editor._dim_bg_node), "移除后底色块仍在")

	# 19. 参考图：添加/属性实时编辑/显隐/删除
	editor._file_purpose = "ref_add"
	editor._on_file_selected(tmp_path)
	var refs19: Array = editor._current_map_data()["reference_images"]
	_check(refs19.size() == 1, "参考图已添加")
	var ref19: Dictionary = refs19[0]
	var ref_id19: String = String(ref19["id"])
	_check(editor._selected_ref_id == ref_id19, "添加后自动选中进入属性编辑")
	_check(editor._current_map_node().ref_sprite_by_id(ref_id19) != null, "参考图节点已创建")
	# 透明度实时生效
	editor._on_ref_opacity_changed(0.3)
	_check(absf(float(ref19["opacity"]) - 0.3) < 0.001, "透明度写入数据")
	var spr19: Sprite2D = editor._current_map_node().ref_sprite_by_id(ref_id19)
	_check(absf(spr19.modulate.a - 0.3) < 0.001, "透明度应用到节点")
	# 位置/旋转/缩放实时生效
	editor._on_ref_pos_changed(120.0, 0)
	editor._on_ref_pos_changed(60.0, 1)
	editor._on_ref_rot_changed(45.0)
	editor._on_ref_scale_changed(1.5)
	_check(spr19.position == Vector2(120.0, 60.0), "位置实时应用")
	_check(absf(spr19.rotation - PI / 4.0) < 0.001, "旋转实时应用（45°）")
	_check(spr19.scale.is_equal_approx(Vector2(1.5, 1.5)), "缩放实时应用")
	_check(float(ref19["rotation"]) == PI / 4.0, "旋转写入数据（弧度）")
	# 显隐切换
	editor._on_ref_toggle_visible(0)
	_check(not spr19.visible, "隐藏参考图")
	editor._on_ref_toggle_visible(0)
	_check(spr19.visible, "显示参考图")
	# 删除
	editor._on_ref_delete(0)
	_check(refs19.size() == 0, "参考图已删除")
	await get_tree().process_frame  # queue_free 帧末释放
	_check(editor._current_map_node().ref_sprite_by_id(ref_id19) == null, "参考图节点已移除")

	# 20. 组件图标缩放
	editor._select_by_id(comp2_id)
	editor._file_purpose = "icon_add"
	editor._on_file_selected(tmp_path)
	var comp_icons: Array = editor.selected_node.comp_data["icons"]
	_check(comp_icons.size() == 1, "组件图标已添加")
	editor._on_icon_scale_changed(2.0, comp_icons, 0)
	_check(absf(float(comp_icons[0]["scale"]) - 2.0) < 0.001, "图标缩放写入数据")
	# 图标节点缩放 = 基础适配比例（64px 图适配 32 → 0.5）× 缩放 2.0 = 1.0
	var icon_spr: Sprite2D = null
	for c: Node in editor.selected_node.get_children():
		if c is Sprite2D:
			icon_spr = c
	_check(icon_spr != null and icon_spr.scale.is_equal_approx(Vector2(1.0, 1.0)),
		"图标节点缩放 = 适配比例 × 缩放（%s）" % (icon_spr.scale if icon_spr != null else Vector2.ZERO))

	# 21. 悬停注释富样式：背景颜色/文字颜色/字号自定义
	editor.hover_pick_enabled = false
	editor._select_by_id(comp2_id)
	var hover_comp21: ComponentNode = editor.selected_node  # 重新获取（中途 _refresh_all 后旧节点已释放）
	var tip21: Dictionary = hover_comp21.comp_data["tooltip"]
	var tip_texts: Array = tip21["elements"]
	editor._on_tip_text_size_changed(24.0, tip_texts, 0)
	editor._on_tip_text_color_changed(Color(1.0, 0.0, 0.0), tip_texts, 0)
	_check(int(tip_texts[0]["font_size"]) == 24, "注释文字大小写入数据")
	_check(Color(String(tip_texts[0]["color"])).is_equal_approx(Color(1.0, 0.0, 0.0)), "注释文字颜色写入数据")
	editor._on_tip_bg_color_changed(Color(0.1, 0.2, 0.3), hover_comp21.comp_data)
	var bg21 := Color(String(tip21.get("background_color", "")))
	_check(absf(bg21.r - 0.1) < 0.02 and absf(bg21.g - 0.2) < 0.02, "注释背景颜色写入数据")
	editor._hovered_comp = hover_comp21
	editor._rebuild_tip_card()
	_check(editor._tip_card.visible, "悬停注释卡片可见")
	var sb21 := editor._tip_card.get_theme_stylebox("panel") as StyleBoxFlat
	_check(sb21 != null and absf(sb21.bg_color.r - 0.1) < 0.02 and absf(sb21.bg_color.g - 0.2) < 0.02,
		"卡片背景颜色应用（hex 往返容差）")
	var tip_row21: HBoxContainer = editor._tip_box.get_child(0)
	var tip_label: Label = tip_row21.get_child(0)
	_check(tip_row21 is HBoxContainer and tip_label is Label
		and tip_label.get_theme_font_size("font_size") == 24, "注释文字字号应用")
	_check(tip_label.get_theme_color("font_color").is_equal_approx(Color(1.0, 0.0, 0.0)),
		"注释文字颜色应用")
	editor._hovered_comp = null
	editor._rebuild_tip_card()
	_check(not editor._tip_card.visible, "卡片隐藏")
	# tooltip 被移除（存 null）时悬停不报错、不显示卡片
	editor._hovered_comp = hover_comp21
	hover_comp21.comp_data["tooltip"] = null
	editor._rebuild_tip_card()
	_check(not editor._tip_card.visible, "无注释元素（tooltip 为 null）时悬停不报错且不显示卡片")
	editor._hovered_comp = null
	editor.hover_pick_enabled = true

	# 22. 组件文本：位置/大小/颜色自定义（非悬停）
	editor._select_by_id(comp2_id)
	editor._add_text()
	var texts22: Array = editor.selected_node.comp_data["texts"]
	var last22: int = texts22.size() - 1
	editor._on_text_size_changed(22.0, texts22, last22)
	editor._on_text_color_changed(Color(0.0, 1.0, 0.0), texts22, last22)
	editor._on_text_offset_changed(30.0, 0, texts22, last22)
	editor._on_text_offset_changed(40.0, 1, texts22, last22)
	var t22: Dictionary = texts22[last22]
	_check(int(t22["font_size"]) == 22 and Color(String(t22["color"])).is_equal_approx(Color(0.0, 1.0, 0.0)),
		"组件文本字号/颜色写入数据")
	_check(absf(float((t22["offset"] as Array)[0]) - 30.0) < 0.001
		and absf(float((t22["offset"] as Array)[1]) - 40.0) < 0.001, "组件文本位置写入数据")
	var node22: ComponentNode = editor.selected_node
	var lbl22: Label = null
	for c in node22.get_children():
		if c is Label:
			lbl22 = c
	_check(lbl22 != null and lbl22.get_theme_font_size("font_size") == 22, "组件文本字号应用到节点")
	_check(lbl22 != null and lbl22.get_theme_color("font_color").is_equal_approx(Color(0.0, 1.0, 0.0)),
		"组件文本颜色应用到节点")

	# 23. 非悬停分隔线已移除
	_check(not editor.selected_node.comp_data.has("separators"), "组件不再携带分隔线数据")

	# 24. 左右子面板宽度拖拽（真实 gui_input 事件路径；宽度变化 = 鼠标位移，保留抓取点偏移）
	var ps24: PanelSystem = editor.panel_system
	ps24.left_width = 230.0
	ps24.right_width = 300.0
	ps24.left_collapsed = false
	ps24.right_collapsed = false
	ps24.refresh()
	await get_tree().process_frame
	await get_tree().process_frame
	ps24.refresh()
	# 回归：左面板内容 min 宽不得超过面板默认宽（曾因一行说明 Label 不换行
	# min=409 撑住面板——拖拽基准与实际边缘脱节，出现 100px 拖拽死区）
	_check(ps24.left_panel.get_combined_minimum_size().x <= 235.0,
		"左面板内容 min 宽不超过默认宽（%f）" % ps24.left_panel.get_combined_minimum_size().x)
	var press24 := InputEventMouseButton.new()
	press24.button_index = MOUSE_BUTTON_LEFT
	press24.pressed = true
	press24.global_position = Vector2(ps24._left_handle.get_global_rect().get_center().x, 300.0)
	ps24._on_handle_input(press24, "left")
	var w0: float = ps24.left_width
	_check(ps24._drag_kind == "left", "左面板拖拽条按下进入拖拽")
	var motion24 := InputEventMouseMotion.new()
	motion24.global_position = press24.global_position + Vector2(170.0, 0.0)
	ps24._on_handle_input(motion24, "left")
	_check(absf(ps24.left_width - (w0 + 170.0)) < 0.01,
		"左面板宽度实时跟随拖拽（%f 期望 %f）" % [ps24.left_width, w0 + 170.0])
	var release24 := InputEventMouseButton.new()
	release24.button_index = MOUSE_BUTTON_LEFT
	release24.pressed = false
	release24.global_position = motion24.global_position
	ps24._on_handle_input(release24, "left")
	_check(ps24._drag_kind == "", "松开结束拖拽")
	_check(absf(float(Store.get_editor_setting("ui_left_width", 0.0)) - (w0 + 170.0)) < 0.01,
		"拖拽结果持久化到编辑器设置")
	# 右面板 + 上限钳制
	var rw_before: float = ps24.right_width
	var rpress := InputEventMouseButton.new()
	rpress.button_index = MOUSE_BUTTON_LEFT
	rpress.pressed = true
	rpress.global_position = Vector2(ps24._right_handle.get_global_rect().get_center().x, 300.0)
	ps24._on_handle_input(rpress, "right")
	var rmotion := InputEventMouseMotion.new()
	rmotion.global_position = Vector2(-50.0, 300.0)  # 拖到屏幕外极左 → 宽度顶到上限
	ps24._on_handle_input(rmotion, "right")
	_check(ps24.right_width == PanelSystem.RIGHT_MAX, "右面板宽度钳制到上限")
	var rrelease := InputEventMouseButton.new()
	rrelease.button_index = MOUSE_BUTTON_LEFT
	rrelease.pressed = false
	rrelease.global_position = rmotion.global_position
	ps24._on_handle_input(rrelease, "right")
	# 重建面板后宽度保持
	var keep_l: float = ps24.left_width
	var keep_r: float = ps24.right_width
	editor._rebuild_ui()
	await get_tree().process_frame
	_check(absf(editor.panel_system.left_width - keep_l) < 0.01
		and absf(editor.panel_system.right_width - keep_r) < 0.01,
		"面板重建后宽度保持（不回默认值）")
	# 清理：恢复默认宽度，避免影响后续用例与存档
	editor.panel_system.left_width = 230.0
	editor.panel_system.right_width = rw_before
	editor.panel_system.refresh()

	# 25. 悬停卡片按内容自动调整大小（Control 不会自动收缩，重建须强制 reset_size）
	editor.hover_pick_enabled = false
	editor._select_by_id(comp2_id)
	var hover_comp25: ComponentNode = editor.selected_node
	editor._on_tip_add_clicked("text", hover_comp25.comp_data)  # 21 节回归用例把 tooltip 置 null，先重建
	var els25: Array = (hover_comp25.comp_data["tooltip"] as Dictionary)["elements"]
	var long_text := "这是一条非常非常非常长的注释内容用来撑宽悬浮卡片以测试自动尺寸行为"
	(els25[0] as Dictionary)["content"] = long_text
	editor._hovered_comp = hover_comp25
	editor._rebuild_tip_card()
	var wide_w: float = editor._tip_card.size.x
	_check(wide_w > 300.0, "长文本时卡片变宽（宽 %f）" % wide_w)
	(els25[0] as Dictionary)["content"] = "短"
	editor._rebuild_tip_card()
	var small_w: float = editor._tip_card.size.x
	_check(small_w < wide_w, "改短文本后卡片自动收缩（%f < %f）" % [small_w, wide_w])
	editor._hovered_comp = null
	editor._rebuild_tip_card()
	_check(not editor._tip_card.visible, "移开后卡片隐藏")
	editor.hover_pick_enabled = true

	# 26. 方向键移动组件（Shift=10px；1 秒空闲自动合并为一条撤销记录）
	editor._select_by_id(comp2_id)
	var nudged: ComponentNode = editor.selected_node
	var pos_before: Array = (nudged.comp_data["position"] as Array).duplicate()
	var ev26 := InputEventKey.new()
	ev26.keycode = KEY_RIGHT
	ev26.pressed = true
	editor._unhandled_input(ev26)
	_check(absf(float((nudged.comp_data["position"] as Array)[0]) - (float(pos_before[0]) + 1.0)) < 0.001,
		"右方向键组件 +1px")
	_check(editor._nudge_pending, "移动进入待提交状态")
	var ev26s := InputEventKey.new()
	ev26s.keycode = KEY_UP
	ev26s.shift_pressed = true
	ev26s.pressed = true
	editor._unhandled_input(ev26s)
	_check(absf(float((nudged.comp_data["position"] as Array)[1]) - (float(pos_before[1]) - 10.0)) < 0.001,
		"Shift+上方向键组件 -10px")
	await get_tree().create_timer(1.2).timeout
	_check(not editor._nudge_pending, "1 秒空闲后自动提交历史")
	editor._undo()
	editor._select_by_id(comp2_id)
	var back: Array = editor.selected_node.comp_data["position"]
	_check(absf(float(back[0]) - float(pos_before[0])) < 0.001
		and absf(float(back[1]) - float(pos_before[1])) < 0.001, "撤销恢复移动前位置")
	editor._redo()
	editor._select_by_id(comp2_id)
	var fwd: Array = editor.selected_node.comp_data["position"]
	_check(absf(float(fwd[0]) - (float(pos_before[0]) + 1.0)) < 0.001, "重做恢复移动后位置")

	# 27. 模板编辑 + 同步到所有实例
	editor._select_by_id(comp2_id)
	editor._template_name_input.text = "同步测试模板"
	editor._on_create_template_confirmed()
	var tpls: Array = editor.project_data["templates"]
	var tpl_index: int = tpls.size() - 1
	var tpl_id: String = String((tpls[tpl_index] as Dictionary)["id"])
	# 模板拖拽排序：首行拖到末行 → 数据顺序交换 + 列表实时换位
	editor._refresh_templates()
	await get_tree().process_frame
	var tpl_rows: Array = []
	for c in editor._template_box.get_children():
		if c is Control and (c as Control).has_meta("tpl_row"):
			tpl_rows.append(c)
	_check(tpl_rows.size() >= 2, "模板列表带拖拽手柄（%d 行）" % tpl_rows.size())
	if tpl_rows.size() >= 2:
		var first_tpl_id := String((tpls[0] as Dictionary)["id"])
		var last_i: int = tpl_rows.size() - 1
		editor._tpl_drag = {"index": 0, "start_y": 0.0, "moved": true, "box": editor._template_box}
		editor._tpl_drag_to_nearest(
			(tpl_rows[last_i] as Control).get_global_rect().get_center().y, editor._template_box)
		_check(String((tpls[0] as Dictionary)["id"]) != first_tpl_id
			and String((tpls[last_i] as Dictionary)["id"]) == first_tpl_id,
			"模板拖拽排序：首行拖到末行，顺序交换")
		editor._tpl_drag = {}
		# 还原顺序，避免影响后续用例
		var moved_tpl: Dictionary = tpls[last_i]
		tpls.remove_at(last_i)
		tpls.insert(0, moved_tpl)
		editor._refresh_templates()
	editor._on_place_template(tpl_index)
	editor._place_component_from_pending(Vector2(80.0, 80.0))
	var inst1_id: String = String(editor.selected_node.comp_data["id"])
	editor._on_place_template(tpl_index)
	editor._place_component_from_pending(Vector2(120.0, 80.0))
	# 给实例 1 配悬停注释（验证同步保留实例私有数据）
	editor._select_by_id(inst1_id)
	var inst1_data: Dictionary = editor.selected_node.comp_data
	editor._on_tip_add_clicked("text", inst1_data)
	# 统计实例数（2 个新放置；comp2 属于旧模板不算）
	var count_before := 0
	var inst1_before: Dictionary = {}
	for d: Dictionary in editor.project_data["dimensions"]:
		for m: Dictionary in d["maps"]:
			for c: Dictionary in m["components"]:
				var tid: Variant = c.get("template_id")
				if tid != null and String(tid) == tpl_id:
					count_before += 1
					if String(c["id"]) == inst1_id:
						inst1_before = c.duplicate(true)
	_check(count_before == 2, "模板共 2 个实例（%d）" % count_before)
	# 实例注释 = 模板继承（1 条）+ 新加（1 条）= 2 条
	_check((inst1_before["tooltip"] as Dictionary).get("elements") != null
		and ((inst1_before["tooltip"] as Dictionary)["elements"] as Array).size() == 2,
		"实例悬停注释已配置（继承模板 + 新加）")
	# 进入模板编辑：改文本、加文本、重命名
	editor._on_edit_template(tpl_id)
	_check(not editor._editing_template_id.is_empty(), "进入模板编辑模式")
	var tpl27: Dictionary = editor._template_by_id(tpl_id)
	editor._on_tpl_name_submitted("改名模板", tpl27)
	_check(String(tpl27["name"]) == "改名模板", "模板重命名生效")
	var n_texts: int = (tpl27["texts"] as Array).size()
	editor._on_text_submitted("同步后的文本", tpl27["texts"], 0)
	editor._on_tpl_add_text()
	_check((tpl27["texts"] as Array).size() == n_texts + 1, "模板添加文本生效")
	# 同步
	editor._on_template_sync()
	var inst1_after: Dictionary = {}
	var synced := 0
	for d: Dictionary in editor.project_data["dimensions"]:
		for m: Dictionary in d["maps"]:
			for c: Dictionary in m["components"]:
				var tid2: Variant = c.get("template_id")
				if tid2 != null and String(tid2) == tpl_id:
					synced += 1
					if String(c["id"]) == inst1_id:
						inst1_after = c
	# comp1 的元素 id 链式存在于两个模板（comp1→测试模板→comp2→改名模板），
	# 指纹回绑把它归入最后匹配的模板 → 同步实例从 2 变 3（自动识别在工作）
	_check(synced == 3, "同步覆盖全部实例（含指纹自动回绑的旧组件，%d）" % synced)
	_check(String(((inst1_after["texts"] as Array)[0] as Dictionary)["content"]) == "同步后的文本",
		"实例文本已同步为模板内容")
	_check((inst1_after["texts"] as Array).size() == n_texts + 1, "实例文本数量同步")
	_check(absf(float((inst1_after["position"] as Array)[0]) - 80.0) < 0.001, "实例位置保留")
	# 悬停注释跟随模板：模板 tooltip 继承自 comp2（1 条 "短"），实例原 2 条被覆盖
	var tip_after: Dictionary = inst1_after["tooltip"]
	_check((tip_after["elements"] as Array).size() == 1
		and String(((tip_after["elements"] as Array)[0] as Dictionary)["content"]) == "短",
		"实例悬停注释同步为模板内容")
	# 缩放跟随模板
	_check(absf(float(inst1_after.get("scale", 1.0)) - float((editor._template_by_id(tpl_id) as Dictionary).get("scale", 1.0))) < 0.001,
		"实例缩放同步为模板缩放")
	# 退出模板编辑（画布选择会退出）
	editor._select_by_id(comp2_id)
	_check(editor._editing_template_id == "", "选择组件退出模板编辑模式")

	# 28. 手动绑定模板 + 单实例同步（全新组件无元素指纹，不会被自动回绑）
	editor._place_component_from_pending(Vector2(60.0, 300.0))  # 空 pending → 全新组件
	editor._add_text()
	var bind_comp: Dictionary = editor.selected_node.comp_data
	_check(bind_comp.get("template_id") == null, "新组件未绑定模板")
	var tpl_ids28: Array = []
	var bind_idx := 0
	for i in (editor.project_data["templates"] as Array).size():
		var t28: Dictionary = editor.project_data["templates"][i]
		tpl_ids28.append(String(t28["id"]))
		if String(t28["id"]) == tpl_id:
			bind_idx = i + 1
	editor._on_comp_tpl_selected(bind_idx, bind_comp, tpl_ids28)
	_check(String(bind_comp["template_id"]) == tpl_id, "手动绑定模板生效")
	var pos28: Array = (bind_comp["position"] as Array).duplicate()
	editor._on_sync_from_template(bind_comp)
	editor._select_by_id(String(bind_comp["id"]))
	var synced28: Dictionary = editor.selected_node.comp_data
	_check(String(((synced28["texts"] as Array)[0] as Dictionary)["content"]) == "同步后的文本",
		"绑定后单实例同步生效")
	_check(absf(float((synced28["position"] as Array)[0]) - float(pos28[0])) < 0.001, "单实例同步保留位置")
	_check(String(synced28["template_id"]) == tpl_id, "单实例同步保留绑定")
	# 未绑定提示（无文本元素 → 无指纹 → 不被回绑）
	editor._place_component_from_pending(Vector2(200.0, 300.0))
	var fresh28: Dictionary = editor.selected_node.comp_data
	editor._on_sync_from_template(fresh28)
	_check(editor._status_label.text.contains("未绑定模板"), "未绑定模板时提示而非报错")

	# 29. 旧实例自动识别：元素 id 指纹匹配回绑来源模板（修复前放置/复制的组件无来源记录）
	editor._select_by_id(inst1_id)
	var c29: Dictionary = editor.selected_node.comp_data
	c29["template_id"] = null  # 模拟旧实例
	var rebinds29: int = editor._rebind_legacy_templates()
	_check(rebinds29 >= 1, "指纹识别回绑旧实例")
	_check(String(c29["template_id"]) == tpl_id, "旧实例识别为正确模板")
	# 批量同步内置识别：抹掉绑定后直接同步，实例仍被覆盖
	c29["template_id"] = null
	editor._on_edit_template(tpl_id)
	var tpl29: Dictionary = editor._template_by_id(tpl_id)
	editor._on_text_submitted("指纹同步文本", tpl29["texts"], 0)
	editor._on_template_sync()
	editor._select_by_id(inst1_id)
	var c29b: Dictionary = editor.selected_node.comp_data
	_check(String(((c29b["texts"] as Array)[0] as Dictionary)["content"]) == "指纹同步文本",
		"旧实例在批量同步中被自动识别并覆盖")

	# 30. 注释默认样式：白底黑字，分隔线默认黑色且颜色可自定义
	editor._place_component_from_pending(Vector2(260.0, 60.0))  # 全新组件
	var c30: Dictionary = editor.selected_node.comp_data
	editor._on_tip_add_clicked("text", c30)
	editor._on_tip_add_clicked("separator", c30)
	var els30: Array = (c30["tooltip"] as Dictionary)["elements"]
	var t30: Dictionary = els30[0]
	var sep30: Dictionary = els30[1]
	_check(String(t30["color"]) == "#000000", "注释文本默认黑色")
	_check(String(sep30["color"]) == "#000000", "注释分隔线默认黑色")
	editor._on_tip_sep_color_changed(Color(0.0, 0.5, 1.0), els30, 1)
	_check(String(sep30["color"]) == Color(0.0, 0.5, 1.0).to_html(false), "分隔线颜色自定义写入数据")
	# 未设置背景色时卡片默认白底
	editor.hover_pick_enabled = false
	editor._hovered_comp = editor.selected_node
	editor._rebuild_tip_card()
	var sb30 := editor._tip_card.get_theme_stylebox("panel") as StyleBoxFlat
	_check(sb30 != null and sb30.bg_color.r > 0.95 and sb30.bg_color.g > 0.95 and sb30.bg_color.b > 0.95,
		"未设置背景色时卡片默认白底")
	# 白底上文本渲染为黑色
	var lbl30: Label = (editor._tip_box.get_child(0) as HBoxContainer).get_child(0)
	_check(lbl30 is Label and lbl30.get_theme_color("font_color").is_equal_approx(Color(0.0, 0.0, 0.0)),
		"卡片文本默认黑色渲染")
	editor._hovered_comp = null
	editor._rebuild_tip_card()
	editor.hover_pick_enabled = true

	# 31. 文本描边/阴影 + 图标旋转 + 主/副图标跟随
	editor._select_by_id(comp2_id)
	var c31: Dictionary = editor.selected_node.comp_data
	var t31: Dictionary = c31["texts"][0]
	editor._on_text_outline_toggled(false, c31["texts"], 0)
	_check(t31["outline_enabled"] == false, "描边可关闭")
	editor._on_text_outline_toggled(true, c31["texts"], 0)
	editor._on_text_outline_color_changed(Color(1.0, 1.0, 0.0), c31["texts"], 0)
	editor._on_text_outline_size_changed(6.0, c31["texts"], 0)
	_check(String(t31["outline_color"]) == Color(1.0, 1.0, 0.0).to_html(true)
		and int(t31["outline_size"]) == 6, "描边颜色/粗细写入数据（8 位含 alpha）")
	editor._on_text_shadow_toggled(true, c31["texts"], 0)
	editor._on_text_shadow_color_changed(Color(0.0, 0.0, 0.0, 0.5), c31["texts"], 0)
	editor._on_text_shadow_offset_changed(5.0, 0, c31["texts"], 0)
	_check(t31["shadow_enabled"] == true and absf(float((t31["shadow_offset"] as Array)[0]) - 5.0) < 0.001,
		"阴影开启/颜色/偏移写入数据")
	# texts[0] 是第一个文本 → 重建后节点列表里第一个活 Label 即其对应节点
	var lbl31: Label = null
	for c in editor.selected_node.get_children():
		if c is Label and not c.is_queued_for_deletion():
			lbl31 = c
			break
	_check(lbl31 != null and lbl31.get_theme_constant("outline_size") == 6, "描边粗细应用到节点")
	_check(lbl31 != null and lbl31.get_theme_color("font_shadow_color").a < 0.6, "阴影应用到节点")
	# 图标：主图标旋转；副图标偏移相对主图标、可跟随旋转
	var icons31: Array = c31["icons"]
	if icons31.is_empty():
		icons31.append(Store.new_icon_item(""))
	icons31.append(Store.new_icon_item(""))
	icons31[0]["offset"] = [0.0, 0.0]
	icons31[1]["offset"] = [20.0, 0.0]
	editor.selected_node.refresh_visual()
	editor._on_icon_rotation_changed(90.0, icons31, 0)
	var spr_main: Sprite2D = null
	var spr_sub: Sprite2D = null
	for c in editor.selected_node.get_children():
		if c is Sprite2D and not c.is_queued_for_deletion():
			if spr_main == null:
				spr_main = c
			elif spr_sub == null:
				spr_sub = c
	_check(spr_main != null and absf(spr_main.rotation_degrees - 90.0) < 0.001, "主图标旋转应用到节点")
	_check(spr_sub != null and spr_sub.position.distance_to(Vector2(0.0, 20.0)) < 0.001,
		"副图标偏移随主图标旋转（(20,0) 旋转 90° → (0,20)）")
	_check(spr_sub != null and absf(spr_sub.rotation_degrees - 90.0) < 0.001, "副图标自身角度随主图标旋转")
	editor._on_icon_follow_toggled(false, icons31, 1)
	# refresh_visual 重建了节点，重新获取副图标节点
	var spr_sub2: Sprite2D = null
	var idx_spr := 0
	for c in editor.selected_node.get_children():
		if c is Sprite2D and not c.is_queued_for_deletion():
			idx_spr += 1
			if idx_spr == 2:
				spr_sub2 = c
	_check(spr_sub2 != null and spr_sub2.position.distance_to(Vector2(20.0, 0.0)) < 0.001,
		"关闭跟随：副图标偏移不再随主图标旋转")
	_check(spr_sub2 != null and absf(spr_sub2.rotation_degrees) < 0.001, "关闭跟随：副图标自身角度独立")
	editor._on_icon_rotation_changed(0.0, icons31, 0)

	# 32. 点击选中组件时禁用拖拽（两段式：再按住已选中的组件才可拖动）
	editor._select_by_id(comp2_id)
	var n32: ComponentNode = editor.selected_node
	var world32: Vector2 = n32.parent_map.to_global(Geo.vec2(n32.comp_data["position"]))
	editor._do_select(world32)  # 第二次点击（此时已选中）→ 进入拖拽，先收尾归零
	editor._comp_drag_end()
	editor._clear_selection()
	# 第一次点击：仅选中，不进入拖拽
	editor._do_select(world32)
	_check(editor.selected_node == n32 and not editor._dragging_comp,
		"首次点击组件仅选中（拖拽禁用）")
	# 再次按住已选中的组件 → 进入拖拽
	editor._do_select(world32)
	_check(editor._dragging_comp, "再次按住已选中组件进入拖拽")
	editor._comp_drag_end()

	# 33. 组件随视角缩放开关（关闭后按 1/zoom 补偿保持屏幕大小恒定）
	editor._select_by_id(comp2_id)
	var n33: ComponentNode = editor.selected_node
	editor.camera.zoom = Vector2(2.0, 2.0)
	editor._on_comp_scale_view_toggled(false)
	_check(n33.scale_with_view == false, "关闭随视角缩放")
	await get_tree().process_frame
	await get_tree().process_frame  # process_frame 信号先于节点 _process 发出，需等两帧
	var expect33: float = float(n33.comp_data.get("scale", 1.0)) / 2.0
	_check(absf(n33.scale.x - expect33) < 0.01,
		"关闭后组件 scale 按 1/zoom 补偿（%f ≈ %f）" % [n33.scale.x, expect33])
	_check(bool(Store.get_editor_setting("comp_scale_with_view", true)) == false, "开关持久化到编辑器设置")
	editor._on_comp_scale_view_toggled(true)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(absf(n33.scale.x - float(n33.comp_data.get("scale", 1.0))) < 0.01,
		"开启后组件随视角缩放（scale 不补偿）")
	editor.camera.zoom = Vector2.ONE

	# 34. 项目图标库：文件导入自动入库 + 从库选用 + 删除条目
	editor._select_by_id(comp2_id)
	var lib_size_before: int = (editor.project_data.get("icon_library", []) as Array).size()
	var img34 := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	img34.fill(Color(0.9, 0.2, 0.2))
	var src34 := ProjectSettings.globalize_path("user://iconlib_src.png")
	img34.save_png(src34)
	editor._file_purpose = "icon_add"
	var comp_icons34: Array = editor.selected_node.comp_data["icons"]
	var icons_before: int = comp_icons34.size()
	editor._on_file_selected(src34)  # 从文件添加图标 → 自动入库
	var lib34: Array = editor.project_data.get("icon_library", [])
	_check((lib34 as Array).size() == lib_size_before + 1, "从文件添加图标自动入库")
	_check((editor.selected_node.comp_data["icons"] as Array).size() == icons_before + 1, "图标已添加到组件")
	var lib_path34: String = String((lib34[lib34.size() - 1] as Dictionary)["path"])
	_check(lib_path34 == String(((comp_icons34[comp_icons34.size() - 1] as Dictionary)["path"])), "库条目路径与组件图标一致")
	# 再次导入同一文件 → 按路径去重不重复入库（资产去重复用同一路径）
	editor._file_purpose = "lib_add"
	editor._on_file_selected(src34)
	_check((editor.project_data["icon_library"] as Array).size() == lib_size_before + 1,
		"同图再入库不产生重复条目")
	# 从库选用到组件（target=comp）
	var comp_icons_cnt: int = (editor.selected_node.comp_data["icons"] as Array).size()
	editor._icon_lib_target = "comp"
	editor._on_icon_lib_pick(lib34.size() - 1)
	_check((editor.selected_node.comp_data["icons"] as Array).size() == comp_icons_cnt + 1,
		"从图标库选用添加到组件")
	# 从库选用到注释（target=tip）
	editor._icon_lib_target = "tip"
	var tip_cnt: int = ((editor.selected_node.comp_data["tooltip"] as Dictionary)["elements"] as Array).size()
	editor._on_icon_lib_pick(lib34.size() - 1)
	var tip_elems: Array = (editor.selected_node.comp_data["tooltip"] as Dictionary)["elements"]
	_check((tip_elems as Array).size() == tip_cnt + 1
		and String((tip_elems[tip_elems.size() - 1] as Dictionary)["type"]) == "icon",
		"从图标库选用添加到注释")
	# 删除库条目（不影响已使用）
	editor._icon_lib_target = "comp"
	var lib_cnt: int = (editor.project_data["icon_library"] as Array).size()
	editor._on_icon_lib_delete(lib_cnt - 1)
	_check((editor.project_data["icon_library"] as Array).size() == lib_cnt - 1, "库条目可删除")
	_check((editor.selected_node.comp_data["icons"] as Array).size() == comp_icons_cnt + 1,
		"删除库条目不影响组件已使用的图标")

	# 35. 图标库对话框：滑块尺寸 / 铺满行宽 / 左键使用 / 右键删除
	var img35 := Image.create(5, 5, false, Image.FORMAT_RGBA8)
	img35.fill(Color(0.2, 0.8, 0.4))
	var src35 := ProjectSettings.globalize_path("user://iconlib_src2.png")
	img35.save_png(src35)
	var lib_size_35: int = (editor.project_data["icon_library"] as Array).size()
	editor._file_purpose = "lib_add"
	editor._on_file_selected(src35)  # 入库一条新图标
	_check((editor.project_data["icon_library"] as Array).size() == lib_size_35 + 1,
		"图标库新增一条")
	editor._select_by_id(comp2_id)
	editor._icon_lib_target = "comp"
	editor._open_icon_lib("comp")
	editor._on_icon_lib_size_changed(96.0)
	_check(editor._icon_lib_size == 96.0, "滑块调整图标显示尺寸")
	var expect_cols: int = clampi(int((420.0 - 12.0) / (96.0 + 8.0)), 1, 64)
	_check(editor._icon_lib_grid.columns == expect_cols,
		"网格列数按宽度铺满（%d 列）" % editor._icon_lib_grid.columns)
	var icons_cnt35: int = (editor.selected_node.comp_data["icons"] as Array).size()
	var ev_l := InputEventMouseButton.new()
	ev_l.button_index = MOUSE_BUTTON_LEFT
	ev_l.pressed = true
	editor._on_icon_lib_cell_input(ev_l, (editor.project_data["icon_library"] as Array).size() - 1)
	_check((editor.selected_node.comp_data["icons"] as Array).size() == icons_cnt35 + 1,
		"左键点图标 = 使用")
	var ev_r := InputEventMouseButton.new()
	ev_r.button_index = MOUSE_BUTTON_RIGHT
	ev_r.pressed = true
	editor._on_icon_lib_cell_input(ev_r, (editor.project_data["icon_library"] as Array).size() - 1)
	_check((editor.project_data["icon_library"] as Array).size() == lib_size_35,
		"右键点图标 = 删除（恢复到入库前数量）")

	# 36. 背景图层：多张导入 + 图层上移/下移（数组顺序 = 叠放顺序）
	var img36a := Image.create(10, 10, false, Image.FORMAT_RGBA8)
	img36a.fill(Color(0.8, 0.1, 0.1))
	var src36a := ProjectSettings.globalize_path("user://bg_layer_a.png")
	img36a.save_png(src36a)
	var img36b := Image.create(12, 12, false, Image.FORMAT_RGBA8)
	img36b.fill(Color(0.1, 0.1, 0.8))
	var src36b := ProjectSettings.globalize_path("user://bg_layer_b.png")
	img36b.save_png(src36b)
	editor._file_purpose = "ref_add"
	editor._on_file_selected(src36a)
	editor._on_file_selected(src36b)
	var refs36: Array = editor._current_map_data().get("reference_images", [])
	_check(refs36.size() == 2, "地图可导入多张背景图（2 张）")
	var id_bottom: String = String((refs36[0] as Dictionary)["id"])
	var id_top: String = String((refs36[1] as Dictionary)["id"])
	editor._selected_ref_id = id_top
	editor._on_ref_move(1, -1)  # 顶层图层上移 → 交换到数组头部（更上层）
	_check(String((refs36[0] as Dictionary)["id"]) == id_top,
		"图层上移交换顺序（原顶层现在更上层）")
	_check(editor._selected_ref_id == id_top, "选中跟随移动的图层")
	# 渲染顺序：ref_layer 第一个子节点 = 数组第一个（更上层）
	var map_node36: MapNode = editor._current_map_node()
	var first_spr: Sprite2D = null
	for c in map_node36.ref_layer.get_children():
		if c is Sprite2D and not c.is_queued_for_deletion():
			first_spr = c
			break
	_check(first_spr != null and String(first_spr.get_meta("ref_id")) == id_top,
		"渲染顺序与图层顺序一致（上层先渲染）")
	editor._on_ref_move(0, 1)  # 下移还原
	_check(String((refs36[0] as Dictionary)["id"]) == id_bottom, "图层下移还原")
	# 列表显示顺序：最顶层（数组尾）显示在第一行（与常见图层面板一致）。
	# 显示用导入时的原始文件名（非去重哈希名）
	editor._refresh_ref_list()
	_check(String((refs36[0] as Dictionary).get("name", "")) == "bg_layer_a.png"
		and String((refs36[1] as Dictionary).get("name", "")) == "bg_layer_b.png",
		"参考图记录原始文件名")
	var row36a: HBoxContainer = editor._ref_box.get_child(0) as HBoxContainer
	var name36a: Button = row36a.get_child(2) as Button
	_check(name36a.text.contains("bg_layer_b"), "列表第一行=最顶层图层（原始文件名）")
	var row36b: HBoxContainer = editor._ref_box.get_child(1) as HBoxContainer
	var name36b: Button = row36b.get_child(2) as Button
	_check(name36b.text.contains("bg_layer_a"), "列表第二行=更底层图层")
	# 切换地图后背景图层列表随当前地图刷新（此前漏刷显示旧地图内容）
	var prev_map36: String = editor.current_map_id
	editor._on_add_map()
	await get_tree().process_frame
	var empty36: Label = editor._ref_box.get_child(0) as Label
	_check(editor._ref_box.get_child_count() == 1 and empty36 != null
		and empty36.text.contains("无背景图层"), "切换到新地图后列表显示新地图内容（空）")
	editor._focus_map(prev_map36)
	await get_tree().process_frame
	var back36: HBoxContainer = editor._ref_box.get_child(0) as HBoxContainer
	var back_name36: Button = back36.get_child(2) as Button
	_check(back_name36.text.contains("bg_layer_b"), "切回原地图后列表恢复该地图图层")
	# 图标库格子中灰背景
	editor._icon_lib_target = "comp"
	editor._open_icon_lib("comp")
	var lib_cell: Button = editor._icon_lib_grid.get_child(0) if editor._icon_lib_grid.get_child_count() > 0 else null
	var cell_sb := lib_cell.get_theme_stylebox("normal") as StyleBoxFlat if lib_cell != null else null
	_check(cell_sb != null and cell_sb.bg_color.r > 0.5 and cell_sb.bg_color.r < 0.6,
		"图标库格子背景为中灰")
	editor._icon_lib_dialog.hide()

	# 37. 文件选择对话框（FilePicker）：拼音排序 / 目录优先 / 过滤 / 图片预览 / 确认
	editor._open_file_dialog("icon_add")  # 触发对话框懒创建（会弹出，测试直接驱动内部方法）
	var picker: FilePicker = editor._file_dialog
	_check(picker != null, "文件选择对话框为自绘 FilePicker")
	# 拼音排序键：安(an) < 中(zhong)——Unicode 码点顺序相反（中 4E2D < 安 5B89）
	_check(PinyinDB.sort_key("安徽") < PinyinDB.sort_key("中国"), "汉字按读音排序（an < zhong，码点顺序相反）")
	_check(PinyinDB.sort_key("beijing") < PinyinDB.sort_key("上海"), "英文与汉字混合按读音排（b < shang）")
	# 目录列举：临时目录 = 子目录 + 安.png + b.png + 中国.png + 忽略.txt
	var tmp_dir: String = ProjectSettings.globalize_path("user://picker_test")
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	DirAccess.make_dir_recursive_absolute(tmp_dir + "/子目录")
	var img37 := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img37.fill(Color(1.0, 0.0, 0.0))
	img37.save_png(tmp_dir + "/中国.png")
	img37.save_png(tmp_dir + "/安徽.png")
	var f37 := FileAccess.open(tmp_dir + "/b.png", FileAccess.WRITE)
	f37.store_8(0)
	f37.close()
	var f37b := FileAccess.open(tmp_dir + "/忽略.txt", FileAccess.WRITE)
	f37b.store_8(0)
	f37b.close()
	picker.set_filters(PackedStringArray(["*.png ; 图片"]))
	picker._navigate(tmp_dir)
	var items37: Array = (picker._tree.get_root() as TreeItem).get_children()
	var names37: Array = []
	for it: TreeItem in items37:
		names37.append(String(it.get_text(0)))
	_check(names37 == ["子目录", "安徽.png", "b.png", "中国.png"],
		"目录在前、文件按拼音排序、过滤掉非 png（实际 %s）" % str(names37))
	# 选中 png → 预览纹理生成 + 记录选中路径；选中后确认 → 发 file_selected
	var got_paths: Array = []  # lambda 按值捕获局部变量，用引用类型（数组）承接信号
	picker.file_selected.connect(func(pp: String) -> void: got_paths.append(pp))
	var png_item: TreeItem = items37[1]
	png_item.select(0)
	picker._on_tree_selected()
	_check(String(png_item.get_meta("type")) == "file" and picker._preview_rect.texture != null, "选中图片生成预览纹理")
	picker._on_confirmed()
	_check((got_paths as Array).size() == 1 and String(got_paths[0]) == tmp_dir.path_join("安徽.png"),
		"确认后发出选中文件路径")
	# 非 png 选中 → 无预览
	picker.set_filters(PackedStringArray())
	picker._navigate(tmp_dir)
	var all_items: Array = (picker._tree.get_root() as TreeItem).get_children()
	for it: TreeItem in all_items:
		if String(it.get_text(0)) == "忽略.txt":
			it.select(0)
			picker._on_tree_selected()
	_check(picker._preview_rect.texture == null, "非图片文件无预览")
	# 保存模式：文件名回填 + 确认发出完整路径
	picker.save_dialog("导出.gmproj", tmp_dir)
	picker._on_confirmed()
	_check((got_paths as Array).size() == 2 and String(got_paths[1]) == tmp_dir.path_join("导出.gmproj"),
		"保存模式确认发出 文件名+目录 路径")
	picker.hide()
	# 清理
	DirAccess.remove_absolute(tmp_dir + "/安徽.png")
	DirAccess.remove_absolute(tmp_dir + "/中国.png")
	DirAccess.remove_absolute(tmp_dir + "/b.png")
	DirAccess.remove_absolute(tmp_dir + "/忽略.txt")
	DirAccess.remove_absolute(tmp_dir + "/子目录")
	DirAccess.remove_absolute(tmp_dir)

	# 38. 底部面板：折叠/分区/图文/图例扫描/跨图引用/预览组件列表
	# （在全新维度上测试，避免更早用例的组件/图标干扰计数）
	# 基线重置：折叠态跨运行持久化，异常中断的运行可能残留 true
	editor.panel_system.bottom_collapsed = false
	Store.set_editor_setting("bottom_panel_collapsed", false)
	editor._rebuild_bottom_panel()
	editor.panel_system.refresh()
	# 折叠切换
	var collapsed_before: bool = editor.panel_system.bottom_collapsed
	editor.panel_system.toggle_bottom()
	_check(editor.panel_system.bottom_collapsed != collapsed_before and bool(Store.get_editor_setting("bottom_panel_collapsed", false)) == editor.panel_system.bottom_collapsed,
		"底部面板可折叠且持久化")
	editor.panel_system.toggle_bottom()  # 恢复展开
	editor._on_add_dimension()
	await get_tree().process_frame
	var dim38_id: String = editor.current_map_id  # 新维度自动建第一张地图并聚焦
	_check((editor._current_map_data()["components"] as Array).is_empty(), "新维度地图干净")
	# 添加区域
	editor._on_bottom_add_region("text_image")
	editor._on_bottom_add_region("legend")
	var regions38: Array = editor._bottom_regions_data()
	_check(regions38.size() == 2, "添加图文+图例两个区域")
	var region38a: Dictionary = regions38[0]
	var region38b: Dictionary = regions38[1]
	_check(String(region38b["type"]) == "legend" and editor._bottom_sel_id == String(region38b["id"]),
		"新区域自动选中")
	# 切换地图时底部子面板随当前地图刷新（区域数据属于地图）
	editor._on_add_map()  # 同维度第二张地图（底部区域为空）
	var map38b_id: String = editor.current_map_id
	editor._focus_map(dim38_id)
	await get_tree().process_frame
	editor._focus_map(map38b_id)
	await get_tree().process_frame
	var shown38b := 0
	for c in editor._bottom_regions_box.get_children():
		if c is PanelContainer:
			shown38b += 1
	_check(shown38b == 0,
		"切到同维度其他地图后底部子面板显示该地图的区域（%d 个，期望 0）" % shown38b)
	editor._focus_map(dim38_id)
	await get_tree().process_frame
	var shown38 := 0
	for c in editor._bottom_regions_box.get_children():
		if c is PanelContainer:
			shown38 += 1
	_check(shown38 == 2, "切回原地图后底部子面板恢复其区域（%d 个）" % shown38)
	editor._select_bottom_region(String(region38b["id"]))  # 恢复选中（_on_add_map 会清空）
	# 回归：选中区域后右侧检查器显示底部区域编辑器（曾漏接分支无反应）
	editor._rebuild_inspector()
	var ins38_first: Label = null
	for c in editor._inspector_box.get_children():
		if c is Label and String((c as Label).text).begins_with("底部区域"):
			ins38_first = c
			break
	_check(ins38_first != null, "选中区域后检查器显示底部区域编辑参数")
	# 鼠标不在 UI 上时 _mouse_over_ui 为 false（悬停拾取不被误屏蔽）
	_check(editor._mouse_over_ui() == false, "无悬停控件时鼠标不在 UI 上")
	# 图文：文本增改 + 图片（文件导入自动入库）
	editor._on_bottom_add_text(region38a)
	editor._on_bottom_text_submitted("补给点说明", region38a, 0)
	_check(String(((region38a["items"] as Array)[0] as Dictionary)["content"]) == "补给点说明",
		"区域文本增改")
	var img38 := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	img38.fill(Color(0.9, 0.7, 0.1))
	var src38 := ProjectSettings.globalize_path("user://bottom_region_img.png")
	img38.save_png(src38)
	editor._select_bottom_region(String(region38a["id"]))
	editor._file_purpose = "region_img_add"
	editor._on_file_selected(src38)
	_check((region38a["items"] as Array).size() == 2, "区域图片添加（文件导入,items 统一列表）")
	# 图文编辑:统一 items 列表 + 拖拽排序 + 字号/颜色/缩放(显示层同步生效)
	editor._on_bottom_text_size_changed(24.0, region38a, 0)
	editor._on_bottom_text_color_changed(Color(1.0, 0.5, 0.0), region38a, 0)
	_check(int((region38a["items"][0] as Dictionary).get("font_size", 0)) == 24
		and String((region38a["items"][0] as Dictionary).get("color", "")) == "ff8000",
		"文字大小与颜色写入")
	editor._on_bottom_img_scale_changed(1.5, region38a, 1)
	_check(absf(float((region38a["items"][1] as Dictionary).get("scale", 0.0)) - 1.5) < 0.01,
		"图片缩放写入")
	# 拖拽排序:图片(items[1])拖到 items[0] 前 → 顺序交换,row 继承目标行
	var fake_list38 := VBoxContainer.new()
	add_child(fake_list38)
	for k in 2:
		var frow := HBoxContainer.new()
		frow.set_meta("bottom_item", true)
		frow.add_child(Label.new())
		fake_list38.add_child(frow)
	await get_tree().process_frame
	editor._bottom_item_drag = {"region": region38a, "index": 1, "start_y": 0.0,
		"moved": true, "box": fake_list38}
	editor._bottom_item_drag_to_nearest(
		fake_list38.get_child(0).get_global_rect().get_center().y, fake_list38, region38a)
	_check(String((region38a["items"][0] as Dictionary).get("type", "")) == "image"
		and String((region38a["items"][1] as Dictionary).get("type", "")) == "text",
		"拖拽排序交换条目顺序")
	_check(int((region38a["items"][0] as Dictionary).get("row", -1)) == 1,
		"拖拽只换序不改行归属（图片仍在其原行，不并入文本所在行）")
	_check(editor._bottom_regions_box.get_child(0).get_child(0).get_child(0).get_child_count() == 2,
		"不同行的元素拖拽后仍各占一行（不产生同行合并）")
	editor._bottom_item_drag = {}
	fake_list38.queue_free()
	# 显示层:拖拽后数组 [图片(row1), 文本(row0)] → 两行,各自一行
	var ti_v38: VBoxContainer = (editor._bottom_regions_box.get_child(0).get_child(0)
		as ScrollContainer).get_child(0) as VBoxContainer
	var tr38i: TextureRect = (ti_v38.get_child(0) as HBoxContainer).get_child(0) as TextureRect
	var lbl38i: Label = (ti_v38.get_child(1) as HBoxContainer).get_child(0) as Label
	_check(absf(tr38i.custom_minimum_size.x - 72.0) < 0.01,
		"图片缩放显示生效（48*1.5=72）")
	_check(lbl38i.get_theme_font_size("font_size") == 24
		and lbl38i.get_theme_color("font_color") == Color("ff8000"),
		"文字大小/颜色显示生效")
	# 图文区域图片按实际宽高比定尺寸（宽图不再上下留白）
	var ratio_img := Image.create(96, 32, false, Image.FORMAT_RGBA8)
	ratio_img.fill(Color(0.2, 0.8, 0.4))
	var ratio_path := ProjectSettings.globalize_path("user://probe_ratio.png")
	ratio_img.save_png(ratio_path)
	var ratio_rel: String = store.import_image(editor.project_id, ratio_path)
	(region38a["items"] as Array).append({"type": "image", "path": ratio_rel, "scale": 1.0, "row": 0})
	editor._rebuild_bottom_panel()
	await get_tree().process_frame
	# 重建后旧显示树已 freed → 重新取 region38a 的显示容器
	var ti_v38b: VBoxContainer = (editor._bottom_regions_box.get_child(0).get_child(0)
		as ScrollContainer).get_child(0) as VBoxContainer
	var ratio_found := false
	for hb in ti_v38b.get_children():
		if hb is HBoxContainer:
			for cc in (hb as HBoxContainer).get_children():
				if cc is TextureRect and absf((cc as TextureRect).custom_minimum_size.y - 16.0) < 0.01 						and absf((cc as TextureRect).custom_minimum_size.x - 48.0) < 0.01:
					ratio_found = true
	_check(ratio_found, "宽图按比例定尺寸（96×32 → 48×16，无上下留白）")
	(region38a["items"] as Array).remove_at((region38a["items"] as Array).size() - 1)
	editor._rebuild_bottom_panel()
	await get_tree().process_frame
	# 鼠标不在 UI 上时 _mouse_over_ui 为 false（悬停拾取不被误屏蔽）
	_check(editor._mouse_over_ui() == false, "无悬停控件时鼠标不在 UI 上")
	# 组件：A 主图标 ×2（其一命名"补给站"）、B 主图标 ×1、无图标 ×1
	var imgA := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	imgA.fill(Color(1.0, 0.0, 0.0))
	var srcA := ProjectSettings.globalize_path("user://legend_icon_a.png")
	imgA.save_png(srcA)
	var imgB := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	imgB.fill(Color(0.0, 0.0, 1.0))
	var srcB := ProjectSettings.globalize_path("user://legend_icon_b.png")
	imgB.save_png(srcB)
	var imgC := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	imgC.fill(Color(0.0, 1.0, 0.0))
	var srcC := ProjectSettings.globalize_path("user://legend_icon_c.png")
	imgC.save_png(srcC)
	var imgD := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	imgD.fill(Color(1.0, 1.0, 0.0))
	var srcD := ProjectSettings.globalize_path("user://legend_icon_d.png")
	imgD.save_png(srcD)
	editor._place_component_from_pending(Vector2(300.0, 300.0))
	var compA1_id: String = String(editor.selected_node.comp_data["id"])
	editor._add_text()
	editor._on_text_submitted("补给站", editor.selected_node.comp_data["texts"], 0)
	editor._file_purpose = "icon_add"
	editor._on_file_selected(srcA)
	editor._place_component_from_pending(Vector2(360.0, 300.0))
	var compA2_id: String = String(editor.selected_node.comp_data["id"])
	editor._file_purpose = "icon_add"
	editor._on_file_selected(srcA)
	editor._place_component_from_pending(Vector2(420.0, 300.0))
	var compB_id: String = String(editor.selected_node.comp_data["id"])
	# 给 compB 加一个不同路径的副图标：扫描"读取所有图标"时应把它也登记进图例
	(editor.selected_node.comp_data["icons"] as Array).append(
		store.new_icon_item(store.import_image(editor.project_id, srcC)))
	editor._file_purpose = "icon_add"
	editor._on_file_selected(srcB)
	editor._place_component_from_pending(Vector2(480.0, 300.0))
	var compX_id: String = String(editor.selected_node.comp_data["id"])  # 无主图标组件
	# 一键读取主图标：A 两个同路径去重为 1 条 + B 1 条 = 2 条；无图标组件跳过
	# compA1 有悬停注释文本 → 扫描自动取其第一个文本作为图例说明
	editor._select_by_id(compA1_id)
	editor._on_tip_add_clicked("text", editor.selected_node.comp_data)
	editor._on_text_submitted("资源点注释",
		((editor.selected_node.comp_data["tooltip"] as Dictionary)["elements"] as Array), 0)
	# 注释里再放一个图标元素(srcD)：扫描"读取所有图标"时应包含悬浮注释图标
	var tip_icon: Dictionary = store.new_tip_element("icon")
	tip_icon["path"] = store.import_image(editor.project_id, srcD)
	((editor.selected_node.comp_data["tooltip"] as Dictionary)["elements"] as Array).append(tip_icon)
	editor._select_bottom_region(String(region38b["id"]))
	_check(editor._legend_items_for(region38b).is_empty(), "扫描前图例为空")
	editor._on_legend_scan(region38b)
	var legend_items: Array = editor._legend_items_for(region38b)
	_check(legend_items.size() == 4,
		"一键读取所有图标：组件主/副 + 悬浮注释图标按路径去重 = %d 条" % legend_items.size())
	_check(String((legend_items[0] as Dictionary)["desc"]) == "资源点注释"
		and String((legend_items[1] as Dictionary)["desc"]) == "资源点注释"
		and String((legend_items[2] as Dictionary)["desc"]) == ""
		and String((legend_items[3] as Dictionary)["desc"]) == "",
		"说明取组件悬停注释首文本（无注释组件为空）")
	# 修改说明
	editor._on_legend_desc_submitted("补给类", dim38_id, 0)
	_check(String((legend_items[0] as Dictionary)["desc"]) == "补给类", "图例说明可修改")
	# 跨地图引用图例：新建一张图塞条目，图例区域指向它
	editor._on_add_map()
	await get_tree().process_frame
	var map38_id: String = editor.current_map_id
	var map38_data: Dictionary = editor._current_map_data()
	if not map38_data.has("legend"):
		map38_data["legend"] = Store.new_legend_data()
	((map38_data["legend"] as Dictionary)["items"] as Array).append(Store.new_legend_item("assets/other.png", "外部图例"))
	# 回到图例区域所在地图（新维度第一张）
	editor._on_map_selected(0)
	await get_tree().process_frame
	editor._select_bottom_region(String(region38b["id"]))
	var map_ids38: Array = _collect_map_ids(editor)
	var map38_idx := map_ids38.find(map38_id) + 1
	editor._on_bottom_source_selected(map38_idx, region38b, map_ids38)
	var items_src: Array = editor._legend_items_for(region38b)
	_check(items_src.size() == 1 and String((items_src[0] as Dictionary)["desc"]) == "外部图例",
		"图例区域可调用其他地图的图例")
	_check(editor._legend_owner_map_id(region38b) == map38_id, "来源地图正确")
	# 切回本地图例并预览测试
	editor._on_bottom_source_selected(0, region38b, map_ids38)
	_check(editor._legend_items_for(region38b).size() == 4, "切回本地图例（含副/注释图标共 4 条）")
	editor._set_preview_mode(true)
	var comp_a1_icon: String = _comp_main_icon(editor, dim38_id, compA1_id)
	var item_a: Dictionary = {}
	for it: Dictionary in editor._legend_items_for(region38b):
		if String(it["icon_path"]) == comp_a1_icon:
			item_a = it
			break
	_check(not item_a.is_empty(), "找到 A 图标图例条目")
	editor._on_legend_item_clicked(dim38_id, item_a)
	_check(editor.panel_system.right_panel.visible and editor._legend_list_active, "预览点击图例显示右侧组件列表")
	var comps38: Array = editor._components_with_main_icon(dim38_id, comp_a1_icon)
	_check(comps38.size() == 2 and String((comps38[0] as Dictionary)["name"]) == "补给站",
		"组件列表按主图标过滤且名称取第一个文本")
	# 组件列表条目显示组件主图标（inspector 中带 icon 的 Button）
	var iconed_btn38: Button = null
	for c in editor._inspector_box.get_children():
		if c is Button and (c as Button).icon != null:
			iconed_btn38 = c
			break
	_check(iconed_btn38 != null, "组件列表条目显示主图标")
	# 图例显示盒：宽高独立上限（非 1:1）——宽图标 2:1 显示 48x24，高图标 12x24
	var wide_img := Image.create(64, 32, false, Image.FORMAT_RGBA8)
	wide_img.fill(Color(1.0, 0.4, 0.2))
	var wide_src := ProjectSettings.globalize_path("user://probe_wide_icon.png")
	wide_img.save_png(wide_src)
	editor._legend_icon_cache.clear()
	var wide_tex: Texture2D = editor._legend_icon_texture(
		Store.import_image(pid, wide_src))
	_check(wide_tex.get_size() == editor.LEGEND_ICON_BOX,
		"宽图标 fit 显示盒（%s → %s）" % [Vector2(64, 32), wide_tex.get_size()])
	# 搜索范围扩展：副图标（icons 非首位项）与悬浮注释图标也参与匹配
	var comp_data_b38: Dictionary = {}
	var comp_data_x38: Dictionary = {}
	for c38: Dictionary in (editor._find_map_data_by_id(dim38_id)["components"] as Array):
		if String(c38.get("id", "")) == compB_id:
			comp_data_b38 = c38
		elif String(c38.get("id", "")) == compX_id:
			comp_data_x38 = c38
	(comp_data_b38["icons"] as Array).append(Store.new_icon_item(comp_a1_icon))
	_check(editor._components_with_main_icon(dim38_id, comp_a1_icon).size() == 3,
		"副图标参与图例搜索")
	comp_data_x38["tooltip"] = {"elements": [Store.new_tip_element("icon")]}
	((comp_data_x38["tooltip"] as Dictionary)["elements"][0] as Dictionary)["path"] = comp_a1_icon
	_check(editor._components_with_main_icon(dim38_id, comp_a1_icon).size() == 4,
		"悬浮注释图标参与图例搜索")
	# 点击条目 → 飞行到组件
	var map_node38: MapNode = editor._current_map_node()
	var expect38: Vector2 = map_node38.to_global(Geo.vec2(_comp_pos(editor, dim38_id, compA1_id))) \
		+ editor._visible_center_offset_world()  # 落点在未被面板遮挡区域的中心
	editor._goto_legend_component(dim38_id, compA1_id)
	await get_tree().create_timer(0.9).timeout
	_check(editor.camera.global_position.distance_to(expect38) < 5.0,
		"点击条目飞行到组件位置（%s ≈ %s）" % [editor.camera.global_position, expect38])
	editor._on_legend_list_close()
	_check(editor.panel_system.right_panel.visible and not editor._legend_list_active,
		"关闭列表退出组件列表（预览下右面板保留）")
	editor._set_preview_mode(false)
	await get_tree().process_frame
	# 分区拖宽：ratio 和不变、单调移动
	editor._bottom_drag_idx = 1
	editor._bottom_drag_pair = Vector2(1.0, 1.0)
	var sum_before: float = float(regions38[0]["ratio"]) + float(regions38[1]["ratio"])
	editor._bottom_apply_drag(1, 80.0)
	var sum_after: float = float(regions38[0]["ratio"]) + float(regions38[1]["ratio"])
	_check(absf(sum_after - sum_before) < 0.001 and float(regions38[0]["ratio"]) > float(regions38[1]["ratio"]),
		"分隔条拖拽调整相邻区域宽度（总和守恒）")

	# 38b. 图例条目拖动排序（真实 gui_input 事件路径）+ 填充方向切换
	var legend_region38b: Dictionary = regions38[1]
	var flow38b: Container = (editor._bottom_regions_box.get_child(2).get_child(0)
		as ScrollContainer).get_child(0) as Container
	var btns38b: Array = []
	for c in flow38b.get_children():
		if c is Button and (c as Button).has_meta("legend_item"):
			btns38b.append(c)
	_check(btns38b.size() == 4, "图例区域显示四个可拖条目")
	var items38b: Array = editor._legend_items_for(legend_region38b)
	var id38b0: String = String((items38b[0] as Dictionary)["id"])
	var id38b1: String = String((items38b[1] as Dictionary)["id"])
	var press38b := InputEventMouseButton.new()
	press38b.button_index = MOUSE_BUTTON_LEFT
	press38b.pressed = true
	press38b.global_position = (btns38b[0] as Control).get_global_rect().get_center()
	editor._on_legend_item_gui_input(press38b, editor.current_map_id, 0, flow38b)
	var mot38b := InputEventMouseMotion.new()
	mot38b.global_position = (btns38b[1] as Control).get_global_rect().get_center()
	editor._on_legend_item_gui_input(mot38b, editor.current_map_id, 0, flow38b)
	var items38b_after: Array = editor._legend_items_for(legend_region38b)
	_check(String((items38b_after[0] as Dictionary)["id"]) == id38b1
		and String((items38b_after[1] as Dictionary)["id"]) == id38b0,
		"图例条目拖动交换顺序（数据）")
	_check(flow38b.get_child(0) == btns38b[1], "图例条目拖动显示实时重排（不重建）")
	var rel38b := InputEventMouseButton.new()
	rel38b.button_index = MOUSE_BUTTON_LEFT
	rel38b.pressed = false
	rel38b.global_position = mot38b.global_position
	editor._on_legend_item_gui_input(rel38b, editor.current_map_id, 0, flow38b)
	_check(editor._legend_drag.is_empty(), "松开结束拖拽")
	# 填充方向：纵向 → VFlow + 水平滚动；横向还原
	editor._on_bottom_fill_dir_selected(1, legend_region38b)
	await get_tree().process_frame
	var scroll38v: ScrollContainer = editor._bottom_regions_box.get_child(2).get_child(0) as ScrollContainer
	var flow38v: Container = scroll38v.get_child(0) as Container
	_check(flow38v is VFlowContainer
		and scroll38v.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
		and scroll38v.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
		"纵向填充：VFlow 容器 + 固定占位水平滚动条（SHOW_ALWAYS 防布局互馈）")
	editor._on_bottom_fill_dir_selected(0, legend_region38b)
	await get_tree().process_frame
	var scroll38h: ScrollContainer = editor._bottom_regions_box.get_child(2).get_child(0) as ScrollContainer
	_check(scroll38h.get_child(0) is HFlowContainer
		and scroll38h.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_SHOW_ALWAYS,
		"横向填充还原：HFlow + 固定占位纵向滚动条")

	# 注:分隔条真实事件路径(press→motion 流、指针捕获)headless 下无法覆盖
	# (DisplayServer dummy 无 gui 鼠标路由),以窗口模式 Input.parse_input_event
	# 探针验证:连续 5 次 motion ratio 单调递增、panel min 宽实时同步、release 清态。
	# headless 覆盖拖拽核心(直调 _bottom_apply_drag,见上方"总和守恒"用例)。

	# 39. 五区面板：左右收起 + 占角语义 + 底部高度可调（PanelSystem）
	var ps39: PanelSystem = editor.panel_system
	var vp39: Vector2 = get_viewport().get_visible_rect().size
	ps39.left_collapsed = false
	ps39.right_collapsed = false
	ps39.bottom_collapsed = false
	ps39.left_occupy = false
	ps39.right_occupy = false
	ps39.refresh()
	ps39.toggle_side("left")
	_check(ps39.left_collapsed and not ps39.left_panel.visible
		and bool(Store.get_editor_setting("ui_left_collapsed", false)),
		"左子面板可收起且持久化")
	_check(absf(ps39.bottom_panel.position.x) < 0.01, "左收起后底部子面板占全宽")
	ps39.toggle_side("left")
	_check(not ps39.left_collapsed and ps39.left_panel.visible
		and absf(ps39.bottom_panel.position.x) < 0.01,
		"左展开恢复（占角关：左下角由底部子面板占用）")
	ps39.toggle_side("right")
	_check(ps39.right_collapsed and not ps39.right_panel.visible
		and absf(ps39.bottom_panel.position.x + ps39.bottom_panel.size.x - vp39.x) < 0.01,
		"右子面板可收起（底部占满右侧）")
	ps39.toggle_side("right")

	# 39b. 占角语义：开=侧面板延伸到底、底部让出该侧；关=底部占用下角
	var left_w_base39: float = ps39.left_width
	ps39.set_occupy("left", true)
	var edge39: float = ps39.left_width_eff()
	_check(absf(ps39.bottom_panel.position.x - edge39) < 0.01,
		"占角开：底部子面板左边界=左子面板边界（x=%.0f）" % edge39)
	_check(absf(ps39._left_handle.position.y + ps39._left_handle.size.y
		- (vp39.y - PanelSystem.STATUS_H)) < 2.0,
		"占角开：拖拽条贯穿到状态栏上缘（同一条可拖边）")
	ps39.left_width = 480.0
	ps39.refresh()
	_check(absf(ps39.bottom_panel.position.x - ps39.left_width_eff()) < 0.01,
		"占角开：拖宽时两条边同步")
	ps39.left_width = left_w_base39
	ps39.set_occupy("left", false)
	_check(absf(ps39.bottom_panel.position.x) < 0.01,
		"占角关：底部子面板占用左下角（延伸到屏幕左缘）")
	_check(absf(ps39._left_handle.position.y + ps39._left_handle.size.y
		- ps39.bottom_panel.position.y) < 2.0,
		"占角关：拖拽条止于底部子面板上缘（不伸进下面板）")
	_check(ps39.left_width_eff() >= ps39.left_width, "有效宽度含 min 宽下限")

	# 占角按钮真实信号路径：toggled(on) → 状态生效
	ps39._left_occupy_btn.toggled.emit(true)
	_check(ps39.left_occupy, "左占角按钮 toggled 信号生效")
	ps39._left_occupy_btn.toggled.emit(false)
	_check(not ps39.left_occupy, "左占角按钮取消生效")
	ps39._right_occupy_btn.toggled.emit(true)
	_check(ps39.right_occupy, "右占角按钮 toggled 信号生效")
	ps39._right_occupy_btn.toggled.emit(false)
	_check(not ps39.right_occupy, "右占角按钮取消生效")

	# 底部高度：上缘拖拽条（真实 gui_input 事件路径）
	var h39_before: float = ps39.bottom_height
	var rpress39 := InputEventMouseButton.new()
	rpress39.button_index = MOUSE_BUTTON_LEFT
	rpress39.pressed = true
	rpress39.global_position = Vector2(600.0, ps39.bottom_panel.position.y)
	ps39._on_handle_input(rpress39, "bottom")
	_check(ps39._drag_kind == "bottom", "高度拖拽条按下进入拖拽")
	var rmot39 := InputEventMouseMotion.new()
	rmot39.global_position = Vector2(600.0, rpress39.global_position.y - 60.0)  # 向上拖 60 → 变高
	ps39._on_handle_input(rmot39, "bottom")
	_check(absf(ps39.bottom_height - (h39_before + 60.0)) < 0.01
		or ps39.bottom_height == PanelSystem.BOTTOM_MAX,
		"向上拖动底部子面板变高（%f）" % ps39.bottom_height)
	# 高度拖拽时侧面板下缘同步（占角关：下缘 = 底部子面板上缘）
	var expect_side_h39: float = (ps39.bottom_panel.position.y - PanelSystem.TOP_H)
	_check(absf(ps39.left_panel.size.y - expect_side_h39) < 1.0
		and absf(ps39.right_panel.size.y - expect_side_h39) < 1.0,
		"高度拖拽时左右子面板下缘同步")
	_check(absf(ps39.bottom_panel.size.y - ps39.bottom_height_eff()) < 1.0,
		"面板高度应用到布局")
	var rrel39 := InputEventMouseButton.new()
	rrel39.button_index = MOUSE_BUTTON_LEFT
	rrel39.pressed = false
	rrel39.global_position = rmot39.global_position
	ps39._on_handle_input(rrel39, "bottom")
	_check(ps39._drag_kind == "", "松开结束高度拖拽")
	_check(absf(float(Store.get_editor_setting("bottom_panel_h", 0.0)) - ps39.bottom_height) < 0.01,
		"松开后高度持久化")
	ps39.bottom_height = 190.0
	ps39.refresh()

	# 39c. 预览模式下可调底面板高度（拖拽条可见 + 拖拽生效）
	editor._set_preview_mode(true)
	await get_tree().process_frame
	_check(ps39._bottom_handle.visible and not ps39.bottom_collapsed,
		"预览下高度拖拽条可见")
	_check(ps39.left_collapsed and not ps39.left_panel.visible, "预览下左子面板强制收起")
	var h39c: float = ps39.bottom_height
	var ppress39 := InputEventMouseButton.new()
	ppress39.button_index = MOUSE_BUTTON_LEFT
	ppress39.pressed = true
	ppress39.global_position = Vector2(600.0, ps39.bottom_panel.position.y)
	ps39._on_handle_input(ppress39, "bottom")
	_check(ps39._drag_kind == "bottom", "预览下按下进入高度拖拽")
	var pmot39 := InputEventMouseMotion.new()
	pmot39.global_position = Vector2(600.0, ppress39.global_position.y - 40.0)
	ps39._on_handle_input(pmot39, "bottom")
	_check(absf(ps39.bottom_height - (h39c + 40.0)) < 0.01
		or ps39.bottom_height == PanelSystem.BOTTOM_MAX,
		"预览下拖动高度生效（%f）" % ps39.bottom_height)
	editor._set_preview_mode(false)
	ps39.bottom_height = 190.0
	ps39.refresh()
	await get_tree().process_frame

	# 39d. 跳转面板遮挡补偿 + 滚轮屏蔽 + 图标 scale 0
	# 面板遮挡补偿：左面板 400/下面板 190 展开、右侧收起时，
	# 可见区 (400,56)-(1920,1698) 中心 (1160,877)，偏移 = 屏幕中心 - 该中心
	var ps39d: PanelSystem = editor.panel_system
	ps39d.left_width = 400.0
	ps39d.right_collapsed = true
	ps39d.left_collapsed = false
	ps39d.bottom_collapsed = false
	ps39d.bottom_height = 190.0
	ps39d.refresh()
	var off39d: Vector2 = editor._visible_center_offset_world()
	_check(off39d.distance_to(Vector2(-200.0, 83.0)) < 1.0,
		"跳转补偿偏移=屏幕中心-可见区中心（%s）" % off39d)
	# 全收起：仅顶栏(56)+状态栏(32)+底部折叠条(30)占位，无横向补偿
	ps39d.left_collapsed = true
	ps39d.bottom_collapsed = true
	ps39d.refresh()
	_check(absf(editor._visible_center_offset_world().x) < 0.01,
		"面板全收起时无横向补偿（%s）" % editor._visible_center_offset_world())
	ps39d.left_collapsed = false
	ps39d.bottom_collapsed = false
	ps39d.right_collapsed = false
	ps39d.refresh()
	# 边界环绕：边界 = 面板之间的可见区；环绕只传送鼠标并重置采样基准（无相机补偿）
	var cam_w: CameraController = editor.camera
	var vp_w: Vector2 = get_viewport().get_visible_rect().size
	var zoom_keep: Vector2 = cam_w.zoom
	var rot_keep: float = cam_w.rotation
	var pos_keep: Vector2 = cam_w.global_position
	cam_w.zoom = Vector2.ONE
	cam_w.rotation = 0.0
	cam_w.drag_rect = Rect2(Vector2(400.0, 56.0), Vector2(1200.0, 800.0))
	cam_w.global_position = Vector2.ZERO
	var tgt_edge: Vector2 = cam_w._wrap_mouse_if_at_edge(Vector2(400.0, 400.0))
	_check(tgt_edge != Vector2.INF and absf(tgt_edge.x - 1597.0) < 0.01
		and absf(tgt_edge.y - 400.0) < 0.01,
		"鼠标到面板右缘(可见区左边缘) → 传送到可见区右侧（%s）" % tgt_edge)
	var tgt_panel: Vector2 = cam_w._wrap_mouse_if_at_edge(Vector2(100.0, 400.0))
	_check(tgt_panel != Vector2.INF and absf(tgt_panel.x - 1597.0) < 0.01,
		"越过边缘到面板上 → 同样传送到可见区右侧（%s）" % tgt_panel)
	var tgt_right: Vector2 = cam_w._wrap_mouse_if_at_edge(Vector2(1600.0, 400.0))
	_check(tgt_right != Vector2.INF and absf(tgt_right.x - 403.0) < 0.01,
		"鼠标到右面板左缘 → 传送到可见区左侧（%s）" % tgt_right)
	var tgt_top: Vector2 = cam_w._wrap_mouse_if_at_edge(Vector2(1000.0, 56.0))
	_check(tgt_top != Vector2.INF and absf(tgt_top.y - 853.0) < 0.01,
		"鼠标到顶栏下缘 → 传送到可见区下方（%s）" % tgt_top)
	var tgt_mid: Vector2 = cam_w._wrap_mouse_if_at_edge(Vector2(1000.0, 400.0))
	_check(tgt_mid == Vector2.INF, "可见区中部不环绕")
	_check(cam_w.global_position == Vector2.ZERO, "环绕不产生相机补偿（补偿由采样基准重置承担）")
	# 拖拽采样平移
	cam_w._has_last_mouse = false
	cam_w._wrap_pending = false
	cam_w._pan_step(Vector2(500.0, 300.0))  # 首帧只建基准
	cam_w._pan_step(Vector2(520.0, 310.0))
	_check(cam_w.global_position.distance_to(Vector2(-20.0, -10.0)) < 0.01,
		"拖拽按鼠标位置采样平移（%s）" % cam_w.global_position)
	# 环绕后首帧只重置基准，不产生 warp 跳变位移
	cam_w.global_position = Vector2.ZERO
	cam_w._wrap_pending = true
	cam_w._pan_step(Vector2(1597.0, 300.0))
	_check(cam_w.global_position == Vector2.ZERO, "环绕后首帧不产生跳变位移")
	cam_w._pan_step(Vector2(1600.0, 300.0))
	_check(cam_w.global_position.distance_to(Vector2(-3.0, 0.0)) < 0.01,
		"环绕后继续正常平移（%s）" % cam_w.global_position)
	# 旋转视图下采样方向正确
	cam_w.global_position = Vector2.ZERO
	cam_w.rotation = PI * 0.5
	cam_w._has_last_mouse = false
	cam_w._wrap_pending = false
	cam_w._pan_step(Vector2(500.0, 300.0))
	cam_w._pan_step(Vector2(510.0, 300.0))
	var expect_rot := -Vector2(10.0, 0.0).rotated(PI * 0.5)
	_check(cam_w.global_position.distance_to(expect_rot) < 0.01,
		"旋转视图下采样平移方向正确（%s 期望 %s）" % [cam_w.global_position, expect_rot])
	# 面板半透明
	var lp_sb: StyleBox = editor.panel_system.left_panel.get_theme_stylebox("panel")
	_check(lp_sb is StyleBoxFlat and absf((lp_sb as StyleBoxFlat).bg_color.a - 0.5) < 0.01,
		"面板背景半透明 alpha=0.5（%s）" % (
			(lp_sb as StyleBoxFlat).bg_color.a if lp_sb is StyleBoxFlat else "非 StyleBoxFlat"))
	cam_w.zoom = zoom_keep
	cam_w.rotation = rot_keep
	cam_w.global_position = pos_keep
	cam_w.drag_rect = Rect2()

	# 滚轮屏蔽：ui_hover_active 时直调滚轮事件不改变缩放目标
	var z39d: Vector2 = editor.camera._target_zoom
	var wheel39d := InputEventMouseButton.new()
	wheel39d.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel39d.pressed = true
	editor.camera.ui_hover_active = true
	editor.camera._unhandled_input(wheel39d)
	_check(editor.camera._target_zoom == z39d, "鼠标在面板上时滚轮不缩放")
	editor.camera.ui_hover_active = false
	editor.camera._unhandled_input(wheel39d)
	_check(editor.camera._target_zoom != z39d, "鼠标不在面板上时滚轮正常缩放")
	# 图标缩放 0：sprite 缩放为 0（不渲染）
	var icon_img39 := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	icon_img39.fill(Color(1, 0, 0))
	var icon_src39 := ProjectSettings.globalize_path("user://probe_scale0.png")
	icon_img39.save_png(icon_src39)
	var icon_rel39: String = Store.import_image(pid, icon_src39)
	var cn39 := ComponentNode.new()
	cn39.project_id = pid
	cn39.comp_data = {"icons": [{"path": icon_rel39, "size": 32.0, "scale": 0.0}], "texts": []}
	var sp39: Sprite2D = cn39._make_icon(cn39.comp_data["icons"][0])
	# Godot 会把 Node2D scale=0 钳制为 1e-05（防退化矩阵），渲染上等效不可见
	_check(sp39.scale.x < 0.001, "图标缩放允许设为 0（sprite 缩放≈0 不渲染，%s）" % sp39.scale)
	cn39.free()
	# 加载纹理生成 mipmap(视角缩小时防摩尔纹)
	var mm_img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	mm_img.fill(Color(0.2, 0.6, 0.9))
	var mm_src := ProjectSettings.globalize_path("user://probe_mipmap.png")
	mm_img.save_png(mm_src)
	var mm_tex: Texture2D = Store.load_texture_from_project(pid, Store.import_image(pid, mm_src))
	_check(mm_tex != null and mm_tex.get_image().has_mipmaps(), "加载纹理已生成 mipmap")

	# 清理
	store.delete_project(pid)
	if failures == 0:
		print("INTEGRATION RESULT: ALL PASS")
		get_tree().quit(0)
	else:
		print("INTEGRATION RESULT: %d FAILURES" % failures)
		get_tree().quit(1)


func _current_map_id_ok(ed: Node) -> String:
	return ed.current_map_id


func _first_map_id(ed: Node) -> String:
	return String(((ed.project_data["dimensions"] as Array)[0]["maps"] as Array)[0]["id"])


func _find_map_index_by_id(ed: Node, map_id: String) -> int:
	var maps: Array = (ed.project_data["dimensions"] as Array)[0]["maps"]
	for i in maps.size():
		if String((maps[i] as Dictionary)["id"]) == map_id:
			return i
	return 0


func _collect_map_ids(ed: Node) -> Array:
	var out: Array = []
	for d: Dictionary in ed.project_data["dimensions"]:
		for m: Dictionary in d["maps"]:
			out.append(String(m["id"]))
	return out


func _find_map_data(ed: Node, map_id: String) -> Dictionary:
	for d: Dictionary in ed.project_data["dimensions"]:
		for m: Dictionary in d["maps"]:
			if String(m["id"]) == map_id:
				return m
	return {}


func _legend_items_of_map(ed: Node, map_id: String) -> Array:
	var md: Dictionary = _find_map_data(ed, map_id)
	return (md["legend"] as Dictionary)["items"]


func _comp_pos(ed: Node, map_id: String, comp_id: String) -> Array:
	for c: Dictionary in (_find_map_data(ed, map_id)["components"] as Array):
		if String(c["id"]) == comp_id:
			return c["position"]
	return [0.0, 0.0]


func _comp_main_icon(ed: Node, map_id: String, comp_id: String) -> String:
	for c: Dictionary in (_find_map_data(ed, map_id)["components"] as Array):
		if String(c["id"]) == comp_id:
			var icons: Array = c["icons"]
			return String((icons[0] as Dictionary)["path"]) if not icons.is_empty() else "<无>"
	return "<未找到>"


func _bottom_h_editor(ed: Node) -> float:
	return ed.panel_system.bottom_height_eff()
