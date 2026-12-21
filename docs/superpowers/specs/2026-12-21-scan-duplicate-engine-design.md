# CleanStorage 第一期：扫描与查重引擎

日期：2026-12-21  
状态：已批准  
范围：只做扫描与查重。删除、瘦身规则、图形界面放到后续子项目。

## 目标

用 Swift 做一款 Mac 本地工具的第一期：对指定路径扫描文件，找出内容完全相同的重复文件，并给出可信的可释放空间。

第一期交付形态是 Swift Package 加命令行：

```bash
cleanstorage scan <path>
cleanstorage scan <path> --json
```

默认输出给人看的分组列表；`--json` 输出同一份结果，供后续 UI 复用。

成功标准：

- 能找出内容完全相同的文件
- 硬链接和 APFS 克隆会出现在重复组中，但不会把可释放空间算大
- 失败路径可见
- 文本和 JSON 描述同一份结果

## 非目标

第一期不做这些事：

- 删除文件，或把文件移到废纸篓
- 瘦身规则：缓存、日志、DerivedData、Docker、`node_modules`、应用残留、Time Machine 快照
- SwiftUI / AppKit 界面
- Full Disk Access 引导、沙盒、公证、安装包
- 相似图片、相似文档、按文件名查重
- SQLite 持久化索引、断点续扫

## 架构

```
Package.swift
Sources/CleanStorageCore/          扫描、查重、空间统计。不依赖 UI，不解析命令行
Sources/cleanstorage/              命令行入口
Tests/CleanStorageCoreTests/       用临时目录做确定性测试
```

模块职责：

| 模块 | 职责 |
|---|---|
| `FileEnumerator` | 遍历指定路径，收集文件元数据 |
| `DuplicateFinder` | 三级过滤：大小、部分哈希、全量 SHA256 |
| `StorageIdentity` | 识别硬链接和 APFS 克隆 |
| `SpaceAccountant` | 按独立存储对象计算可释放空间 |
| `ScanReport` | 生成文本和 JSON |
| `cleanstorage` CLI | 解析参数，调用引擎，打印结果 |

`CleanStorageCore` 只接收扫描请求并返回结果。CLI 不包含查重逻辑。测试直接调用 Core。

实现方式：扫描结果全部放在内存中分组。接口保持独立，后续如果要做全盘索引，可以替换存储层，而不改查重规则。

最低系统版本：macOS 14。语言：Swift 6。哈希：CryptoKit SHA256。

## 扫描规则

输入路径可以是目录或单个文件。路径不存在时，命令行报错并以状态码 1 退出。

遍历时一次读取这些元数据：

- 路径
- 逻辑大小 `fileSize`
- 实际占用 `totalFileAllocatedSize`
- `volumeIdentifier`
- `fileResourceIdentifier`
- `linkCount`
- `fileContentIdentifier`
- 是否符号链接、目录、普通文件
- 是否 iCloud 项目，以及下载状态
- `SF_DATALESS` 标记

具体规则：

- 跟随符号链接，包括指向扫描根目录之外的目标
- 用 `(volumeIdentifier, fileResourceIdentifier)` 去重，避免循环
- 符号链接解析到真实目标后，只记录真实文件；符号链接路径本身不作为独立副本
- 目录和 `.app` 等包继续向下扫描，目录本身不参与查重
- 隐藏文件参与扫描
- 0 字节空文件跳过，不进入查重
- 普通文件进入 `FileRecord` 列表，全部放在内存中
- 单个文件失败时记入跳过列表，扫描继续

### iCloud 占位文件

满足任一条件即视为占位文件：

- `SF_DATALESS` 已设置
- 是 iCloud 项目，且下载状态为未下载

这类文件只记录路径和逻辑大小，不读取内容，不参与哈希查重，写入结果中的 `dataless` 列表。

## 查重规则

只把内容完全相同的文件判为重复。文件名不参与判定。

三级过滤：

1. 按逻辑大小分组。大小只出现一次的文件直接淘汰，不读内容。
2. 对其余文件读取文件头和文件尾各 64 KiB，按“大小 + 部分哈希”再分组。若文件小于或等于 128 KiB，这一步直接读取全文。
3. 只有部分哈希也相同的文件，才计算全量 SHA256。若第 2 步已经读取全文，则直接复用该次 SHA256，不再读第二遍。

最终只有 SHA256 相同的文件进入同一个重复组。组内至少有 2 个路径。

## 空间统计

重复组完整列出所有路径，包括硬链接和 APFS 克隆。

存储对象这样判定：

- 硬链接：同一 `volumeIdentifier` 且同一 `fileResourceIdentifier`，算同一个存储对象
- APFS 克隆：同一 `volumeIdentifier` 且同一 `fileContentIdentifier`，算同一个存储对象
- `mayShareFileContent` 只表示“可能共享过数据块”，不用于可释放空间计算
- 非 APFS 卷，或某个文件读不到 `fileContentIdentifier` 时，该文件按独立副本处理，并在该组标记 `cloneDetectionUnavailable`

可释放空间：

- 每个重复组默认保留 1 个存储对象
- 保留对象取该组按路径排序后的第一个文件所属存储对象
- 其余独立存储对象的 `totalFileAllocatedSize` 计入可释放空间
- 同一存储对象的额外路径不重复计入
- 若一组里所有路径都属于同一个存储对象，可释放空间为 0

报告同时给出每组逻辑大小、可释放空间，以及全部重复组的可释放空间合计 `reclaimableBytes`。

## 命令行与结果

```bash
cleanstorage scan <path> [--json]
```

退出码：

- `0`：扫描完成。即使存在跳过文件，也返回 0
- `1`：参数错误，或输入路径不存在
- `2`：扫描被中断。此时不输出半份“已完成”结果

文本和 JSON 都包含：

- `groups`：重复组。每组包含哈希、逻辑大小、可释放空间、文件列表；若该组有文件无法做克隆识别，则带上 `cloneDetectionUnavailable`
- `skipped`：失败或跳过的路径及原因
- `dataless`：只统计、未读内容的占位文件
- `reclaimableBytes`：可释放空间合计
- `scannedFileCount`：实际读取并参与查重的普通文件数，不含空文件、占位文件和跳过项

JSON 字段使用稳定的 camelCase 名称，后续 UI 直接读取这份结构。

## 错误处理

- 路径不存在，或既不是文件也不是目录：立即失败
- 单个文件无权限、读失败、哈希失败：写入 `skipped`，继续扫描
- 符号链接失效或目标不可读：写入 `skipped`
- iCloud 占位文件：写入 `dataless`，不读内容
- 扫描中断：返回 2，不打印完成结果

## 测试

测试只使用临时目录，不扫真实用户磁盘，也不依赖真实 iCloud 账号。

至少覆盖：

- 内容相同的独立副本：能成组，可释放空间按实际占用计算
- 内容不同但大小相同：部分哈希或全量哈希后拆开
- 硬链接：出现在同一组，可释放空间为 0
- APFS 克隆：能识别则列入同组，可释放空间不按两份独立文件计算
- 符号链接：跟随目标；循环链接不会扫死；符号链接路径不作为独立副本
- 空文件：不进入查重
- 占位文件：不读内容。测试通过可注入的 dataless 判定来模拟
- `ScanReport` 的文本和 JSON 描述同一份结果
- 无权限或不可读文件：进入 `skipped`，其余文件仍能完成查重

## 后续子项目

1. 安全删除：只进废纸篓、预览清单、操作日志、系统路径黑名单
2. 瘦身规则：缓存、日志、DerivedData 等，系统目录和占位文件只统计
3. Mac 应用壳：SwiftUI 主界面，大列表和预览用 AppKit，再补全盘访问引导
