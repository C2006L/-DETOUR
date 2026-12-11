# DETOUR V1.0 源项目封版报告

封版验收日期为 2026-12-12，源项目冻结标签为 `detour-v1.0-source-freeze`。Phase 3 平衡基线 `415da43f4a474bda0e86844a7fefeb74455cebdb` 由 `detour-phase3-accepted` 保留。本轮在 `finalization` 独立工作树完成，原迭代工作树的 Git 状态、暂存和未暂存差异均经前后核对。

## 最终修复

- 自建墙悬停提示和确认面板统一显示「拆除返还10金币」，确认后提示实际到账。三处文案和金币入账使用同一配置值。
- 失败详情显示「失败波次」，胜利详情继续显示「完成波次」。分母使用所在模式的总波数。
- 修正玩法指南敌人属性表与 Phase 3 七张逐波账本的 Markdown 分隔行。游戏配置、图表图片、敌人属性、波次和经济记录均沿用验收基线。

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

封版修改后在 Godot 4.7.2 执行 `& .\tests\run_tests.ps1 -GodotExe $godotExe`，统一入口 **12 套通过，退出码为 0**。

| 测试套件 | 结果 |
| --- | --- |
| 基础、边界、地形及战斗 | 195 项通过 |
| 守护者材质 | 通过 |
| 守护者整合 | 30 项通过 |
| 守护者性能 | 通过 |
| 主菜单与三模式 | 29 项通过 |
| 音频 | 92 项通过 |
| 触控 | 37 项通过 |
| 强化卡与金币消耗 | 98 项通过 |
| 地形赏金 | 18 项通过，包括拆墙提示和入账 |
| Phase 1 玩法回归 | 48 项通过 |
| 完整对局冒烟 | 6 项通过，包括胜败详情和重开 |
| 三种战术布局 | 3 种均通关 16 波 |

## 1280×720 实际窗口

环境为 Windows、Godot 4.7.2、OpenGL 3.3 Compatibility、Intel Iris Xe。封版修改后从 `project.godot` 正常启动到主菜单。三场完整对局从实际初始资源及空塔位开始，验证脚本通过游戏入口开波、购塔、升级、选卡和读取结算。封版对局的 40 条逐波账本及三场结算与上轮窗口日志逐项一致。下表保留完整对局截图。

| 模式 | 实际波次 | 生成／击毁／漏怪 | 终局核心 | 剩余金币 | 胜利画面 |
| --- | ---: | ---: | ---: | ---: | --- |
| 标准防线 | 16/16 | 361／361／0 | 10/10 | 437 | [标准结算](screenshots/final_release/standard_victory.png) |
| 高压围攻 | 16/16 | 434／433／1 | 7/8 | 642 | [高压结算](screenshots/final_release/siege_victory.png) |
| 速战演练 | 8/8 | 121／121／0 | 10/10 | 560 | [演练结算](screenshots/final_release/drill_victory.png) |

封版实窗专项 **32 项通过、0 失败**。测试在真实窗口注入键鼠事件，并以触控指针驱动拆墙悬停。地图点击建墙将标准模式金币从 300 降至 270，悬停与面板均显示返还 10 金币，点击确认后墙体移除、金币升至 280。三种模式各跑一场无塔自然失守，标准、高压、演练分别显示「失败波次 2 / 16」「失败波次 1 / 16」「失败波次 2 / 8」。结算按钮可返回主菜单，高压重开后资源、实体和速度回到初始状态。胜利文案专项用测试塔阵从各模式的最后一波开始，实际击退当波敌人后，分别显示「完成波次 16 / 16」「完成波次 16 / 16」「完成波次 8 / 8」。

[拆墙悬停和面板](screenshots/source_freeze/wall_refund_preview.png) · [返还到账](screenshots/source_freeze/wall_refund_result.png) · [高压失败结算](screenshots/source_freeze/siege_defeat.png) · [高压胜利文案专项](screenshots/source_freeze/siege_victory_label.png)

上一轮实窗专项 22 项通过，覆盖核心受伤、重炮锁定与发射、暂停时冻结炮弹与敌人和出兵计时、恢复后炮弹继续飞行。 [高压核心受伤](screenshots/final_release/siege_core_hit.png) · [实战炮弹暂停](screenshots/final_release/cannon_pause.png)

## 运行与发布边界

- 可在 Godot 4.7.2 导入 `project.godot`，完成资源导入后按 **F5** 运行。统一回归可用 `& .\tests\run_tests.ps1 -GodotExe $godotExe` 重跑。
- 可用 `& $godotExe --resolution 1280x720 --fixed-fps 60 --path . --script res://tests/economy_playtest.gd -- --mode=standard --policy=normal` 重跑标准窗口战斗。将 `standard` 换成 `siege` 或 `drill` 可验收其他模式。
- V1.0 具备源项目交付条件，交付范围为 Godot 源工程、验收记录和文档。仓库现有 Web 预设输出到 `dist/index.html`，`build-web.cmd` 调用 Godot 导出并校验造化 SDK 注入。Windows 独立包和 Web 发行构建待单独验收。 [最终已知问题](FINAL_KNOWN_ISSUES.md)
- 本机封版原始记录位于 `D:/GroupNewGame/_detour_v1_source_freeze`，包括三种模式完整对局、启动、交互日志和窗口验收脚本。统一入口的详细结果保存在工程 `tests/last_run.log`。上一轮实窗记录保留在 `D:/GroupNewGame/_detour_release_validation`。

源项目进入维护冻结状态。
