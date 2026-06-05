param(
    [string]$Root = (Get-Location).Path
)

$ErrorActionPreference = 'Stop'
$Script:VideoTuiScriptPath = $PSCommandPath

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
}
catch {
}

function Get-Mp4OutputPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputPath
    )

    $directory = [System.IO.Path]::GetDirectoryName($InputPath)
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($InputPath)
    return (Join-Path $directory ($baseName + '.mp4'))
}

function Get-VideoRemuxCandidates {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        throw "根目录不存在：$Root"
    }

    return @(
        Get-ChildItem -LiteralPath $Root -Recurse -File |
            Where-Object { $_.Extension.ToLowerInvariant() -in @('.ts', '.avi', '.mov') } |
            Sort-Object FullName
    )
}

function Test-RemuxCandidatesReady {
    param(
        [object[]]$Candidates
    )

    if ($Candidates.Count -eq 0) {
        return [pscustomobject]@{
            Ready   = $false
            Message = '还没有扫描结果。请先扫描：选择 [2] 扫描 .ts、.avi 和 .mov 文件。'
        }
    }

    return [pscustomobject]@{
        Ready   = $true
        Message = ''
    }
}

function New-RemuxArguments {
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputPath,

        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    $arguments = @(
        '-hide_banner',
        '-nostdin',
        '-y',
        '-fflags',
        '+genpts',
        '-i',
        $InputPath,
        '-map',
        '0',
        '-c',
        'copy'
    )

    if ([System.IO.Path]::GetExtension($InputPath).ToLowerInvariant() -eq '.ts') {
        $arguments += @('-bsf:a', 'aac_adtstoasc')
    }

    $arguments += @('-movflags', '+faststart', $OutputPath)
    return $arguments
}

function New-GpuHevcTranscodeArguments {
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputPath,

        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    return @(
        '-hide_banner',
        '-nostdin',
        '-y',
        '-hwaccel',
        'cuda',
        '-i',
        $InputPath,
        '-map',
        '0:v:0',
        '-map',
        '0:a?',
        '-c:v',
        'hevc_nvenc',
        '-preset',
        'p5',
        '-rc',
        'vbr',
        '-cq',
        '28',
        '-b:v',
        '0',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        $OutputPath
    )
}

function New-GpuH264TranscodeArguments {
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputPath,

        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    return @(
        '-hide_banner',
        '-nostdin',
        '-y',
        '-hwaccel',
        'cuda',
        '-i',
        $InputPath,
        '-map',
        '0:v:0',
        '-map',
        '0:a?',
        '-c:v',
        'h264_nvenc',
        '-preset',
        'p5',
        '-rc',
        'vbr',
        '-cq',
        '23',
        '-b:v',
        '0',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        $OutputPath
    )
}

function Test-ToolAvailable {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Test-NvidiaHevcEncoderAvailable {
    if (-not (Test-ToolAvailable -Name 'ffmpeg')) {
        return $false
    }

    $encoders = @(& ffmpeg -hide_banner -encoders 2>$null)
    return [bool](@($encoders | Where-Object { $_ -match '\bhevc_nvenc\b' }).Count -gt 0)
}

function Test-NvidiaH264EncoderAvailable {
    if (-not (Test-ToolAvailable -Name 'ffmpeg')) {
        return $false
    }

    $encoders = @(& ffmpeg -hide_banner -encoders 2>$null)
    return [bool](@($encoders | Where-Object { $_ -match '\bh264_nvenc\b' }).Count -gt 0)
}

function Select-RootFolder {
    param(
        [string]$InitialPath = (Get-Location).Path
    )

    $dialog = $null

    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        [System.Windows.Forms.Application]::EnableVisualStyles()

        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = '请选择要递归扫描的视频根目录'
        $dialog.ShowNewFolderButton = $false

        if (Test-Path -LiteralPath $InitialPath -PathType Container) {
            $dialog.SelectedPath = $InitialPath
        }

        $result = $dialog.ShowDialog()
        if ($result -eq [System.Windows.Forms.DialogResult]::OK) {
            return $dialog.SelectedPath
        }
    }
    catch {
        Write-Host "无法打开文件夹选择窗口：$($_.Exception.Message)" -ForegroundColor Yellow
    }
    finally {
        if ($null -ne $dialog) {
            $dialog.Dispose()
        }
    }

    return $null
}

function Test-Mp4Readable {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }

    if (-not (Test-ToolAvailable -Name 'ffprobe')) {
        return $false
    }

    $probeArguments = @('-v', 'error', '-show_format', '-show_streams', '-of', 'json', $Path)
    & ffprobe @probeArguments *> $null
    return ($LASTEXITCODE -eq 0)
}

function New-RemuxLogRecord {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Status,

        [Parameter(Mandatory = $true)]
        [string]$Source,

        [Parameter(Mandatory = $true)]
        [string]$Output,

        [string]$Message = ''
    )

    return [pscustomobject]@{
        Time      = (Get-Date).ToString('s')
        Status    = $Status
        Source    = $Source
        Output    = $Output
        Extension = [System.IO.Path]::GetExtension($Source).ToLowerInvariant()
        Message   = $Message
    }
}

function Export-RemuxRecords {
    param(
        [AllowEmptyCollection()]
        [Parameter(Mandatory = $true)]
        [object[]]$Records,

        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if ($Records.Count -eq 0) {
        'Time,Status,Source,Output,Extension,Message' | Set-Content -LiteralPath $Path -Encoding UTF8
        return
    }

    $Records | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
}

function Get-LogDirectory {
    $basePath = $PSScriptRoot
    if ([string]::IsNullOrWhiteSpace($basePath)) {
        $basePath = (Get-Location).Path
    }

    $logDirectory = Join-Path $basePath 'convert-logs'
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    return $logDirectory
}

function Get-LatestLogPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Pattern
    )

    $logDirectory = Get-LogDirectory
    $latest = Get-ChildItem -LiteralPath $logDirectory -Filter $Pattern -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1

    if ($null -eq $latest) {
        return $null
    }

    return $latest.FullName
}

function Format-ProcessMessage {
    param(
        [object[]]$Lines
    )

    $text = ($Lines | Select-Object -Last 8) -join ' | '
    $text = $text.Trim()

    if ($text.Length -gt 800) {
        return $text.Substring($text.Length - 800)
    }

    return $text
}

function Add-RunLogLine {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $line = "[{0}] {1}" -f (Get-Date).ToString('s'), $Message
    Add-Content -LiteralPath $Path -Encoding UTF8 -Value $line
}

function Format-FileSize {
    param(
        [long]$Bytes
    )

    if ($Bytes -ge 1GB) {
        return ('{0:N2} GB' -f ($Bytes / 1GB))
    }

    if ($Bytes -ge 1MB) {
        return ('{0:N1} MB' -f ($Bytes / 1MB))
    }

    if ($Bytes -ge 1KB) {
        return ('{0:N0} KB' -f ($Bytes / 1KB))
    }

    return "$Bytes B"
}

function Invoke-FfmpegWithHeartbeat {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [Parameter(Mandatory = $true)]
        [string]$RunLog,

        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    $tempLog = Join-Path ([System.IO.Path]::GetTempPath()) ("ffmpeg-remux-" + [guid]::NewGuid().ToString('N') + '.log')
    $payload = [pscustomobject]@{
        Arguments = $Arguments
        LogPath   = $tempLog
    }

    $startTime = Get-Date
    $lastHeartbeat = $startTime.AddSeconds(-10)
    $job = Start-Job -ScriptBlock {
        param($Payload)
        & ffmpeg @($Payload.Arguments) *> $Payload.LogPath
        return $LASTEXITCODE
    } -ArgumentList $payload

    while ($job.State -eq 'Running') {
        $now = Get-Date
        if ((New-TimeSpan -Start $lastHeartbeat -End $now).TotalSeconds -ge 5) {
            $elapsed = New-TimeSpan -Start $startTime -End $now
            $sizeText = ''

            if (Test-Path -LiteralPath $OutputPath -PathType Leaf) {
                $size = (Get-Item -LiteralPath $OutputPath).Length
                $sizeText = "，输出文件大小：$(Format-FileSize -Bytes $size)"
            }

            $message = "    仍在处理……已用 $($elapsed.ToString('hh\:mm\:ss'))$sizeText"
            Write-Host $message -ForegroundColor DarkGray
            Add-RunLogLine -Path $RunLog -Message $message.Trim()
            $lastHeartbeat = $now
        }

        Start-Sleep -Seconds 1
        $job = Get-Job -Id $job.Id
    }

    $jobOutput = @(Receive-Job -Job $job -Wait)
    Remove-Job -Job $job -Force

    $exitCode = 1
    if ($jobOutput.Count -gt 0 -and $null -ne $jobOutput[-1]) {
        $exitCode = [int]$jobOutput[-1]
    }

    $processOutput = @()
    if (Test-Path -LiteralPath $tempLog -PathType Leaf) {
        $processOutput = @(Get-Content -LiteralPath $tempLog -ErrorAction SilentlyContinue)
        if ($processOutput.Count -gt 0) {
            Add-RunLogLine -Path $RunLog -Message 'ffmpeg 输出：'
            Add-Content -LiteralPath $RunLog -Encoding UTF8 -Value $processOutput
        }
        Remove-Item -LiteralPath $tempLog -Force
    }

    return [pscustomobject]@{
        ExitCode = $exitCode
        Output   = $processOutput
        Elapsed  = (New-TimeSpan -Start $startTime -End (Get-Date))
    }
}

function Invoke-VideoRemuxBatch {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Candidates
    )

    if (-not (Test-ToolAvailable -Name 'ffmpeg')) {
        throw '没有在 PATH 中找到 ffmpeg。请先安装，例如：winget install --id Gyan.FFmpeg -e'
    }

    $logDirectory = Get-LogDirectory
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $allLog = Join-Path $logDirectory "converted-all-$stamp.csv"
    $successLog = Join-Path $logDirectory "converted-success-$stamp.csv"
    $failedLog = Join-Path $logDirectory "converted-failed-$stamp.csv"
    $runLog = Join-Path $logDirectory "run-$stamp.log"

    $allRecords = New-Object System.Collections.Generic.List[object]
    $successRecords = New-Object System.Collections.Generic.List[object]
    $failedRecords = New-Object System.Collections.Generic.List[object]

    $total = $Candidates.Count
    $index = 0
    $hevcNvencAvailable = $null
    $h264NvencAvailable = $null

    Add-RunLogLine -Path $runLog -Message "开始换壳，总数：$total"
    Write-Host "运行日志：$runLog" -ForegroundColor Cyan

    foreach ($candidate in $Candidates) {
        $index++
        $source = $candidate.FullName
        $output = Get-Mp4OutputPath -InputPath $source
        $activity = "正在换壳视频（$index / $total）"

        Write-Progress -Activity $activity -Status $source -PercentComplete (($index / [Math]::Max($total, 1)) * 100)
        Write-Host ''
        Write-Host "正在处理 [$index / $total]" -ForegroundColor Cyan
        Write-Host "当前文件：$source"
        Write-Host "输出文件：$output"
        Add-RunLogLine -Path $runLog -Message "开始 [$index / $total] $source"

        if (Test-Path -LiteralPath $output -PathType Leaf) {
            $record = New-RemuxLogRecord -Status 'SkippedExists' -Source $source -Output $output -Message '目标 MP4 已存在。'
            $allRecords.Add($record) | Out-Null
            Write-Host '跳过：目标 MP4 已存在。' -ForegroundColor Yellow
            Add-RunLogLine -Path $runLog -Message "跳过 [$index / $total] 目标 MP4 已存在：$output"
            continue
        }

        $arguments = New-RemuxArguments -InputPath $source -OutputPath $output
        $result = Invoke-FfmpegWithHeartbeat -Arguments $arguments -RunLog $runLog -OutputPath $output
        $processOutput = @($result.Output)
        $exitCode = $result.ExitCode

        if ($exitCode -eq 0 -and (Test-Path -LiteralPath $output -PathType Leaf)) {
            $record = New-RemuxLogRecord -Status 'Success' -Source $source -Output $output -Message '已使用流复制换壳。'
            $allRecords.Add($record) | Out-Null
            $successRecords.Add($record) | Out-Null
            Write-Host "完成：用时 $($result.Elapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Green
            Add-RunLogLine -Path $runLog -Message "完成 [$index / $total] 用时 $($result.Elapsed.ToString('hh\:mm\:ss'))"
            continue
        }

        if (Test-Path -LiteralPath $output -PathType Leaf) {
            Remove-Item -LiteralPath $output -Force
        }

        $remuxMessage = Format-ProcessMessage -Lines $processOutput
        if ([string]::IsNullOrWhiteSpace($remuxMessage)) {
            $remuxMessage = "ffmpeg exited with code $exitCode."
        }

        $hevcMessage = ''

        if ($null -eq $hevcNvencAvailable) {
            Write-Host '换壳失败，正在检查 NVIDIA HEVC 编码器 hevc_nvenc……' -ForegroundColor Yellow
            Add-RunLogLine -Path $runLog -Message '换壳失败，检查 hevc_nvenc。'
            $hevcNvencAvailable = Test-NvidiaHevcEncoderAvailable
        }

        if ($hevcNvencAvailable) {
            Write-Host '换壳失败，改用 NVIDIA HEVC/H.265 转码（hevc_nvenc）。' -ForegroundColor Yellow
            Add-RunLogLine -Path $runLog -Message "换壳失败，开始 NVIDIA HEVC 转码 [$index / $total] $source"

            $transcodeArguments = New-GpuHevcTranscodeArguments -InputPath $source -OutputPath $output
            $transcodeResult = Invoke-FfmpegWithHeartbeat -Arguments $transcodeArguments -RunLog $runLog -OutputPath $output

            if ($transcodeResult.ExitCode -eq 0 -and (Test-Path -LiteralPath $output -PathType Leaf)) {
                $record = New-RemuxLogRecord -Status 'Success' -Source $source -Output $output -Message '换壳失败后已使用 NVIDIA HEVC NVENC 转码。'
                $allRecords.Add($record) | Out-Null
                $successRecords.Add($record) | Out-Null
                Write-Host "GPU HEVC 转码完成：用时 $($transcodeResult.Elapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Green
                Add-RunLogLine -Path $runLog -Message "GPU HEVC 转码完成 [$index / $total] 用时 $($transcodeResult.Elapsed.ToString('hh\:mm\:ss'))"
                continue
            }

            if (Test-Path -LiteralPath $output -PathType Leaf) {
                Remove-Item -LiteralPath $output -Force
            }

            $transcodeMessage = Format-ProcessMessage -Lines @($transcodeResult.Output)
            if ([string]::IsNullOrWhiteSpace($transcodeMessage)) {
                $transcodeMessage = "ffmpeg hevc_nvenc exited with code $($transcodeResult.ExitCode)."
            }

            $hevcMessage = "GPU HEVC 转码失败：$transcodeMessage"
        }
        else {
            $hevcMessage = '未检测到 hevc_nvenc。'
        }

        if ($null -eq $h264NvencAvailable) {
            Write-Host '正在检查 NVIDIA H.264 编码器 h264_nvenc……' -ForegroundColor Yellow
            Add-RunLogLine -Path $runLog -Message '检查 h264_nvenc。'
            $h264NvencAvailable = Test-NvidiaH264EncoderAvailable
        }

        if ($h264NvencAvailable) {
            Write-Host '改用 NVIDIA H.264 转码（h264_nvenc）。' -ForegroundColor Yellow
            Add-RunLogLine -Path $runLog -Message "开始 NVIDIA H.264 转码 [$index / $total] $source"

            $h264Arguments = New-GpuH264TranscodeArguments -InputPath $source -OutputPath $output
            $h264Result = Invoke-FfmpegWithHeartbeat -Arguments $h264Arguments -RunLog $runLog -OutputPath $output

            if ($h264Result.ExitCode -eq 0 -and (Test-Path -LiteralPath $output -PathType Leaf)) {
                $record = New-RemuxLogRecord -Status 'Success' -Source $source -Output $output -Message '换壳/HEVC 失败后已使用 NVIDIA H.264 NVENC 转码。'
                $allRecords.Add($record) | Out-Null
                $successRecords.Add($record) | Out-Null
                Write-Host "GPU H.264 转码完成：用时 $($h264Result.Elapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Green
                Add-RunLogLine -Path $runLog -Message "GPU H.264 转码完成 [$index / $total] 用时 $($h264Result.Elapsed.ToString('hh\:mm\:ss'))"
                continue
            }

            if (Test-Path -LiteralPath $output -PathType Leaf) {
                Remove-Item -LiteralPath $output -Force
            }

            $h264Message = Format-ProcessMessage -Lines @($h264Result.Output)
            if ([string]::IsNullOrWhiteSpace($h264Message)) {
                $h264Message = "ffmpeg h264_nvenc exited with code $($h264Result.ExitCode)."
            }

            $message = "换壳失败：$remuxMessage；$hevcMessage；GPU H.264 转码失败：$h264Message"
        }
        else {
            $message = "换壳失败：$remuxMessage；$hevcMessage；未检测到 h264_nvenc，按要求不使用 CPU 视频转码。"
        }

        $record = New-RemuxLogRecord -Status 'Failed' -Source $source -Output $output -Message $message
        $allRecords.Add($record) | Out-Null
        $failedRecords.Add($record) | Out-Null
        Write-Host "失败：$message" -ForegroundColor Red
        Add-RunLogLine -Path $runLog -Message "失败 [$index / $total] $message"
    }

    Write-Progress -Activity '正在换壳视频' -Completed
    Add-RunLogLine -Path $runLog -Message "结束。成功：$($successRecords.Count)，失败：$($failedRecords.Count)，跳过：$(($allRecords | Where-Object { $_.Status -eq 'SkippedExists' }).Count)"

    Export-RemuxRecords -Records $allRecords.ToArray() -Path $allLog
    Export-RemuxRecords -Records $successRecords.ToArray() -Path $successLog
    Export-RemuxRecords -Records $failedRecords.ToArray() -Path $failedLog

    return [pscustomobject]@{
        Total      = $total
        Success    = $successRecords.Count
        Failed     = $failedRecords.Count
        Skipped    = ($allRecords | Where-Object { $_.Status -eq 'SkippedExists' }).Count
        AllLog     = $allLog
        SuccessLog = $successLog
        FailedLog  = $failedLog
        RunLog     = $runLog
    }
}

function Get-CleanupCandidates {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SuccessLogPath,

        [switch]$VerifyMp4
    )

    if (-not (Test-Path -LiteralPath $SuccessLogPath -PathType Leaf)) {
        throw "成功日志不存在：$SuccessLogPath"
    }

    $records = @(Import-Csv -LiteralPath $SuccessLogPath)
    $candidates = New-Object System.Collections.Generic.List[object]

    foreach ($record in $records) {
        if ($record.Status -ne 'Success') {
            continue
        }

        if ($record.Extension -notin @('.ts', '.avi', '.mov')) {
            continue
        }

        if (-not (Test-Path -LiteralPath $record.Source -PathType Leaf)) {
            continue
        }

        if (-not (Test-Path -LiteralPath $record.Output -PathType Leaf)) {
            continue
        }

        if ($VerifyMp4 -and -not (Test-Mp4Readable -Path $record.Output)) {
            continue
        }

        $candidates.Add($record) | Out-Null
    }

    return $candidates.ToArray()
}

function Invoke-OriginalCleanup {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SuccessLogPath,

        [switch]$Delete
    )

    if ($Delete -and -not (Test-ToolAvailable -Name 'ffprobe')) {
        throw '没有在 PATH 中找到 ffprobe。清理原始文件前需要用 ffprobe 再检查 MP4 是否可读。'
    }

    $candidates = @(Get-CleanupCandidates -SuccessLogPath $SuccessLogPath -VerifyMp4:$Delete)

    if ($candidates.Count -eq 0) {
        Write-Host '没有可清理的原始文件。' -ForegroundColor Yellow
        return [pscustomobject]@{ Count = 0; Deleted = 0 }
    }

    Write-Host ''
    Write-Host "可清理的原始文件（TS/AVI/MOV）：$($candidates.Count) 个" -ForegroundColor Cyan
    $candidates | Select-Object -First 20 | ForEach-Object {
        Write-Host "  $($_.Source)"
    }

    if ($candidates.Count -gt 20) {
        Write-Host "  ……还有 $($candidates.Count - 20) 个"
    }

    if (-not $Delete) {
        return [pscustomobject]@{ Count = $candidates.Count; Deleted = 0 }
    }

    $deleted = 0
    foreach ($candidate in $candidates) {
        Remove-Item -LiteralPath $candidate.Source -Force
        $deleted++
    }

    return [pscustomobject]@{ Count = $candidates.Count; Deleted = $deleted }
}

function Get-Mp4Candidates {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        throw "根目录不存在：$Root"
    }

    return @(
        Get-ChildItem -LiteralPath $Root -Recurse -File -Filter '*.mp4' |
            Sort-Object FullName
    )
}

function Get-FixedMp4OutputPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputPath
    )

    $directory = [System.IO.Path]::GetDirectoryName($InputPath)
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($InputPath)
    return (Join-Path $directory ($baseName + '.fixed.mp4'))
}

function New-Mp4RepairCopyArguments {
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputPath,

        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    return @(
        '-hide_banner',
        '-nostdin',
        '-y',
        '-err_detect',
        'ignore_err',
        '-fflags',
        '+genpts',
        '-i',
        $InputPath,
        '-map',
        '0',
        '-c',
        'copy',
        '-movflags',
        '+faststart',
        $OutputPath
    )
}

function New-Mp4ValidationRecord {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Status,

        [Parameter(Mandatory = $true)]
        [string]$Source,

        [string]$Message = ''
    )

    return [pscustomobject]@{
        Time    = (Get-Date).ToString('s')
        Status  = $Status
        Source  = $Source
        Message = $Message
    }
}

function Invoke-NativeCapture {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $oldPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'

    try {
        $output = @(& $FilePath @Arguments 2>&1 | ForEach-Object { $_.ToString() })
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $oldPreference
    }

    return [pscustomobject]@{
        ExitCode = $exitCode
        Output   = $output
    }
}

function Export-ValidationRecords {
    param(
        [AllowEmptyCollection()]
        [Parameter(Mandatory = $true)]
        [object[]]$Records,

        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if ($Records.Count -eq 0) {
        'Time,Status,Source,Message' | Set-Content -LiteralPath $Path -Encoding UTF8
        return
    }

    $Records | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
}

function Test-Mp4Health {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return (New-Mp4ValidationRecord -Status 'FAIL' -Source $Path -Message '文件不存在。')
    }

    if (-not (Test-ToolAvailable -Name 'ffprobe') -or -not (Test-ToolAvailable -Name 'ffmpeg')) {
        return (New-Mp4ValidationRecord -Status 'FAIL' -Source $Path -Message '没有找到 ffprobe 或 ffmpeg。')
    }

    $issues = New-Object System.Collections.Generic.List[string]
    $status = 'OK'
    $probeResult = Invoke-NativeCapture -FilePath 'ffprobe' -Arguments @('-v', 'error', '-show_entries', 'format=duration:stream=index,codec_type,start_time,duration', '-of', 'json', $Path)
    $probeJson = @($probeResult.Output)

    if ($probeResult.ExitCode -ne 0) {
        return (New-Mp4ValidationRecord -Status 'FAIL' -Source $Path -Message "ffprobe 打不开：$(Format-ProcessMessage -Lines $probeJson)")
    }

    try {
        $probe = ($probeJson -join "`n") | ConvertFrom-Json
    }
    catch {
        return (New-Mp4ValidationRecord -Status 'FAIL' -Source $Path -Message "ffprobe 输出无法解析：$($_.Exception.Message)")
    }

    $streams = @($probe.streams)
    $video = @($streams | Where-Object { $_.codec_type -eq 'video' } | Select-Object -First 1)
    $audio = @($streams | Where-Object { $_.codec_type -eq 'audio' } | Select-Object -First 1)

    if ($video.Count -eq 0) {
        return (New-Mp4ValidationRecord -Status 'FAIL' -Source $Path -Message '没有视频流。')
    }

    $duration = 0.0
    if ($probe.format -and $probe.format.duration) {
        [double]::TryParse([string]$probe.format.duration, [ref]$duration) | Out-Null
    }

    if ($duration -le 0) {
        $status = 'WARN'
        $issues.Add('没有有效总时长。') | Out-Null
    }

    $decodeResult = Invoke-NativeCapture -FilePath 'ffmpeg' -Arguments @('-v', 'warning', '-nostdin', '-i', $Path, '-t', '3', '-map', '0:v:0', '-f', 'null', '-')
    if ($decodeResult.ExitCode -ne 0) {
        return (New-Mp4ValidationRecord -Status 'FAIL' -Source $Path -Message "开头解码失败：$(Format-ProcessMessage -Lines $decodeResult.Output)")
    }

    if ((@($decodeResult.Output) -join ' ') -match 'non monoton|DTS|PTS|timestamp') {
        $status = 'WARN'
        $issues.Add('解码时出现时间戳/DTS/PTS 警告。') | Out-Null
    }

    if ($duration -gt 6) {
        foreach ($ratio in @(0.1, 0.5, 0.9)) {
            $seek = [Math]::Max(0, [Math]::Floor($duration * $ratio))
            $seekResult = Invoke-NativeCapture -FilePath 'ffmpeg' -Arguments @('-v', 'warning', '-nostdin', '-ss', ([string]$seek), '-i', $Path, '-t', '1', '-map', '0:v:0', '-f', 'null', '-')
            if ($seekResult.ExitCode -ne 0) {
                $status = 'WARN'
                $issues.Add("快进到 $([int]($ratio * 100))% 位置解码失败。") | Out-Null
            }
            elseif ((@($seekResult.Output) -join ' ') -match 'non monoton|DTS|PTS|timestamp') {
                $status = 'WARN'
                $issues.Add("快进到 $([int]($ratio * 100))% 位置出现时间戳警告。") | Out-Null
            }
        }
    }

    if ($audio.Count -gt 0) {
        $videoStart = 0.0
        $audioStart = 0.0
        $videoDuration = 0.0
        $audioDuration = 0.0
        [double]::TryParse([string]$video[0].start_time, [ref]$videoStart) | Out-Null
        [double]::TryParse([string]$audio[0].start_time, [ref]$audioStart) | Out-Null
        [double]::TryParse([string]$video[0].duration, [ref]$videoDuration) | Out-Null
        [double]::TryParse([string]$audio[0].duration, [ref]$audioDuration) | Out-Null

        if ([Math]::Abs($videoStart - $audioStart) -gt 1.0) {
            $status = 'WARN'
            $issues.Add("音视频起始时间相差超过 1 秒。") | Out-Null
        }

        if ($videoDuration -gt 0 -and $audioDuration -gt 0 -and [Math]::Abs($videoDuration - $audioDuration) -gt 1.0) {
            $status = 'WARN'
            $issues.Add("音视频时长相差超过 1 秒。") | Out-Null
        }
    }

    $message = '基本正常。'
    if ($issues.Count -gt 0) {
        $message = ($issues.ToArray() -join ' ')
    }

    return (New-Mp4ValidationRecord -Status $status -Source $Path -Message $message)
}

function Invoke-Mp4ValidationBatch {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Candidates,

        [ValidateRange(1, 16)]
        [int]$ThrottleLimit = 4
    )

    $logDirectory = Get-LogDirectory
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $validationLog = Join-Path $logDirectory "validation-$stamp.csv"
    $records = New-Object System.Collections.Generic.List[object]
    $total = $Candidates.Count
    $started = 0
    $completed = 0
    $ok = 0
    $warn = 0
    $fail = 0
    $jobs = @()
    $scriptPath = $Script:VideoTuiScriptPath

    if ([string]::IsNullOrWhiteSpace($scriptPath) -or -not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        throw '无法定位当前脚本路径，不能启动并行检测任务。'
    }

    Write-Host "MP4 检测并行数：$ThrottleLimit" -ForegroundColor Cyan

    while ($completed -lt $total) {
        while ($started -lt $total -and $jobs.Count -lt $ThrottleLimit) {
            $candidate = $Candidates[$started]
            $started++

            Write-Host "启动检测 [$started / $total]：$($candidate.FullName)" -ForegroundColor DarkGray

            $job = Start-Job -ScriptBlock {
                param($ScriptPath, $Path)
                . $ScriptPath
                Test-Mp4Health -Path $Path
            } -ArgumentList $scriptPath, $candidate.FullName

            $job | Add-Member -NotePropertyName SourcePath -NotePropertyValue $candidate.FullName
            $jobs = @($jobs + $job)
        }

        $doneJobs = @(Wait-Job -Job $jobs -Any -Timeout 1)
        if ($doneJobs.Count -eq 0) {
            Write-Progress -Activity '正在并行检测 MP4' -Status "已完成 $completed / $total" -PercentComplete (($completed / [Math]::Max($total, 1)) * 100)
            continue
        }

        foreach ($doneJob in $doneJobs) {
            try {
                $jobRecords = @(Receive-Job -Job $doneJob -ErrorAction Stop)
            }
            catch {
                $jobRecords = @((New-Mp4ValidationRecord -Status 'FAIL' -Source $doneJob.SourcePath -Message "检测任务失败：$($_.Exception.Message)"))
            }

            if ($jobRecords.Count -eq 0) {
                $jobRecords = @((New-Mp4ValidationRecord -Status 'FAIL' -Source $doneJob.SourcePath -Message '检测任务没有返回结果。'))
            }

            foreach ($record in $jobRecords) {
                $records.Add($record) | Out-Null
                switch ($record.Status) {
                    'OK' { $ok++ }
                    'WARN' { $warn++ }
                    default { $fail++ }
                }

                $completed++
                Write-Host "完成 [$completed / $total] $($record.Status)：$($record.Source)"
                Write-Host "  $($record.Message)"
            }

            Remove-Job -Job $doneJob -Force
            $jobs = @($jobs | Where-Object { $_.Id -ne $doneJob.Id })

            Write-Progress -Activity '正在并行检测 MP4' -Status "已完成 $completed / $total，OK $ok，WARN $warn，FAIL $fail" -PercentComplete (($completed / [Math]::Max($total, 1)) * 100)
        }
    }

    Write-Progress -Activity '正在并行检测 MP4' -Completed

    Export-ValidationRecords -Records $records.ToArray() -Path $validationLog

    return [pscustomobject]@{
        Total         = $total
        OK            = $ok
        Warn          = $warn
        Fail          = $fail
        ValidationLog = $validationLog
    }
}

function Export-RepairRecords {
    param(
        [AllowEmptyCollection()]
        [Parameter(Mandatory = $true)]
        [object[]]$Records,

        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if ($Records.Count -eq 0) {
        'Time,Status,Source,Output,Message' | Set-Content -LiteralPath $Path -Encoding UTF8
        return
    }

    $Records | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
}

function New-RepairRecord {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Status,

        [Parameter(Mandatory = $true)]
        [string]$Source,

        [Parameter(Mandatory = $true)]
        [string]$Output,

        [string]$Message = ''
    )

    return [pscustomobject]@{
        Time    = (Get-Date).ToString('s')
        Status  = $Status
        Source  = $Source
        Output  = $Output
        Message = $Message
    }
}

function Invoke-Mp4RepairBatch {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ValidationLogPath
    )

    if (-not (Test-Path -LiteralPath $ValidationLogPath -PathType Leaf)) {
        throw "检测日志不存在：$ValidationLogPath"
    }

    if (-not (Test-ToolAvailable -Name 'ffmpeg')) {
        throw '没有在 PATH 中找到 ffmpeg。'
    }

    $records = @(Import-Csv -LiteralPath $ValidationLogPath | Where-Object { $_.Status -ne 'OK' })
    $logDirectory = Get-LogDirectory
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $repairLog = Join-Path $logDirectory "repair-$stamp.csv"
    $runLog = Join-Path $logDirectory "repair-run-$stamp.log"
    $repairRecords = New-Object System.Collections.Generic.List[object]
    $hevcNvencAvailable = $null
    $h264NvencAvailable = $null
    $total = $records.Count
    $index = 0

    foreach ($record in $records) {
        $index++
        $source = $record.Source
        $output = Get-FixedMp4OutputPath -InputPath $source

        Write-Host ''
        Write-Host "正在修复 MP4 [$index / $total]" -ForegroundColor Cyan
        Write-Host "原文件：$source"
        Write-Host "修复输出：$output"

        if (Test-Path -LiteralPath $output -PathType Leaf) {
            $repairRecords.Add((New-RepairRecord -Status 'SkippedExists' -Source $source -Output $output -Message '修复输出已存在。')) | Out-Null
            continue
        }

        $copyResult = Invoke-FfmpegWithHeartbeat -Arguments (New-Mp4RepairCopyArguments -InputPath $source -OutputPath $output) -RunLog $runLog -OutputPath $output
        if ($copyResult.ExitCode -eq 0 -and (Test-Path -LiteralPath $output -PathType Leaf)) {
            $repairRecords.Add((New-RepairRecord -Status 'Success' -Source $source -Output $output -Message '已重新封装修复。')) | Out-Null
            continue
        }

        if (Test-Path -LiteralPath $output -PathType Leaf) {
            Remove-Item -LiteralPath $output -Force
        }

        if ($null -eq $hevcNvencAvailable) {
            $hevcNvencAvailable = Test-NvidiaHevcEncoderAvailable
        }

        if ($hevcNvencAvailable) {
            $hevcResult = Invoke-FfmpegWithHeartbeat -Arguments (New-GpuHevcTranscodeArguments -InputPath $source -OutputPath $output) -RunLog $runLog -OutputPath $output
            if ($hevcResult.ExitCode -eq 0 -and (Test-Path -LiteralPath $output -PathType Leaf)) {
                $repairRecords.Add((New-RepairRecord -Status 'Success' -Source $source -Output $output -Message '重新封装失败后已用 NVIDIA HEVC NVENC 修复。')) | Out-Null
                continue
            }

            if (Test-Path -LiteralPath $output -PathType Leaf) {
                Remove-Item -LiteralPath $output -Force
            }
        }

        if ($null -eq $h264NvencAvailable) {
            $h264NvencAvailable = Test-NvidiaH264EncoderAvailable
        }

        if ($h264NvencAvailable) {
            $h264Result = Invoke-FfmpegWithHeartbeat -Arguments (New-GpuH264TranscodeArguments -InputPath $source -OutputPath $output) -RunLog $runLog -OutputPath $output
            if ($h264Result.ExitCode -eq 0 -and (Test-Path -LiteralPath $output -PathType Leaf)) {
                $repairRecords.Add((New-RepairRecord -Status 'Success' -Source $source -Output $output -Message 'HEVC 修复失败后已用 NVIDIA H.264 NVENC 修复。')) | Out-Null
                continue
            }

            if (Test-Path -LiteralPath $output -PathType Leaf) {
                Remove-Item -LiteralPath $output -Force
            }
        }

        $repairRecords.Add((New-RepairRecord -Status 'Failed' -Source $source -Output $output -Message '重新封装、HEVC、H.264 均修复失败。')) | Out-Null
    }

    Export-RepairRecords -Records $repairRecords.ToArray() -Path $repairLog

    return [pscustomobject]@{
        Total     = $total
        Success   = @($repairRecords | Where-Object { $_.Status -eq 'Success' }).Count
        Failed    = @($repairRecords | Where-Object { $_.Status -eq 'Failed' }).Count
        Skipped   = @($repairRecords | Where-Object { $_.Status -eq 'SkippedExists' }).Count
        RepairLog = $repairLog
        RunLog    = $runLog
    }
}

function Get-RepairedMp4CleanupCandidates {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepairLogPath,

        [switch]$VerifyMp4
    )

    if (-not (Test-Path -LiteralPath $RepairLogPath -PathType Leaf)) {
        throw "修复日志不存在：$RepairLogPath"
    }

    $records = @(Import-Csv -LiteralPath $RepairLogPath)
    $candidates = New-Object System.Collections.Generic.List[object]

    foreach ($record in $records) {
        if ($record.Status -ne 'Success') {
            continue
        }

        if (-not (Test-Path -LiteralPath $record.Source -PathType Leaf)) {
            continue
        }

        if (-not (Test-Path -LiteralPath $record.Output -PathType Leaf)) {
            continue
        }

        if ($VerifyMp4 -and -not (Test-Mp4Readable -Path $record.Output)) {
            continue
        }

        $candidates.Add($record) | Out-Null
    }

    return $candidates.ToArray()
}

function Invoke-RepairedMp4Cleanup {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepairLogPath,

        [switch]$Delete
    )

    if ($Delete -and -not (Test-ToolAvailable -Name 'ffprobe')) {
        throw '没有在 PATH 中找到 ffprobe。删除原 MP4 前需要检查 fixed MP4 是否可读。'
    }

    $candidates = @(Get-RepairedMp4CleanupCandidates -RepairLogPath $RepairLogPath -VerifyMp4:$Delete)

    if ($candidates.Count -eq 0) {
        Write-Host '没有可删除的已修复原 MP4。' -ForegroundColor Yellow
        return [pscustomobject]@{ Count = 0; Deleted = 0 }
    }

    Write-Host ''
    Write-Host "可删除的已修复原 MP4：$($candidates.Count) 个" -ForegroundColor Cyan
    $candidates | Select-Object -First 20 | ForEach-Object {
        Write-Host "  $($_.Source)"
    }

    if ($candidates.Count -gt 20) {
        Write-Host "  ……还有 $($candidates.Count - 20) 个"
    }

    if (-not $Delete) {
        return [pscustomobject]@{ Count = $candidates.Count; Deleted = 0 }
    }

    $deleted = 0
    foreach ($candidate in $candidates) {
        Remove-Item -LiteralPath $candidate.Source -Force
        $deleted++
    }

    return [pscustomobject]@{ Count = $candidates.Count; Deleted = $deleted }
}

function Pause-Tui {
    Write-Host ''
    Write-Host '按 ESC 返回菜单' -ForegroundColor DarkGray
    do {
        $key = [Console]::ReadKey($true)
    } until ($key.Key -eq [ConsoleKey]::Escape)
}

function Show-TuiHeader {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$State
    )

    Clear-Host
    Write-Host '视频批量换壳工具' -ForegroundColor Cyan
    Write-Host '================'
    Write-Host "根目录：$($State.Root)"
    Write-Host "已扫描文件：$($State.Candidates.Count)"
    Write-Host "MP4 检测并行数：$($State.ValidationParallelism)"

    if ($State.LastSuccessLog) {
        Write-Host "最近成功日志：$($State.LastSuccessLog)"
    }

    if ($State.LastValidationLog) {
        Write-Host "最近检测日志：$($State.LastValidationLog)"
    }

    if ($State.LastRepairLog) {
        Write-Host "最近修复日志：$($State.LastRepairLog)"
    }

    Write-Host ''
    Write-Host '[1] 选择视频根目录'
    Write-Host '[2] 扫描 .ts、.avi 和 .mov 文件'
    Write-Host '[3] 开始处理为 .mp4（先换壳；失败后用 NVIDIA HEVC 转码）'
    Write-Host '[4] 查看最近失败记录'
    Write-Host '[5] 预览可删除的原始文件（TS/AVI/MOV）'
    Write-Host '[6] 删除已成功换壳的原始文件（TS/AVI/MOV）'
    Write-Host '[7] 检测所有 MP4'
    Write-Host '[8] 修复检测有问题的 MP4'
    Write-Host '[9] 删除已成功修复的原 MP4'
    Write-Host '[S] 设置 MP4 检测并行数'
    Write-Host '[Q] 退出'
    Write-Host ''
}

function Show-LatestFailures {
    param(
        [string]$FailedLog
    )

    if ([string]::IsNullOrWhiteSpace($FailedLog)) {
        $FailedLog = Get-LatestLogPath -Pattern 'converted-failed-*.csv'
    }

    if ([string]::IsNullOrWhiteSpace($FailedLog) -or -not (Test-Path -LiteralPath $FailedLog -PathType Leaf)) {
        Write-Host '还没有失败日志。' -ForegroundColor Yellow
        return
    }

    $failures = @(Import-Csv -LiteralPath $FailedLog)
    if ($failures.Count -eq 0) {
        Write-Host '最近失败日志里没有失败记录。' -ForegroundColor Green
        return
    }

    Write-Host "失败日志：$FailedLog" -ForegroundColor Cyan
    $failures | Select-Object -First 20 | ForEach-Object {
        Write-Host ''
        Write-Host $_.Source -ForegroundColor Yellow
        Write-Host $_.Message
    }

    if ($failures.Count -gt 20) {
        Write-Host ''
        Write-Host "这里只显示前 20 条，共 $($failures.Count) 条失败记录。"
    }
}

function Start-VideoRemuxTui {
    param(
        [string]$InitialRoot = (Get-Location).Path
    )

    $state = @{
        Root           = $InitialRoot
        Candidates     = @()
        LastAllLog     = $null
        LastSuccessLog = $null
        LastFailedLog  = $null
        LastValidationLog = $null
        LastRepairLog  = $null
        ValidationParallelism = 4
    }

    while ($true) {
        Show-TuiHeader -State $state
        $choice = Read-Host '请选择'

        switch ($choice.ToUpperInvariant()) {
            '1' {
                Write-Host '将打开文件夹选择窗口；如果没有弹出，可以在后面手动粘贴路径。' -ForegroundColor Cyan
                $newRoot = Select-RootFolder -InitialPath $state.Root
                if ([string]::IsNullOrWhiteSpace($newRoot)) {
                    $newRoot = Read-Host '视频根目录（直接回车取消）'
                }

                if ([string]::IsNullOrWhiteSpace($newRoot)) {
                    Write-Host '已取消。'
                    Pause-Tui
                    continue
                }

                if (Test-Path -LiteralPath $newRoot -PathType Container) {
                    $state.Root = (Resolve-Path -LiteralPath $newRoot).Path
                    $state.Candidates = @()
                    Write-Host "根目录已设置为：$($state.Root)" -ForegroundColor Green
                }
                else {
                    Write-Host "文件夹不存在：$newRoot" -ForegroundColor Red
                }
                Pause-Tui
            }

            '2' {
                Write-Host '正在递归扫描，请稍等；文件很多时可能需要一会儿……' -ForegroundColor Cyan
                $state.Candidates = @(Get-VideoRemuxCandidates -Root $state.Root)
                Write-Host "找到 $($state.Candidates.Count) 个 .ts/.avi/.mov 文件。" -ForegroundColor Green
                Pause-Tui
            }

            '3' {
                $ready = Test-RemuxCandidatesReady -Candidates $state.Candidates
                if (-not $ready.Ready) {
                    Write-Host $ready.Message -ForegroundColor Yellow
                    Pause-Tui
                    continue
                }

                Write-Host "开始处理 $($state.Candidates.Count) 个文件。先尝试换壳；失败后只用 NVIDIA HEVC 转码，不用 CPU 视频转码。已有同名 .mp4 会跳过。" -ForegroundColor Cyan

                try {
                    $summary = Invoke-VideoRemuxBatch -Candidates $state.Candidates
                }
                catch {
                    Write-Host ''
                    Write-Host "无法开始换壳：$($_.Exception.Message)" -ForegroundColor Red
                    Pause-Tui
                    continue
                }

                $state.LastAllLog = $summary.AllLog
                $state.LastSuccessLog = $summary.SuccessLog
                $state.LastFailedLog = $summary.FailedLog

                Write-Host ''
                Write-Host "完成。成功：$($summary.Success)，失败：$($summary.Failed)，跳过：$($summary.Skipped)。" -ForegroundColor Green
                Write-Host "完整日志：$($summary.AllLog)"
                Write-Host "成功日志：$($summary.SuccessLog)"
                Write-Host "失败日志：$($summary.FailedLog)"
                Write-Host "运行日志：$($summary.RunLog)"
                Pause-Tui
            }

            '4' {
                Show-LatestFailures -FailedLog $state.LastFailedLog
                Pause-Tui
            }

            '5' {
                $successLog = $state.LastSuccessLog
                if ([string]::IsNullOrWhiteSpace($successLog)) {
                    $successLog = Get-LatestLogPath -Pattern 'converted-success-*.csv'
                }

                if ([string]::IsNullOrWhiteSpace($successLog)) {
                    Write-Host '还没有成功日志。' -ForegroundColor Yellow
                    Pause-Tui
                    continue
                }

                Write-Host "使用成功日志：$successLog"
                Invoke-OriginalCleanup -SuccessLogPath $successLog | Out-Null
                Pause-Tui
            }

            '6' {
                $successLog = $state.LastSuccessLog
                if ([string]::IsNullOrWhiteSpace($successLog)) {
                    $successLog = Get-LatestLogPath -Pattern 'converted-success-*.csv'
                }

                if ([string]::IsNullOrWhiteSpace($successLog)) {
                    Write-Host '还没有成功日志。' -ForegroundColor Yellow
                    Pause-Tui
                    continue
                }

                Write-Host "使用成功日志：$successLog" -ForegroundColor Cyan
                Invoke-OriginalCleanup -SuccessLogPath $successLog | Out-Null
                Write-Host ''
                Write-Host '删除只针对这份日志里状态为 Success 的原始 TS/AVI/MOV；失败和跳过的记录不会删除。' -ForegroundColor Yellow
                $answer = Read-Host '输入 DELETE_ORIGINALS 永久删除这些原始文件'
                if ($answer -ne 'DELETE_ORIGINALS') {
                    Write-Host '已取消。'
                    Pause-Tui
                    continue
                }

                $cleanup = Invoke-OriginalCleanup -SuccessLogPath $successLog -Delete
                Write-Host "已删除 $($cleanup.Deleted) 个原始文件。" -ForegroundColor Green
                Pause-Tui
            }

            '7' {
                Write-Host '正在递归扫描所有 .mp4 文件，请稍等……' -ForegroundColor Cyan
                $mp4Candidates = @(Get-Mp4Candidates -Root $state.Root)

                if ($mp4Candidates.Count -eq 0) {
                    Write-Host '没有找到 .mp4 文件。' -ForegroundColor Yellow
                    Pause-Tui
                    continue
                }

                $summary = Invoke-Mp4ValidationBatch -Candidates $mp4Candidates -ThrottleLimit $state.ValidationParallelism
                $state.LastValidationLog = $summary.ValidationLog

                Write-Host ''
                Write-Host "检测完成。OK：$($summary.OK)，WARN：$($summary.Warn)，FAIL：$($summary.Fail)。" -ForegroundColor Green
                Write-Host "检测日志：$($summary.ValidationLog)"
                Pause-Tui
            }

            '8' {
                $validationLog = $state.LastValidationLog
                if ([string]::IsNullOrWhiteSpace($validationLog)) {
                    $validationLog = Get-LatestLogPath -Pattern 'validation-*.csv'
                }

                if ([string]::IsNullOrWhiteSpace($validationLog)) {
                    Write-Host '还没有检测日志。请先选择 [7] 检测所有 MP4。' -ForegroundColor Yellow
                    Pause-Tui
                    continue
                }

                Write-Host "使用检测日志：$validationLog" -ForegroundColor Cyan
                Write-Host '修复会生成 .fixed.mp4，不会覆盖原文件。' -ForegroundColor Yellow
                $answer = Read-Host '输入 REPAIR_MP4 开始修复 WARN/FAIL 文件'
                if ($answer -ne 'REPAIR_MP4') {
                    Write-Host '已取消。'
                    Pause-Tui
                    continue
                }

                $summary = Invoke-Mp4RepairBatch -ValidationLogPath $validationLog
                $state.LastRepairLog = $summary.RepairLog

                Write-Host ''
                Write-Host "修复完成。成功：$($summary.Success)，失败：$($summary.Failed)，跳过：$($summary.Skipped)。" -ForegroundColor Green
                Write-Host "修复日志：$($summary.RepairLog)"
                Write-Host "运行日志：$($summary.RunLog)"
                Pause-Tui
            }

            '9' {
                $repairLog = $state.LastRepairLog
                if ([string]::IsNullOrWhiteSpace($repairLog)) {
                    $repairLog = Get-LatestLogPath -Pattern 'repair-*.csv'
                }

                if ([string]::IsNullOrWhiteSpace($repairLog)) {
                    Write-Host '还没有修复日志。' -ForegroundColor Yellow
                    Pause-Tui
                    continue
                }

                Write-Host "使用修复日志：$repairLog" -ForegroundColor Cyan
                Invoke-RepairedMp4Cleanup -RepairLogPath $repairLog | Out-Null
                Write-Host ''
                Write-Host '删除只针对修复日志中状态为 Success，且 .fixed.mp4 可读的原 MP4。' -ForegroundColor Yellow
                $answer = Read-Host '输入 DELETE_REPAIRED_ORIGINALS 永久删除这些原 MP4'
                if ($answer -ne 'DELETE_REPAIRED_ORIGINALS') {
                    Write-Host '已取消。'
                    Pause-Tui
                    continue
                }

                $cleanup = Invoke-RepairedMp4Cleanup -RepairLogPath $repairLog -Delete
                Write-Host "已删除 $($cleanup.Deleted) 个原 MP4。" -ForegroundColor Green
                Pause-Tui
            }

            'S' {
                $value = Read-Host '请输入 MP4 检测并行数（1-16，推荐 4）'
                $parallelism = 0

                if (-not [int]::TryParse($value, [ref]$parallelism) -or $parallelism -lt 1 -or $parallelism -gt 16) {
                    Write-Host '输入无效，请输入 1 到 16 之间的数字。' -ForegroundColor Yellow
                    Pause-Tui
                    continue
                }

                $state.ValidationParallelism = $parallelism
                Write-Host "MP4 检测并行数已设置为：$parallelism" -ForegroundColor Green
                Pause-Tui
            }

            'Q' {
                return
            }

            default {
                Write-Host '无效选择。' -ForegroundColor Yellow
                Pause-Tui
            }
        }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    Start-VideoRemuxTui -InitialRoot $Root
}
