# 设置页截图（深色模式）

- `settings-before.png`：M9 重构前的设置页（TabView 平铺、标签重复与居中对齐错乱）
- `settings-after-general.png` / `-downloads` / `-limits` / `-schedule` / `-engine`：
  M9/M9.1 重构后（侧栏分类 + 分组表单，macOS HIG）

截图方式：`screencapture -l<windowId>` 单窗口截取（系统外观 = 深色）。
重构后各页可通过 `open build/MagnetMac.app --args --open-settings=<pane>` 复现。
