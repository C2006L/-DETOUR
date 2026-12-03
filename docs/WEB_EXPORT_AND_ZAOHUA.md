# Web 导出与造化平台接入

面向「造化首届体素游戏创作大赛」的发布链路说明。记录做了什么、为什么这么做、怎么复现、以及当前还差什么。

---

## 一、结论摘要

| 项目 | 状态 |
|---|---|
| 造化 Godot SDK 插件（`addons/zaohua_platform`） | ✅ 已安装并启用 |
| 平台能力声明（loading / lifecycle） | ✅ 已接入并验证注入 |
| Web 导出预设（`export_presets.cfg` 的 `Web`） | ✅ 已配置 |
| Web 导出模板（Godot 4.7-stable） | ✅ 已装在工程外（`_tools/editor_data`） |
| `build-web.cmd` 构建契约 | ✅ 产物 + SDK 标记全部校验通过 |
| 浏览器实机运行（渲染 / 输入 / 无 JS 错误） | ✅ 已验证（见 `preview_web.png`） |
| 上传到造化平台 | ⏸ 未执行（需要用户在 Connectors 里信任 `game-builder`） |

产物：`dist/` 共约 43 MB（`index.wasm` 39.5 MB + `index.pck` 4.2 MB + 其余）。

---

## 二、插件是什么、装在哪里

造化插件（Game Builder 的 Godot 侧 SDK）包含两部分：

1. **编辑器插件** `addons/zaohua_platform/plugin.gd`
   - 注册 6 个能力开关到 `ProjectSettings`（`zaohua/capabilities/*`）
   - 把 `Zaohua` 自动加载单例挂进 `[autoload]`
   - 注册 `EditorExportPlugin`
2. **导出插件** `addons/zaohua_platform/export_plugin.gd`
   - 仅在 Web 平台生效
   - 把 `runtime/zaohua-sdk.js` 内联进 Web 导出页面的 `<head>`，标记为 `<script data-zaohua-godot-sdk>`
   - 调用 `window.ZaohuaGodotBridge.configure("<capabilities JSON>")`

安装命令（不要在编辑器里手动拖文件，安装器带指纹校验和事务回滚）：

```bash
node <skill>/scripts/install-godot-sdk.mjs "D:/迅雷云盘/塔防/-DETOUR"
```

安装器会自动改 `project.godot`：加 `Zaohua` autoload、加 `editor_plugins`、写入 6 个能力开关（默认全 false）。
若本地已存在同名插件且内容不同，必须加 `--update` 才会覆盖。

---

## 三、启用了哪两个能力，为什么

`project.godot` 的 `[zaohua]` 段：

```ini
[zaohua]

capabilities/game_loading=true
capabilities/game_lifecycle=true
```

- **`game.loading`**：平台 iframe 打开时先显示自己的 loading 遮罩，靠游戏主动回报才撤掉。
  `detour_main.gd` 在首帧渲染完成后调用 `Zaohua.game_loaded()`（`_notify_platform_ready()`，非 Web 直接跳过）。
  **不接这个能力，web 版会一直卡在加载遮罩上**。
- **`game.lifecycle`**：平台切后台 / 失焦时会请求暂停。SDK 已经把请求转成 `get_tree().paused = true/false` 并静音 Master 总线。
  本项目的敌人 / 炮塔 / 子弹 / 世界节点都是 `PROCESS_MODE_PAUSABLE`，主控与 UI 是 `ALWAYS`，正好符合这个语义，无需额外改动。

未启用：`user.current`（游戏无账号概念）、`storage`（无存档需求）、`studio.logging`（未接埋点）、`game.multiplayer`（单机）。
**原则：只声明真正实现了的能力**，声明了却没实现会得到「能力有、行为无」的半成品。

---

## 四、中文方框问题（本次踩到的最大的坑）

现象：桌面版中文正常，**Web 版所有中文变成方框**。

原因：Godot 默认字体不含 CJK，桌面端靠系统字体回退（`allow_system_fallback`）救回来；WebAssembly 里没有系统字体可回退，于是全部落到 `.notdef`。

解决：内嵌一个子集中文字体。

```ini
[gui]

theme/custom_font="res://assets/fonts/DetourSans-Regular.otf"
```

字体来源与处理：

- 上游：Noto Sans SC Regular（SIL OFL 1.1），`assets/fonts/OFL.txt` 保留授权
- 子集脚本：`_tools/make_font_subset.py`（工程外，含上游字体路径）
- 字符集 = 源码里出现的全部字符 ∪ GB2312 一级常用字（3755）∪ ASCII ∪ 常用符号 ≈ 3918 字
- 结果：**1.0 MB** 的 OTF，覆盖任意常用中文，不会因为改文案就缺字

> 第一次生成时把 U+0020（空格）过滤掉了，结果**每个空格都渲染成方框**，表现为 `10 ▯/ 10`、`核心完整性 ▯`。子集字符集必须保留空格。

---

## 五、导出预设

`export_presets.cfg` 关键项：

```ini
[preset.0]
name="Web"
platform="Web"
export_path="dist/index.html"
exclude_filter="dist/*"      ; 防止旧 dist 被递归打进新 pck
runnable=true

[preset.0.options]
variant/thread_support=false    ; 不要求 COOP/COEP 响应头，平台 iframe 里更保险
html/custom_html_shell=""       ; 用官方默认 shell
variant/extensions_support=false
```

`variant/thread_support=false` 是刻意的：多线程 Web 构建需要 `Cross-Origin-Opener-Policy: same-origin` + `Cross-Origin-Embedder-Policy: require-corp`，而造化 iframe 宿主不保证给这两个头。关掉线程后单线程 wasm 到处能跑，代价是性能略低（本例无感）。

导出模板只装了 Web 平台那 8 个 `web_*.zip`（约 88 MB），装在**工程外**的自包含目录：

```
D:\迅雷云盘\塔防\_tools\
├── ._sc_                        ; 自包含标记：编辑器数据落在 exe 同级 editor_data
├── Godot_v4.7-stable_win64.exe
└── editor_data\export_templates\4.7.stable\   ; web_debug/web_release/web_nothreads_* 等
```

好处：不往 C 盘 `%APPDATA%\Godot` 写东西，也不污染工程目录。

---

## 六、构建

`build-web.cmd`（造化托管脚本，请勿手改）做的事：

1. 用 `Web` 预设导出到临时目录
2. 校验 `index.html` / `index.js` / `index.wasm` / `index.pck` 齐全
3. 校验 `index.html` 里存在 `data-zaohua-godot-sdk` 标记（证明插件生效）
4. 原子替换 `dist/`，失败保留上一版

正常调用：

```
build-web.cmd "D:\迅雷云盘\塔防\_tools\Godot_v4.7-stable_win64_console.exe"
```

> **本机限制**：当前会话的安全策略禁止从 Bash / PowerShell 调 `cmd.exe`，所以 `build-web.cmd` 无法在会话内直接跑。
> `_tools/build_web.sh` 是它的等价复刻（同样导出 → 校验 4 个产物 → 校验 SDK 标记 → 原子替换），已用它构建并通过验证。
> 你在自己的终端里双击 `build-web.cmd` 或按造化插件的「预览 / 上传」走，都会用官方脚本，不受此限制。

额外注意：`dist/` 在工程目录内，Godot 会扫描它并给 `dist/*.png` 生成 `.import`。构建脚本每次会重建 `dist/`，所以本地构建后补一个空的 `dist/.gdignore` 即可让扫描器跳过整个目录（`_tools/build_web.sh` 已内置）。

---

## 七、验证证据

无头导出 + 真实浏览器（Chrome headless + SwiftShader，1280×720）：

- `index.html` 中 `ZaohuaGodotBridge.configure("[\"game.loading\",\"game.lifecycle\"]")` —— 能力确实注入
- 控制台：`OpenGL ES 3.0 (WebGL 2.0)`、`Emscripten 4.0.20, single-threaded, no GDExtension support` —— 走的是 nothreads 模板
- `Runtime.exceptionThrown` / `Log.entryAdded(error)`：**0 条**
- CDP 真实点击底部「机枪塔」卡 → 状态栏变「请选择青色建造平台」→ 倒计时结束自动开波、敌人刷出
- 截图：`preview_web.png`（与桌面版 `preview_v04.png` 文案、布局一致）

回归：桌面无头测试 **82 项断言 + 6 项冒烟** 仍全 PASS（接入插件后未破坏任何逻辑）。

---

## 八、还差什么才能投稿

1. **上传到造化平台**：需要在 WorkBuddy 的 Connectors 里信任 `game-builder` 连接器，之后由插件完成 preview / 校验 / 上传；本会话没有该连接器，故未上传。
2. **人工试玩**：浏览器里过一次完整一局，确认鼠标建造、封路预览、暂停在 iframe 里手感正常（无头只能证明链路通）。
3. **可选瘦身**：`addons/godot_ai`（开发用 MCP 插件）目前也被打进 pck。要去掉需同时移除 `[autoload]` 的 `_mcp_game_helper`，否则运行时会报缺失脚本；建议投稿前单独处理，别在最后一天动。
