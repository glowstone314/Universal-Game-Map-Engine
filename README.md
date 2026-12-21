# 通用游戏地图引擎

任何人、任何游戏都可以使用的通用2D地图引擎

> 用 AI + Godot 4 做的桌面地图编辑器：把游戏世界整理成「维度 → 地图 → 组件/区域」的层级结构，给地图打点、标坐标、配图例，导出成可分享的项目包。

- 版本：**1.0.0-beta.1.0**（beta，功能基本完整，接口与数据格式仍可能调整）
- 引擎：**Godot 4.8**，GDScript（静态类型），渲染器 Mobile

---

## 特性

- **多维度 / 多地图**：一个项目含多个维度，每个维度含多张地图；地图可设位置、旋转、缩放，可叠放、可拖开
- **组件**：图标 + 文本 + 悬浮注释；图标支持缩放/旋转/偏移，注释支持换行、对齐、分隔线
- **区域**：**（尚不完善）** 矩形、多边形、画笔填色三种标注方式，吸管可从底图取色
- **跳转**：组件可绑定跳转目标（维度 + 地图 + 坐标），预览下点击即可导航
- **坐标系统**：坐标轴方向 + 两点标定仿射映射，鼠标处实时显示游戏坐标
- **背景图**：每张地图可添加多张背景图，可设位置/旋转/缩放/透明度
- **底部面板**：图文区域（可添加文本/图片，拖拽排序，可设字号、颜色、缩放）与图例区域（横向/纵向填充、拖拽排序、点击列出同图标组件）
- **图标库 / 模板**：导入的图标自动入库；组件可存为模板复用
- **预览模式**：打开项目默认进入预览（看图 + 跳转导航 + 点击切换地图），点顶栏「编辑」切回
- **撤销 / 重做**：**（尚不完善）** 所有编辑操作可回退
- **导入 / 导出**：`Ctrl+S` 保存；可导出为 `.gmproj` 项目包（含图片资产）分享或迁移

---

## 运行

要求：Godot **4.8**（标准版即可，无需 .NET 版）。

```bash
# 打开编辑器
godot --editor --path .

# 直接运行（进入主菜单）
godot --path .
```

打开后：主菜单 → 新建项目 → 进入编辑器（默认预览模式）→ 点顶栏「编辑」开始编辑。

导出：编辑器里 `项目 → 导出`（已配置 Windows Desktop 预设，其他平台在 Godot 中新增预设即可）。

---

## 操作

| 操作 | 说明 |
|---|---|
| 滚轮 | 缩放（鼠标悬停在面板上时不缩放） |
| 中键拖拽 / 左键拖拽（预览） | 平移 |
| 右键拖拽 | 旋转（按住 Shift 吸附 45°） |
| 左键 | 按当前工具操作；点击地图聚焦该地图 |
| Delete | 删除选中 |
| Ctrl+S | 保存 |
| Esc | 回到选择工具 |

工具栏：选择、放置；坐标标定在坐标系统区单独开启。

---

## 界面

全屏五区面板：

![](example.webp)

- 左、右、底部子面板均可收起；顶部导航栏固定
- 左/右子面板的「占用左下角 / 右下角」开关决定该侧下角归侧面板还是归底部子面板
- 拖边缘可调宽度/高度；底部区域之间拖间隙可调区域宽度
- 界面字体缩放：顶栏「设置」

---

## 项目结构

```
scenes/
  main_menu.tscn        入口：项目列表 / 新建 / 导入 / 删除
  editor.tscn           编辑器主场景
scripts/
  store.gd              Autoload：项目读写、资产导入、设置、导入导出
  editor.gd             编辑器主体（工具、组件/区域/模板、检查器）
  panel_system.gd       五区面板系统（布局/拖拽/收起/占角，独立可复用）
  map_node.gd           地图节点（底图、参考图、组件层、区域层、坐标层）
  component_node.gd     组件节点（图标/文本/注释/悬停）
  region_layer.gd       区域绘制与命中
  coord_overlay.gd      坐标系统手柄与读数
  camera_controller.gd  相机（缩放/平移/旋转）
  file_picker.gd        文件选择
  geo.gd                几何工具
  main_menu.gd          主菜单
  pinyin_db.gd          拼音数据
data/                   拼音词表
tests/                  自动化测试（见下）
addons/godot_ai/        第三方插件（开发期 AI 辅助，非运行必需）
```

---

## 数据存储

- 项目：`user://projects/<project_id>/`（`project.json` + `assets/` 图片资产）
- 编辑器设置：`user://editor_settings.json`（面板宽度/高度/收起状态、界面缩放等）
- 项目包：`.gmproj`（zip，内含 `project.json` + `assets/`），导入时生成新项目 id

Godot 的 `user://` 目录位置：Windows `%APPDATA%\Godot\app_userdata\通用游戏地图引擎\`，Linux `~/.local/share/godot/app_userdata/...`，macOS `~/Library/Application Support/Godot/app_userdata/...`。

---

## 测试

```bash
# 全量集成测试（编辑器行为 + 面板 + 导出导入等）
godot --headless --path . res://tests/editor_integration.tscn

# 数据层冒烟（存储、资产、导入导出）
godot --headless --path . -s tests/store_smoke.gd
```

判定标准：分别输出 `INTEGRATION RESULT: ALL PASS` 与 `SMOKE RESULT: ALL PASS` 即通过。

---

## 开源相关

- **许可证**： [LGPL-3.0](license)
- **第三方插件**：`addons/godot_ai/` 是开发期的 AI/MCP 辅助插件（自带 LICENSE），**不是运行必需**——不需要可直接删除该目录并在 `项目设置 → 插件` 中关闭。
- **导出预设**：`export_presets.cfg` 目前只配了 Windows Desktop。
- **精简构建**：`export.gdbuild` 是引擎编译配置（build profile），用于编译裁剪掉 3D / XR / 音频等未用模块的自定义导出模板（官方模板 99.7MB → 精简后约 55MB）。它只在**编译模板时**生效（`scons target=template_release build_profile=export.gdbuild`），导出本身不会自动应用。

## 已知限制（beta）

- 仅桌面端，未做触屏适配
- 预览模式是「看图 + 导航」，不承载玩法逻辑
- 数据格式版本 `FORMAT_VERSION = 1`，后续升级可能需要迁移脚本
