# TS/AVI 批量转 MP4 工具：中文 TUI、FFmpeg、NVIDIA NVENC HEVC/H.265

一个面向 Windows 的视频批量转换工具，用中文 TUI 批量把 `.ts`、`.avi` 转成 `.mp4`。它会优先使用 FFmpeg 无损换壳，不重新压缩；如果换壳失败，再自动降级为 NVIDIA GPU HEVC/H.265 转码，适合 GTX 10 系列及支持 NVENC 的显卡。

关键词：TS 转 MP4、AVI 转 MP4、FFmpeg 批量转换、无损换壳、NVIDIA NVENC、CUDA 转码、HEVC、H.265、中文 TUI、Windows 视频转换工具。

## 功能特点

- 中文 TUI 菜单，双击启动，不需要手敲命令。
- 递归扫描文件夹，自动查找 `.ts` 和 `.avi` 视频。
- 优先尝试无损换壳：`-c copy`，速度快，不损画质。
- 换壳失败后自动使用 NVIDIA HEVC/H.265：`hevc_nvenc`。
- 不使用 `libx264` / `libx265` 这类 CPU 视频编码器。
- 转换时实时显示当前文件、进度心跳、输出文件大小和运行日志路径。
- 成功、失败、完整记录分别写入 CSV 日志。
- 支持预览并删除已成功转换的原始 `.ts` / `.avi` 文件。
- 已存在同名 `.mp4` 时自动跳过，避免覆盖。

## 适用场景

- 大量 `.ts` 视频分散在不同文件夹，需要批量转 MP4。
- AVI 视频需要尽量不重压缩；换壳失败时再用 NVIDIA 显卡转 H.265。
- 想先抽查几个 MP4，确认没问题后再批量删除原始文件节省空间。
- 不想写 PowerShell 命令，希望双击启动一个中文终端工具。

## 文件说明

| 文件 | 说明 |
| --- | --- |
| `outputs/启动视频转换工具.cmd` | 双击启动中文 TUI |
| `outputs/Convert-Videos-TUI.ps1` | 主 PowerShell 脚本 |
| `outputs/安装FFmpeg.cmd` | 双击通过 winget 安装 FFmpeg |
| `tests/Test-ConvertVideosTui.ps1` | 行为测试 |

## 使用方法

1. 如果还没有安装 FFmpeg，先双击：

   ```text
   outputs/安装FFmpeg.cmd
   ```

2. 双击启动工具：

   ```text
   outputs/启动视频转换工具.cmd
   ```

3. 在中文菜单中操作：

   ```text
   [1] 选择视频根目录
   [2] 扫描 .ts 和 .avi 文件
   [3] 开始处理为 .mp4（先换壳；失败后用 NVIDIA HEVC 转码）
   [4] 查看最近失败记录
   [5] 预览可删除的原始文件（TS/AVI）
   [6] 删除已成功换壳的原始文件（TS/AVI）
   [Q] 退出
   ```

## 转换策略

工具会先尝试无损换壳：

```text
ffmpeg -c copy
```

如果换壳失败，会检查 FFmpeg 是否支持 NVIDIA HEVC 编码器：

```text
hevc_nvenc
```

检测到后会使用 NVIDIA GPU 转 H.265 MP4。视频编码走 NVENC，不会降级到 CPU 视频编码器。音频会转为 AAC，以提高 MP4 兼容性。

如果当前 FFmpeg 没有 `hevc_nvenc`，工具会记录失败，并明确说明没有使用 CPU 视频转码。

## 删除原始文件

删除功能只基于成功日志执行：

- 只删除状态为 `Success` 的 `.ts` / `.avi`。
- 失败记录不会删除。
- 已跳过记录不会删除。
- 删除前会重新检查对应 MP4 是否存在并可读。
- 真正删除前需要输入确认词：`DELETE_ORIGINALS`。

## 日志

日志会写入：

```text
outputs/convert-logs/
```

常见日志包括：

- `converted-all-*.csv`：完整记录
- `converted-success-*.csv`：成功记录
- `converted-failed-*.csv`：失败记录
- `run-*.log`：实时运行日志

`outputs/convert-logs/` 默认不提交到 git。

## 运行测试

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-ConvertVideosTui.ps1
```

## 常见问题

### GTX 1070 Ti 支持 H.265 转码吗？

支持。GTX 1070 Ti 属于 NVIDIA Pascal 架构，支持 NVENC HEVC/H.265 编码。脚本使用 FFmpeg 的 `hevc_nvenc`。

### 为什么不是所有文件都能无损换壳？

MP4 容器对视频、音频、字幕等流格式有兼容性要求。如果 TS/AVI 内部编码或流类型不适合 MP4，`-c copy` 可能失败。工具会在失败后尝试 NVIDIA HEVC 转码。

### 会不会偷偷用 CPU 转码？

不会使用 CPU 视频编码器。脚本不会调用 `libx264` 或 `libx265`。如果 `hevc_nvenc` 不可用，文件会失败并写入失败日志。

## License

MIT
