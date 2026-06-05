# TS/AVI/MOV 批量转 MP4 工具 - 中文 TUI、FFmpeg、NVIDIA HEVC/NVENC

一个 Windows 中文视频转换小工具，用来批量把 `.ts`、`.avi`、`.mov` 转成 `.mp4`。  
优先使用 FFmpeg 无损换壳，不重新压缩；如果换壳失败，再自动使用 NVIDIA 显卡 `hevc_nvenc` 转为 H.265/HEVC MP4；如果 H.265 也失败，会继续降级到 `h264_nvenc`。

适合搜索：TS 转 MP4、AVI 转 MP4、MOV 转 MP4、MP4 修复、MP4 快进检测、音画同步检测、FFmpeg 批量转换、无损换壳、NVIDIA NVENC、CUDA 转码、HEVC、H.265、H.264、中文 TUI、Windows 视频转换工具。

## 下载方法

1. 打开本仓库页面。
2. 点击绿色 **Code** 按钮。
3. 选择 **Download ZIP**。
4. 下载完成后解压 ZIP。
5. 进入解压后的文件夹，双击运行工具。

## 文件说明

仓库只保留 4 个主要文件：

| 文件 | 用途 |
| --- | --- |
| `README.md` | 使用说明 |
| `Convert-Videos-TUI.ps1` | 主程序脚本 |
| `启动视频转换工具.cmd` | 双击启动中文 TUI |
| `安装FFmpeg.cmd` | 双击安装 FFmpeg |

## 如何使用

### 1. 安装 FFmpeg

如果电脑还没有 FFmpeg，先双击：

```text
安装FFmpeg.cmd
```

安装完成后，重新打开视频转换工具。

### 2. 启动工具

双击：

```text
启动视频转换工具.cmd
```

### 3. 按中文菜单操作

```text
[1] 选择视频根目录
[2] 扫描 .ts、.avi 和 .mov 文件
[3] 开始处理为 .mp4（先换壳；失败后用 NVIDIA HEVC 转码）
[4] 查看最近失败记录
[5] 预览可删除的原始文件（TS/AVI/MOV）
[6] 删除已成功换壳的原始文件（TS/AVI/MOV）
[7] 检测所有 MP4
[8] 修复检测有问题的 MP4
[9] 删除已成功修复的原 MP4
[S] 设置 MP4 检测并行数
[Q] 退出
```

建议流程：

1. 选 `1`，选择存放视频的根目录。
2. 选 `2`，递归扫描 `.ts`、`.avi` 和 `.mov`。
3. 选 `3`，开始转换。
4. 抽查几个生成的 `.mp4`。
5. 确认没问题后，选 `5` 预览可删除文件。
6. 最后选 `6` 删除已成功转换的原始 `.ts` / `.avi` / `.mov`。
7. 如需检测已有 MP4，选 `7` 检测当前根目录下所有 `.mp4`。
8. 如需修复检测有问题的 MP4，选 `8` 生成 `.fixed.mp4`。
9. 确认 `.fixed.mp4` 没问题后，选 `9` 删除已成功修复的原 MP4。
10. 如需加快检测，选 `S` 设置 MP4 检测并行数，默认是 `4`。

普通结果页按 `ESC` 返回菜单；删除类操作仍需要输入确认词，避免误删。

## 转换策略

工具会先尝试无损换壳：

```text
ffmpeg -c copy
```

如果换壳成功，速度很快，画质不变。

如果换壳失败，工具会检查 FFmpeg 是否支持：

```text
hevc_nvenc
```

支持时会使用 NVIDIA GPU 转为 H.265/HEVC MP4。  
如果 H.265 转码失败，会继续尝试：

```text
h264_nvenc
```

视频编码使用 NVENC，不会偷偷改用 CPU 视频编码器，例如 `libx264` 或 `libx265`。

音频会转为 AAC，以提高 MP4 兼容性。

## MP4 检测与修复

选择 `[7] 检测所有 MP4` 会递归扫描当前根目录下所有 `.mp4`，并输出检测日志：

```text
validation-*.csv
```

MP4 检测默认并行数为 `4`。可以在菜单中选择 `[S] 设置 MP4 检测并行数`，范围是 `1-16`。检测适合并行；修复仍保持串行，避免多个转码任务抢占显卡和硬盘。

检测内容包括：

- MP4 是否能打开。
- 是否存在视频流。
- 是否有有效时长。
- 开头是否能解码。
- 10%、50%、90% 位置是否能快进并解码。
- 音频和视频的起始时间、时长是否差异过大。

检测结果分为：

```text
OK    基本正常
WARN  可能有风险
FAIL  明确有问题
```

选择 `[8] 修复检测有问题的 MP4` 会只处理 `WARN` 和 `FAIL` 记录。修复不会覆盖原文件，而是生成：

```text
原文件.fixed.mp4
```

修复顺序：

1. 先尝试重新封装、重建索引。
2. 失败后尝试 NVIDIA HEVC/H.265 转码。
3. HEVC 失败后尝试 NVIDIA H.264 转码。
4. 三者都失败才记录失败。

选择 `[9] 删除已成功修复的原 MP4` 会基于修复日志删除原 MP4。删除前会检查 `.fixed.mp4` 存在且可读，并要求输入确认词：

```text
DELETE_REPAIRED_ORIGINALS
```

## 删除原始文件的安全规则

删除功能只基于成功日志执行：

- 只删除状态为 `Success` 的 `.ts` / `.avi` / `.mov`。
- 失败记录不会删除。
- 已跳过记录不会删除。
- 对应 `.mp4` 不存在或不可读时不会删除。
- 真正删除前需要输入确认词：`DELETE_ORIGINALS`。

## 日志位置

运行后会自动生成：

```text
convert-logs/
```

里面包含：

- `converted-all-*.csv`：完整记录
- `converted-success-*.csv`：成功记录
- `converted-failed-*.csv`：失败记录
- `run-*.log`：实时运行日志
- `validation-*.csv`：MP4 检测记录
- `repair-*.csv`：MP4 修复记录
- `repair-run-*.log`：MP4 修复运行日志

## 常见问题

### GTX 1070 Ti 支持 H.265 转码吗？

支持。GTX 1070 Ti 属于 NVIDIA Pascal 架构，支持 NVENC HEVC/H.265 编码。脚本使用 FFmpeg 的 `hevc_nvenc`。

### 为什么有些 TS/AVI/MOV 不能直接无损换壳？

MP4 容器对视频、音频、字幕等流格式有兼容性要求。部分 TS/AVI/MOV 内部编码或流类型不适合直接封装进 MP4，所以 `-c copy` 可能失败。工具会在失败后尝试 NVIDIA HEVC 转码；如果 HEVC 失败，再尝试 NVIDIA H.264 转码。

### 会不会使用 CPU 转码？

不会使用 CPU 视频编码器。脚本不会调用 `libx264` 或 `libx265`。如果 `hevc_nvenc` 和 `h264_nvenc` 都不可用，文件会失败并写入失败日志。

## License

MIT
