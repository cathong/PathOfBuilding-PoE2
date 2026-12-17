# PoE2 简体中文 Windows x64 便携版

将 ZIP 完整解压到可写目录，双击 `Path of Building-PoE2.exe`。左下角可以切换简体中文和英文，选择保存在 `User/Settings.xml`。界面翻译、中文搜索和存档兼容性沿用 [Mac 中文版](../macos-localization/README.md) 的实现。部分词条保留英文。Windows 的文字输入使用随包 GLFW 的字符回调，也可以粘贴 UTF-8 中文。

构筑默认在解压目录的 `POB/1.0/`。打包时依据 `src/GameVersions.lua` 中最新的天赋树版本确定目录名。手动指定的保存路径优先。使用私人存档库时，请在设置中选择源码仓库以外的版本目录。程序关闭了原版自动更新。升级前备份构筑，新包解压到单独目录。请勿公开分享使用后的 `User` 文件夹，其中可能包含账号授权信息。

## 从工作区重建

在仓库根目录使用 Python 3.9 或更高版本和 Git。Windows 程序、DLL 和字体来自仓库的 `runtime`，词库和中文字形图集默认取本机已安装的 PoE2 中文版资源目录。可以传入 `--terms` 和 `--cjk` 分别指定词库及授权文件目录和含 `glyphs.lua`、`atlas-*.png` 的目录。

```sh
python3 -B windows-localization/package.py --output ./PoB2-Windows-x64.zip
```

脚本读取已跟踪的代码及本分支的汉化模块，保留工作区改动。脚本只在 ZIP 副本中适配用户目录和构筑路径，不改动源码。请使用新的输出文件名。本包仅供个人使用，游戏数据及词库的许可与来源记录随包保留。

## 离线验证

在装有兼容 LuaJIT 与 lua-utf8 的机器上设置好 `LUA_CPATH`，仅对自己构建的 ZIP 执行。可用 `--luajit` 指定解释器的绝对路径。

```sh
python3 -B windows-localization/verify.py ./PoB2-Windows-x64.zip
```

脚本解压到临时目录，核对 x64 程序、DLL、目录及个人文件隔离，再用上游无窗口接口验证中文编辑、九个视图、计算和导出一致性、存档重载及语言设置持久化。它不会运行 Windows 可执行文件。图形渲染、系统输入法和实际 Windows 文件路径还需在目标平台检查。
