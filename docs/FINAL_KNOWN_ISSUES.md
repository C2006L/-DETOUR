# DETOUR 最终已知问题

源项目冻结标签为 `detour-v1.0-source-freeze`。封版窗口使用 Windows、Godot 4.7.2、GL Compatibility、1280×720。

## 源项目已知问题

- 基础无头套件 195 项通过。Godot 退出时仍报告 7 个 ObjectDB 实例和 3 份既有 GDScript 测试资源未释放，统一入口退出码为 0。早前诊断将资源定位到测试夹具。

## 发行平台待验收

- Windows 独立发行包待导出和验收，仓库目前缺独立 Windows 导出预设。已有 Web 导出预设，Chrome、Edge 和实体触屏的发行验收待对应构建。
- 封版实窗覆盖 1280×720、Intel Iris Xe 和相应 OpenGL 驱动。拆墙悬停以注入触控指针驱动，物理鼠标移动未单独测试。其他显卡、窗口尺寸及人工听感未纳入本次实窗验收，音量切换和音频链路已有自动覆盖。
- 三场完整窗口对局按相同购塔优先序执行。Phase 3 对照另验证了选卡及晚期停投的差异，实际玩家的布局和操作会影响难度与终局收益。

[最终发布验收报告](FINAL_RELEASE_REPORT.md) · [最终玩法指南](FINAL_GAMEPLAY_GUIDE.md)
