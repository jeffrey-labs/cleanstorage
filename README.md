# cleanstorage

Mac 重复文件扫描工具。可扫描指定路径，找出内容完全相同的文件；确认后把多余副本移到废纸篓。不做直接删除。

## 图形界面

```bash
./start.sh app
```

启动后会打开 CleanStorage 窗口：选择文件夹、扫描重复文件、预览清单，确认后把多余副本移到废纸篓。

界面流程：选择文件夹 → 扫描（进度条 + 分析文件内容） → 查看重复组 → 预览清单 → 确认后移到废纸篓。

## 启动

```bash
./start.sh
./start.sh scan <path>
./start.sh scan <path> --json
./start.sh trash <path>
./start.sh test
```

也可以直接用 Swift Package Manager：

```bash
swift build
swift test
swift run cleanstorage scan <path>
swift run cleanstorage scan <path> --json
swift run cleanstorage trash <path>
```

`scan` 只报告重复组。`trash` 会重新扫描，列出每组保留的文件和将移走的文件，输入 `y` 或 `yes` 后才移到废纸篓。
