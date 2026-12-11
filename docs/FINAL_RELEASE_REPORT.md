# DETOUR 最终验收与发布准备

验收日期为 2026-12-12。游戏基线 `415da43f4a474bda0e86844a7fefeb74455cebdb` 由本地标签 `detour-phase3-accepted` 保留。本轮在 `finalization` 独立工作树提交文档与验收图片。原迭代工作树的暂存和未暂存差异已分别核对。

## 最终功能

- 一张 3D 体素工厂地图，12 个炮塔平台，北、中、南三条路线。支持拆废墟、建墙、拆自建墙、动态改道与全局和场上敌人通行预览。
- 三种炮塔，至多三级。支持建造、升级、出售、锁定索敌、重炮 XZ 溅射和电磁减速。高地和强化后的有效射程同步到建造预览与覆盖显示。
- 五种敌人及 16 波战役。标准防线和高压围攻各 16 波，速战演练使用前 8 波。高压有独立的核心上限、开局节奏和后期出兵。
- 七张波间强化卡，可选一张或跳过。金币来自击杀、固定清波、提前开波和地形回收。现行债券立即提供 80 金，随后两波击杀赏金降低 20%。
- 波次推进、暂停、1×／2×、胜败、重开、返回菜单、按模式记录最佳波次。保留 Hazard Bot、音乐与音效设置、键鼠和既有触屏操作。

完整数值、敌人数、波次奖励、开局资源及操作见 [最终玩法指南](FINAL_GAMEPLAY_GUIDE.md)。

## Phase 3 报告复核

对照 `final-siege-normal.log` 和 `final-siege-hold_late.log`，正常投入的第 12–16 波末核心均为 7/8。暂停投入的第 12–15 波末均为 7/8，第 16 波两只敌人抵达核心后变为 3/8。表格改用两列独立列出核心值，正文明确失血发生的波次。根据同一批日志重绘曲线，将右下标题改为「高压后期敌人推进进度」。逐像素比对的差异仅在该标题区域。

[已核对的经济对照表](PHASE_3_ECONOMY_COMPARISON.md) · [最终曲线](screenshots/finalization_p3/balance_curves.png)

## 自动回归

在 Godot 4.7.2 执行 `tests/run_tests.ps1`，统一入口 **12 套通过，退出码为 0**。

| 范围 | 结果 |
| --- | --- |
| 基础、边界、地形、索敌及战斗逻辑 | 195 项通过 |
| 守护者材质、整合及性能 | 材质、性能通过，整合 30 项通过 |
| 菜单与三模式、音频、触控 | 分别 29、92、37 项通过 |
| 强化卡与地形赏金 | 分别 98、16 项通过 |
| Phase 1 与 HUD、墙体预览 | 48 项通过 |
| 胜败和重开、三种路线布局 | 6 项胜败与重开通过，3 种布局均通关 16 波 |

## 1280×720 实际窗口

环境为 Windows、Godot 4.7.2、OpenGL 3.3 Compatibility、Intel Iris Xe。三场从实际初始资源及空塔位开始，验证脚本通过游戏入口开波、购塔、升级、选卡和读取结算。测试包含真实渲染，三场共 40 波的金币、核心、塔级、出兵与结算逐波核对，均与 Phase 3 正常策略的无头基线一致。Godot 正常项目入口也单独启动通过。

| 模式 | 实际波次 | 生成／击毁／漏怪 | 终局核心 | 剩余金币 | 胜利画面 |
| --- | ---: | ---: | ---: | ---: | --- |
| 标准防线 | 16/16 | 361／361／0 | 10/10 | 437 | [标准结算](screenshots/final_release/standard_victory.png) |
| 高压围攻 | 16/16 | 434／433／1 | 7/8 | 642 | [高压结算](screenshots/final_release/siege_victory.png) |
| 速战演练 | 8/8 | 121／121／0 | 10/10 | 560 | [演练结算](screenshots/final_release/drill_victory.png) |

专项窗口验收 **22 项通过、0 失败**。通过菜单热键进入高压、正常无塔失守、点击结算按钮返回菜单和重开、通过建造热键与平台点击购入重炮、炮塔取得有效目标并发射追踪炮弹。实际按空格时，飞行中的炮弹、敌人和出兵计时同时冻结，恢复后炮弹继续飞行。核心受伤与 HUD 在完成绘制的同一帧核验。

[高压核心受伤](screenshots/final_release/siege_core_hit.png) · [失败结算](screenshots/final_release/siege_defeat.png) · [实战炮弹暂停](screenshots/final_release/cannon_pause.png)

## 运行与发布边界

- 可在 Godot 4.7.2 导入 `project.godot`，完成资源导入后按 **F5** 运行。统一回归可用 `& .\tests\run_tests.ps1 -GodotExe $godotExe` 重跑。
- 可用 `& $godotExe --resolution 1280x720 --fixed-fps 60 --path . --script res://tests/economy_playtest.gd -- --mode=standard --policy=normal` 重跑标准窗口战斗。将 `standard` 换成 `siege` 或 `drill` 可验收其他模式。
- 仓库现有 Web 预设输出到 `dist/index.html`，`build-web.cmd` 调用 Godot 导出并校验造化 SDK 注入。发行包状态和验收边界见 [最终已知问题](FINAL_KNOWN_ISSUES.md)。本次交付为已验收的源项目与发布文档。
- 本机原始记录位于 `D:/GroupNewGame/_detour_release_validation`，包含三模式窗口日志、交互日志、统一回归日志和窗口验收脚本。统一入口的 Godot 详细结果保存在工程 `tests/last_run.log`。

完成本轮验收，等待人工最终确认。
