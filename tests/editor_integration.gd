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

	# 6. 坐标标定：原点(0,0) + 标定点 → 两点计算步长
	editor._set_tool(editor.Tool.CALIBRATE)
	_check(editor.active_tool == editor.Tool.CALIBRATE, "标定工具已激活")
	editor._add_calibration_point(Vector2(200.0, 100.0), Vector2(2.0, 1.0))
	var cs2: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs2["step"][0]) - 100.0) < 0.001 and absf(float(cs2["step"][1]) - 100.0) < 0.001,
		"标定(2,1)@像素(200,100) → 步长(100,100)，实际 %s" % str(cs2["step"]))
	_check(float(editor._coord_spins["step_0"].value) == 100.0, "步长 SpinBox 同步更新")
	_check(editor._current_map_node().coord_overlay.calib_points.size() == 1, "标定点进入 overlay 绘制")
	# 轴分量游戏坐标为 0：该轴步长不变
	editor._add_calibration_point(Vector2(300.0, 100.0), Vector2(3.0, 0.0))
	var cs3: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs3["step"][0]) - 100.0) < 0.001 and absf(float(cs3["step"][1]) - 100.0) < 0.001,
		"Y 轴游戏坐标为 0 时 Y 步长保持不变")
	# 新标定点覆盖
	editor._add_calibration_point(Vector2(400.0, 300.0), Vector2(4.0, 3.0))
	var cs4: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs4["step"][0]) - 100.0) < 0.001 and absf(float(cs4["step"][1]) - 100.0) < 0.001,
		"标定(4,3)@像素(400,300) → 步长仍(100,100)")
	# 删除最新点 → 回退上一标定；清空 → 步长保持
	editor._on_del_calibration_point(2)
	var cs5: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs5["step"][0]) - 100.0) < 0.001, "删除最新标定点后回退到上一标定")
	_check(editor._current_map_node().coord_overlay.calib_points.size() == 2, "overlay 标定点同步删除")
	editor._on_del_calibration_point(0)
	editor._on_del_calibration_point(0)
	var cs6: Dictionary = editor._current_map_data()["coordinate_system"]
	_check((cs6.get("calibration_points", []) as Array).is_empty(), "标定点已清空")
	_check(absf(float(cs6["step"][0]) - 100.0) < 0.001, "清空后步长保持最后一次标定值")

	# 7. 轴方向：Y 反向（Y 轴向上，适配游戏世界坐标）
	editor._on_axis_toggled(true, "y")
	var cs7: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(int(cs7["axis"]["y"]) == -1 and int(cs7["axis"]["x"]) == 1, "Y 轴已反向，X 轴不变")
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 50.0)))
	var st7: Label = editor._status_label
	_check(st7.text.contains("1.5") and st7.text.contains("-0.5"),
		"Y 反向后读数(1.5, -0.5)（像素 y=50 在原点下方 → 游戏坐标为负），实际: %s" % st7.text)
	# Y 反向下标定：原点下方的点（像素 y+）游戏 y 为负 → 步长仍应为正
	editor._add_calibration_point(Vector2(200.0, 200.0), Vector2(2.0, -2.0))
	var cs8: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs8["step"][0]) - 100.0) < 0.001 and absf(float(cs8["step"][1]) - 100.0) < 0.001,
		"Y 反向下标定(2,-2)@像素(200,200) → 步长(100,100)")
	# 恢复默认方向
	editor._on_axis_toggled(false, "y")
	_check(int(editor._current_map_data()["coordinate_system"]["axis"]["y"]) == 1, "Y 轴恢复默认向下")

	# 8. XY 互换：游戏 X 沿屏幕纵向、游戏 Y 沿屏幕横向
	editor._on_axis_swap_toggled(true)
	var cs9: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(editor._axis_swapped(cs9), "XY 互换已开启")
	editor._update_coord_readout(editor._current_map_node().to_global(Vector2(150.0, 50.0)))
	var st9: Label = editor._status_label
	_check(st9.text.contains("0.5") and st9.text.contains("1.5"),
		"互换后读数(0.5, 1.5)（X 取纵向分量 50/100，Y 取横向分量 150/100），实际: %s" % st9.text)
	# 互换下标定：步长 X 由纵向像素差算，步长 Y 由横向像素差算
	editor._add_calibration_point(Vector2(200.0, 300.0), Vector2(2.0, 3.0))
	var cs10: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs10["step"][0]) - 150.0) < 0.001,
		"互换标定(2,3)@像素(200,300) → 步长X=300/2=150")
	_check(absf(float(cs10["step"][1]) - 200.0 / 3.0) < 0.001,
		"互换标定 → 步长Y=200/3≈66.7")
	# 关闭互换
	editor._on_axis_swap_toggled(false)
	_check(not editor._axis_swapped(editor._current_map_data()["coordinate_system"]), "XY 互换已关闭")
	editor._on_del_calibration_point(0)

	# 9. M3：多地图 —— 新建/聚焦/重命名/变换
	var map1_id: String = editor.current_map_id
	editor._on_add_map()
	await get_tree().process_frame
	var dim1: Dictionary = editor._current_dim_data()
	_check((dim1["maps"] as Array).size() == 2, "新建地图后维度含 2 张地图")
	_check(editor.current_map_id != map1_id and editor.current_map_id != "", "新建地图自动聚焦")
	_check(editor._current_map_node().z_index == editor.FOCUSED_Z, "聚焦地图 z_index 置顶")
	var map2_id: String = editor.current_map_id
	editor._rename_kind = "map"
	editor._rename_input.text = "暗影森林"
	editor._on_rename_confirmed()
	_check(String(editor._current_map_data()["name"]) == "暗影森林", "地图重命名生效")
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
	var expect_world: Vector2 = target_node.to_global(Vector2(300.0, 500.0))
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
	editor._set_preview_mode(true)
	_check(editor.preview_mode == true, "进入预览模式")
	_check(editor._left_panel.visible == false and editor._right_panel.visible == false,
		"预览下编辑面板隐藏")
	_check(editor.selected_node == null, "进入预览清空选中")
	# 点击跳转标记 → 导航到地图 1
	editor._on_preview_click(comp_world)
	await get_tree().process_frame
	_check(editor.current_map_id == map1_id, "预览点击跳转标记 → 切换到目标地图")
	# 点击空白处 → 仅授权平移，不切图
	editor._on_preview_click(Vector2(-99999.0, -99999.0))
	_check(editor.current_map_id == map1_id, "预览点击空白不切图")
	editor._set_preview_mode(false)
	_check(editor.preview_mode == false and editor._left_panel.visible == true,
		"退出预览恢复编辑面板")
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
	_check(editor._left_panel != null and editor._left_panel.visible == true,
		"重建后编辑面板恢复可见")
	_check(editor._status_label.text != "", "重建后状态栏就位")
	editor._apply_font_scale(1.0)
	await get_tree().process_frame
	_check(editor._ui_theme.default_font_size == 16, "恢复默认缩放 1.0")

	# 16. 悬停放大 + 注释卡片
	editor.hover_pick_enabled = false  # 关闭自动悬停，手动驱动
	editor._select_by_id(comp2_id)
	var hover_comp: ComponentNode = editor.selected_node
	editor._hovered_comp = hover_comp
	editor._tip_add_text(hover_comp.comp_data)
	editor._tip_add_separator(hover_comp.comp_data)
	var tip16: Dictionary = hover_comp.comp_data["tooltip"]
	_check((tip16["texts"] as Array).size() == 1 and (tip16["separators"] as Array).size() == 1,
		"悬停注释数据创建（文本+分隔线）")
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
		"悬停显示注释卡片（1 文本 + 1 分隔线）")
	editor._hovered_comp = null
	editor._rebuild_tip_card()
	_check(not editor._tip_card.visible, "移开后隐藏注释卡片")
	editor.hover_pick_enabled = true

	# 17. 坐标手柄拖拽 + 标定点修改 + 按钮迁移 + 网格透明
	_check(editor.tool_buttons.size() == 6, "标定按钮已移出工具组（6 个工具按钮）")
	_check(editor._calib_btn != null and editor._calib_btn.is_inside_tree(), "添加标定点按钮在坐标系统区")
	editor._on_coord_enabled(true)
	_check(editor._current_map_node().coord_overlay.show_grid == false, "网格默认不绘制（地图无半透明蒙层）")
	# 原点拖拽（走真实事件路径 _on_canvas_motion，回归防护：曾漏接运动分支导致拖不动）
	editor._set_tool(editor.Tool.SELECT)
	editor._coord_drag_start(0)
	editor._on_canvas_motion(editor._current_map_node().to_global(Vector2(123.0, 45.0)))
	editor._coord_drag_end()
	var cs_o: Dictionary = editor._current_map_data()["coordinate_system"]
	_check(absf(float(cs_o["origin"][0]) - 123.0) < 0.001 and absf(float(cs_o["origin"][1]) - 45.0) < 0.001,
		"原点拖拽写入数据")
	_check(absf(float(editor._coord_spins["origin_0"].value) - 123.0) < 0.001, "原点 SpinBox 同步更新")
	# 标定点拖拽 → 步长实时重算（同样走真实事件路径）
	editor._add_calibration_point(Vector2(200.0, 100.0), Vector2(2.0, 1.0))
	editor._coord_drag_start(1)
	editor._on_canvas_motion(editor._current_map_node().to_global(Vector2(400.0, 100.0)))
	editor._coord_drag_end()
	var cs_c: Dictionary = editor._current_map_data()["coordinate_system"]
	var cpix: Array = (cs_c["calibration_points"][0] as Dictionary)["pixel"]
	_check(absf(float(cpix[0]) - 400.0) < 0.001, "标定点拖拽更新像素位置")
	_check(absf(float(cs_c["step"][0]) - 138.5) < 0.001 and absf(float(cs_c["step"][1]) - 55.0) < 0.001,
		"拖拽后步长按新原点重算 (400-123)/2=138.5, (100-45)/1=55")
	# 标定点修改：地图像素 + 游戏坐标双改，改完重算步长
	editor._on_calib_edit(0)
	_check(editor._calib_edit_index == 0, "进入标定编辑模式")
	editor._calib_px.set_value_no_signal(300.0)
	editor._calib_py.set_value_no_signal(100.0)
	editor._calib_gx.set_value_no_signal(4.0)
	editor._calib_gy.set_value_no_signal(1.0)
	editor._on_calib_confirmed()
	var cpix2: Array = (cs_c["calibration_points"][0] as Dictionary)["pixel"]
	var cgame: Array = (cs_c["calibration_points"][0] as Dictionary)["game"]
	_check(absf(float(cpix2[0]) - 300.0) < 0.001 and absf(float(cpix2[1]) - 100.0) < 0.001,
		"标定点地图像素已修改")
	_check(absf(float(cgame[0]) - 4.0) < 0.001 and absf(float(cgame[1]) - 1.0) < 0.001, "标定点游戏坐标已修改")
	_check(absf(float(cs_c["step"][0]) - 44.25) < 0.001 and absf(float(cs_c["step"][1]) - 55.0) < 0.001,
		"改坐标后步长重算 (300-123)/4=44.25, (100-45)/1=55")

	# 清理
	store.delete_project(pid)
	if failures == 0:
		print("INTEGRATION RESULT: ALL PASS")
		get_tree().quit(0)
	else:
		print("INTEGRATION RESULT: %d FAILURES" % failures)
		get_tree().quit(1)
