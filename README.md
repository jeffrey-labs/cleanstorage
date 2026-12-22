# cleanstorage

Mac 重复文件扫描工具。可扫描指定路径，找出内容完全相同的文件；确认后把多余副本移到废纸篓。不做直接删除。

## 图形界面

```bash
./start.sh app
```

或：

```bash
./Scripts/make-app.sh
open .build/CleanStorage.app
```

界面流程：选择文件夹 → 勾选扫描类型（图片/视频/音频/文档/压缩包/其他） → 扫描（进度条 + 分析文件内容） → 按分类筛选或平铺查看文件并勾选重复副本 → 预览清单 → 确认后移到废纸篓。

## 命令行

```bash
./start.sh
./start.sh scan <path>
./start.sh scan <path> --type image,video,audio
./start.sh scan <path> --type 音频,视频,图片 --json
./start.sh trash <path> --type video,audio
./start.sh test
```

也可以直接用 Swift Package Manager：

```bash
swift build
swift test
swift run cleanstorage scan <path>
swift run cleanstorage scan <path> --type image,video,audio --json
swift run cleanstorage trash <path> --type media
```

`scan` 只报告重复组。`trash` 会重新扫描，列出每组保留的文件和将移走的文件，输入 `y` 或 `yes` 后才移到废纸篓。
