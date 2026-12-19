# PoE2 简体中文 Mac 版

本分支适配 Apple Silicon。打开「Path of Building PoE2 中文」，左下角的「English / 简体中文」切换界面语言，选择保存在 Settings.xml。应用启动、计算和保存构筑都不需要 Docker。

- 界面、天赋树、技能和物品在显示时取译名。可以用中文或英文搜天赋、宝石和装备。装备文本解析、存档和导出沿用上游标识。没有收录的新说明会保留英文。词典命中不代表译文经过逐条审校。
- 正式版的设置位于 `~/Library/Application Support/PathOfBuildingPoE2Zh/User/Settings.xml`，预览目录是 `PathOfBuildingPoE2Zh-Preview/User/`。两者均独立于 PoE1。应用会刷新同级的 src 缓存，修改源码请在仓库内完成。
- 在设置中将构筑保存路径指向源码仓库以外的私人目录。版本依据是 `src/GameVersions.lua` 的最新天赋树。新机器未指定路径时使用独立的 `User/Builds`。更换赛季时新建目录，保留旧构筑。
- 当前构建以社区 dev 的 `18719539` 为基础，清单显示 0.26.0。为避免英文更新器覆盖本地文件，包内关闭了自动更新。更新时需在单独分支合入上游，复核原生接口与词库后重新打包。

## 异界玩法原图

在任意构筑按 Ctrl+8，七棵异界树之外可查看起源之树的通货、项链、戒指和腰带四个孕囊，以及五个独立的传奇地图解锁项。起源各槽分别计算，编号标出建议顺序，暗色图标保留其他分支的位置。裂隙石槽没有后续天赋。孕囊的收益按孕育次数试算。

首次点击「下载原图」会从 PoE2DB 获取 [异界天赋树](https://poe2db.tw/cn/atlas-skill-tree) 和 [起源之树](https://poe2db.tw/cn/the-genesis-tree/) 的 1.0 节点数据、两张图集和八张起源图标。已有异界原图的用户可打开任一孕囊，点击「下载原图」补齐缺失文件。12 个文件经 SHA-256 校验后存入用户目录的 `Atlas-1.0/`。缓存完整时离线读取，缺失或校验失败时仍可查看对应的编号图和文字说明。原图资源不随源码发布。

滚轮围绕指针缩放，按住左键拖动，点击节点查看中文说明。全图模式下过密的点号会随放大重新出现。「定位」回到当前点。「PoE2DB」打开网站并点亮截至当前阶段末尾的推荐节点，链接只包含公开的节点编号。具体加点顺序和分支选项请看本地说明。

## 重建

需要 Python 3.9 或以上版本、Xcode Command Line Tools 和本机已签名的原生 PoB 包。打包只从基础包复制七个 arm64 运行库与 CA 文件。应用启动器来自 [PathOfBuilding-Mac](https://github.com/stevschmid/PathOfBuilding-Mac/tree/41df69eddb82a6fa2cdcf02c790082e651548ec6)，PoE2 的逻辑、数据和 Lua 运行资源来自本仓库。脚本读取当前工作区，包括未提交的汉化文件。Info.plist 记录 Git 基线和实际打包源码的 SHA-256。

词典来自 [PobTools-zh](https://github.com/Hsiung-Shao/PobTools-zh/tree/20609d0abb681d22ebc0e99e6e00715f52014d3f/pob-zh-engine/dist/Data/poe2)，以简体中文为主，繁转简及本地译文补缺。词典、来源记录和许可在本机包的 `Contents/Resources/src/Locales/terms/`，未提交游戏数据。重建默认从已安装的 PoE2 中文版读取词典。首次构建或变更词典时可加 `--terms` 指定包含 meta.json、八个分类文件、NOTICE.md、SOURCE.txt 和 LICENSE-PobTools.txt 的目录。

首次生成词典需要 ICU 的 `uconv`。将上文指定版本的 PobTools-zh 检出到相邻目录并保留原始换行。脚本会核验所需的词典和许可文件。如果 `uconv` 已在 PATH 中，可省略 `--uconv` 参数。

```sh
python3 -B macos-localization/prepare_terms.py \
  --pobtools ../PobTools-zh --uconv "$(brew --prefix icu4c)/bin/uconv" \
  --output ../poe2-terms
```

将上文指定版本的 PathOfBuilding-Mac 检出到相邻目录。在仓库根目录执行以下命令，输出路径必须尚不存在。

```sh
python3 -B macos-localization/package.py \
  --base-app "$HOME/Applications/Path of Building PoE2 中文.app" \
  --port ../PathOfBuilding-Mac \
  --preview --output "$HOME/Downloads/Path of Building PoE2 中文 预览.app"
```

首次构建可使用本机 PoE1 中文包作为运行库来源，并提供 `--terms ../poe2-terms`。打正式包时去掉 `--preview`，另选新的输出路径。本机采用 ad hoc 签名，未做 Apple 公证。

## 验证

使用仓库 Dockerfile 指定的 LuaJIT 与 lua-utf8，在打包资源的独立副本运行检查。先设置 `LUAJIT` 为兼容解释器的绝对路径，`LUA_CPATH` 指向 lua-utf8 动态模块的搜索路径。该检查写入一次性测试目录。

```sh
test_dir="$(mktemp -d)"
resources="$HOME/Applications/Path of Building PoE2 中文.app/Contents/Resources"
cp -R "$resources/src" "$resources/lua" "$test_dir/"
mkdir -p "$test_dir/User/Builds"
smoke="$PWD/macos-localization/smoke.lua"
(cd "$test_dir/src" && LUA_PATH='./?.lua;../lua/?.lua;../lua/?/init.lua;;' "$LUAJIT" "$smoke")
```

该脚本加载打包入口，检查语言设置、字形、九个页面、中文检索、火球构筑的伤害与导出一致性，以及中文路径保存和重新加载。无窗口检查不能代替系统输入法和窗口布局验收。上游测试另按仓库 AGENTS.md 执行。在 Apple Silicon 上，本次测试镜像需要 `DOCKER_DEFAULT_PLATFORM=linux/amd64`。
