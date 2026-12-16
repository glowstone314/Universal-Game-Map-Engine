extends Node

## UI 截图演示：自动布置演示项目 → 编辑模式 → 预览 → 图例组件列表
## 由外部截屏脚本配合使用（PowerShell 定时截屏），40 秒后自退

func _ready() -> void:
	await get_tree().process_frame
	var store: Node = get_node("/root/Store")
	var pid: String = store.create_project("截图演示")
	store.current_project_id = pid
	var editor: Node2D = (load("res://scenes/editor.tscn") as PackedScene).instantiate()
	add_child(editor)
	await get_tree().process_frame
	await get_tree().process_frame
	# 重置面板宽度（编辑器设置跨运行持久化，此前测试可能残留拖宽值）
	editor._panel_left_width = 230.0
	editor._panel_right_width = 300.0
	editor._left_panel.offset_right = 230.0
	editor._right_panel.offset_left = -300.0
	editor._layout_bottom_panel()

	# ---- 生成演示资产：地图底图 + 两枚图标 ----
	var map_img := Image.create(900, 640, false, Image.FORMAT_RGBA8)
	map_img.fill(Color(0.24, 0.32, 0.26))
	for x in range(0, 900, 60):
		for y in range(640):
			map_img.set_pixel(x, y, Color(0.32, 0.42, 0.34))
	var map_path: String = ProjectSettings.globalize_path("user://shot_map.png")
	map_img.save_png(map_path)
	var icon_a := Image.create(24, 24, false, Image.FORMAT_RGBA8)
	icon_a.fill(Color(0.95, 0.35, 0.2))
	var src_a: String = ProjectSettings.globalize_path("user://shot_icon_a.png")
	icon_a.save_png(src_a)
	var icon_b := Image.create(24, 24, false, Image.FORMAT_RGBA8)
	icon_b.fill(Color(0.25, 0.55, 0.95))
	var src_b: String = ProjectSettings.globalize_path("user://shot_icon_b.png")
	icon_b.save_png(src_b)

	# ---- 地图底图 + 组件 ----
	editor._current_map_data()["reference_images"] = []
	editor._file_purpose = "ref_add"
	editor._on_file_selected(map_path)
	editor._place_component_from_pending(Vector2(200.0, 180.0))
	var comp_a1: Dictionary = editor.selected_node.comp_data
	editor._add_text()
	editor._on_text_submitted("补给站", comp_a1["texts"], 0)
	editor._file_purpose = "icon_add"
	editor._on_file_selected(src_a)
	editor._place_component_from_pending(Vector2(520.0, 260.0))
	editor._file_purpose = "icon_add"
	editor._on_file_selected(src_a)
	editor._place_component_from_pending(Vector2(700.0, 150.0))
	editor._file_purpose = "icon_add"
	editor._on_file_selected(src_b)
	editor._place_component_from_pending(Vector2(400.0, 420.0))
	var comp_c: Dictionary = editor.selected_node.comp_data
	editor._add_text()
	editor._on_text_submitted("瞭望塔", comp_c["texts"], 0)
	editor._file_purpose = "icon_add"
	editor._on_file_selected(src_b)

	# ---- 坐标系统：原点 + 两点标定（步长 100 px/单位）----
	var map_data: Dictionary = editor._current_map_data()
	var cs: Dictionary = map_data["coordinate_system"]
	cs["enabled"] = true
	cs["origin"] = [100.0, 100.0]
	editor._add_calibration_point(Vector2(400.0, 100.0), Vector2(3.0, 0.0))
	editor._add_calibration_point(Vector2(100.0, 300.0), Vector2(0.0, 2.0))
	editor._refresh_all()

	# ---- 底部面板：图文区域 + 图例区域（扫描）----
	editor._on_bottom_add_region("text_image")
	var region_a: Dictionary = editor._bottom_regions_data()[0]
	editor._on_bottom_add_text(region_a)
	editor._on_bottom_text_submitted("地图说明：本区域展示资源点与哨点分布，绿色线路为巡逻路线。", region_a, 0)
	editor._select_bottom_region(String(region_a["id"]))
	editor._file_purpose = "region_img_add"
	editor._on_file_selected(src_b)
	editor._on_bottom_add_region("legend")
	var region_b: Dictionary = editor._bottom_regions_data()[1]
	editor._on_legend_scan(region_b)
	editor._on_legend_desc_submitted("资源点", editor.current_map_id, 0)
	editor._on_legend_desc_submitted("哨点", editor.current_map_id, 1)
	editor._bottom_sel_id = ""
	_rebuild_ui_safe(editor)

	# ---- 诊断：布局与视口 ----
	await get_tree().create_timer(0.5).timeout
	var vp := get_viewport()
	print("DIAG window size=", vp.get_visible_rect().size, " content_scale=", vp.content_scale_factor,
		" stretch=", ProjectSettings.get_setting("display/window/stretch/mode", "(默认)"))
	print("DIAG camera pos=", editor.camera.global_position, " zoom=", editor.camera.zoom)
	var mn: MapNode = editor._current_map_node()
	print("DIAG map pos=", mn.position, " scale=", mn.scale, " bg_size=", mn.bg_size)
	for c in mn.get_children():
		if c is Sprite2D:
			print("DIAG ref sprite pos=", c.position, " scale=", c.scale, " tex=", c.texture.get_size() if c.texture != null else null)
	print("DIAG bottom panel rect=", editor._bottom_panel.get_global_rect(),
		" regions_box=", editor._bottom_regions_box.size)
	# 布置在首帧后进行（_view_initialized 已置位），手动对准内容中心
	editor.camera.global_position = editor._current_map_node().content_center_world()
	# ---- 布置完成 → 截图1（编辑模式）----
	await get_tree().create_timer(1.0).timeout
	_save_viewport("user://shot_edit.png")
	# ---- 切预览 → 截图2 ----
	editor._set_preview_mode(true)
	await get_tree().create_timer(1.5).timeout
	_save_viewport("user://shot_preview.png")
	# ---- 打开图例组件列表 → 截图3 ----
	var items: Array = editor._legend_items_for(region_b)
	if not items.is_empty():
		editor._on_legend_item_clicked(editor.current_map_id, items[0])
	await get_tree().create_timer(1.5).timeout
	_save_viewport("user://shot_list.png")
	await get_tree().create_timer(1.0).timeout
	store.delete_project(pid)
	get_tree().quit(0)


func _save_viewport(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(ProjectSettings.globalize_path(path))
	print("SHOT saved: ", path)


func _rebuild_ui_safe(editor: Node2D) -> void:
	editor._rebuild_bottom_panel()
