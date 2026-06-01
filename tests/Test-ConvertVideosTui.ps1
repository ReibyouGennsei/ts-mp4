$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$ScriptUnderTest = Join-Path $Root 'outputs\Convert-Videos-TUI.ps1'
$LauncherUnderTest = Join-Path $Root 'outputs\启动视频转换工具.cmd'

if (-not (Test-Path -LiteralPath $ScriptUnderTest)) {
    throw "Missing script under test: $ScriptUnderTest"
}

. $ScriptUnderTest

$script:Failures = 0

function Assert-Equal {
    param(
        [string]$Name,
        $Actual,
        $Expected
    )

    if ($Actual -ne $Expected) {
        $script:Failures++
        Write-Host "FAIL $Name" -ForegroundColor Red
        Write-Host "  expected: $Expected"
        Write-Host "  actual:   $Actual"
        return
    }

    Write-Host "PASS $Name" -ForegroundColor Green
}

function Assert-True {
    param(
        [string]$Name,
        [bool]$Condition
    )

    if (-not $Condition) {
        $script:Failures++
        Write-Host "FAIL $Name" -ForegroundColor Red
        return
    }

    Write-Host "PASS $Name" -ForegroundColor Green
}

$Temp = Join-Path ([System.IO.Path]::GetTempPath()) ("video-tui-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Temp | Out-Null

try {
    New-Item -ItemType Directory -Path (Join-Path $Temp 'nested') | Out-Null
    New-Item -ItemType File -Path (Join-Path $Temp 'clip.ts') | Out-Null
    New-Item -ItemType File -Path (Join-Path $Temp 'clip.mp4') | Out-Null
    New-Item -ItemType File -Path (Join-Path $Temp 'movie.avi') | Out-Null
    New-Item -ItemType File -Path (Join-Path $Temp 'movie.mp4') | Out-Null
    New-Item -ItemType File -Path (Join-Path $Temp 'nested\part.ts') | Out-Null
    New-Item -ItemType File -Path (Join-Path $Temp 'ignore.mkv') | Out-Null

    Assert-True 'Chinese double-click launcher exists' (Test-Path -LiteralPath $LauncherUnderTest -PathType Leaf)
    $launcherText = Get-Content -LiteralPath $LauncherUnderTest -Raw
    Assert-True 'launcher starts PowerShell script without manual command typing' ($launcherText -like '*Convert-Videos-TUI.ps1*' -and $launcherText -like '*ExecutionPolicy Bypass*')

    $outputPath = Get-Mp4OutputPath -InputPath (Join-Path $Temp 'nested\part.ts')
    Assert-Equal 'output path keeps original folder and basename' $outputPath (Join-Path $Temp 'nested\part.mp4')

    $scan = Get-VideoRemuxCandidates -Root $Temp
    Assert-Equal 'scan returns ts and avi only' $scan.Count 3
    Assert-True 'scan includes nested files' (($scan | Where-Object { $_.FullName -like '*nested*part.ts' }).Count -eq 1)

    $tsArgs = New-RemuxArguments -InputPath (Join-Path $Temp 'clip.ts') -OutputPath (Join-Path $Temp 'clip-out.mp4')
    Assert-True 'ts remux uses stream copy' ($tsArgs -contains '-c' -and $tsArgs -contains 'copy')
    Assert-True 'ts remux uses AAC bitstream filter' ($tsArgs -contains '-bsf:a' -and $tsArgs -contains 'aac_adtstoasc')

    $aviArgs = New-RemuxArguments -InputPath (Join-Path $Temp 'movie.avi') -OutputPath (Join-Path $Temp 'movie-out.mp4')
    Assert-True 'avi remux uses stream copy' ($aviArgs -contains '-c' -and $aviArgs -contains 'copy')
    Assert-True 'avi remux does not force AAC bitstream filter' (-not ($aviArgs -contains 'aac_adtstoasc'))

    $hevcArgs = New-GpuHevcTranscodeArguments -InputPath (Join-Path $Temp 'movie.avi') -OutputPath (Join-Path $Temp 'movie-hevc.mp4')
    Assert-True 'gpu fallback uses CUDA hardware acceleration' ($hevcArgs -contains '-hwaccel' -and $hevcArgs -contains 'cuda')
    Assert-True 'gpu fallback encodes video with HEVC NVENC' ($hevcArgs -contains '-c:v' -and $hevcArgs -contains 'hevc_nvenc')
    Assert-True 'gpu fallback does not use CPU video encoders' (-not ($hevcArgs -contains 'libx264') -and -not ($hevcArgs -contains 'libx265'))
    Assert-True 'gpu fallback converts audio to mp4-compatible aac' ($hevcArgs -contains '-c:a' -and $hevcArgs -contains 'aac')

    $fakeFfmpeg = Join-Path $Temp 'ffmpeg.cmd'
    @(
        '@echo off',
        'echo fake ffmpeg %*',
        'exit /b 0'
    ) | Set-Content -LiteralPath $fakeFfmpeg -Encoding ASCII

    $oldPath = $env:Path
    $env:Path = "$Temp;$oldPath"
    try {
        $runLog = Join-Path $Temp 'run.log'
        $ffmpegResult = Invoke-FfmpegWithHeartbeat -Arguments @('-i', (Join-Path $Temp 'clip.ts'), (Join-Path $Temp 'clip-out.mp4')) -RunLog $runLog -OutputPath (Join-Path $Temp 'clip-out.mp4')
        $runLogText = Get-Content -LiteralPath $runLog -Raw
        Assert-Equal 'ffmpeg runner returns exit code' $ffmpegResult.ExitCode 0
        Assert-True 'ffmpeg runner writes process output to run log' ($runLogText -like '*fake ffmpeg*')
    }
    finally {
        $env:Path = $oldPath
    }

    $fallbackRoot = Join-Path $Temp 'fallback'
    New-Item -ItemType Directory -Path $fallbackRoot | Out-Null
    $fallbackSource = Join-Path $fallbackRoot 'needs-transcode.avi'
    $fallbackOutput = Join-Path $fallbackRoot 'needs-transcode.mp4'
    New-Item -ItemType File -Path $fallbackSource | Out-Null

    @(
        '@echo off',
        'setlocal enabledelayedexpansion',
        'set "last="',
        'set "hascopy="',
        'set "hashevc="',
        'set "isencoders="',
        ':loop',
        'if "%~1"=="" goto done',
        'if "%~1"=="-encoders" set "isencoders=1"',
        'if "%~1"=="copy" set "hascopy=1"',
        'if "%~1"=="hevc_nvenc" set "hashevc=1"',
        'set "last=%~1"',
        'shift',
        'goto loop',
        ':done',
        'if defined isencoders (',
        '  echo V..... hevc_nvenc NVIDIA NVENC hevc encoder',
        '  exit /b 0',
        ')',
        'if defined hascopy (',
        '  echo remux failed',
        '  exit /b 1',
        ')',
        'if defined hashevc (',
        '  echo gpu hevc success',
        '  type nul > "%last%"',
        '  exit /b 0',
        ')',
        'echo unexpected args',
        'exit /b 2'
    ) | Set-Content -LiteralPath $fakeFfmpeg -Encoding ASCII

    $oldPath = $env:Path
    $env:Path = "$Temp;$oldPath"
    try {
        $fallbackSummary = Invoke-VideoRemuxBatch -Candidates @((Get-Item -LiteralPath $fallbackSource))
        $fallbackSuccess = @(Import-Csv -LiteralPath $fallbackSummary.SuccessLog)
        Assert-Equal 'batch fallback succeeds with HEVC NVENC after remux failure' $fallbackSummary.Success 1
        Assert-True 'batch fallback creates mp4 output' (Test-Path -LiteralPath $fallbackOutput -PathType Leaf)
        Assert-True 'batch fallback success log records GPU HEVC transcode' ($fallbackSuccess[0].Message -like '*HEVC*' -and $fallbackSuccess[0].Message -like '*NVENC*')
    }
    finally {
        $env:Path = $oldPath
    }

    $successLog = Join-Path $Temp 'success.csv'
    @(
        [pscustomobject]@{ Time='2026-06-01T00:00:00'; Status='Success'; Source=(Join-Path $Temp 'clip.ts'); Output=(Join-Path $Temp 'clip.mp4'); Extension='.ts'; Message='' },
        [pscustomobject]@{ Time='2026-06-01T00:00:00'; Status='SkippedExists'; Source=(Join-Path $Temp 'nested\part.ts'); Output=(Join-Path $Temp 'nested\part.mp4'); Extension='.ts'; Message='' },
        [pscustomobject]@{ Time='2026-06-01T00:00:00'; Status='Success'; Source=(Join-Path $Temp 'movie.avi'); Output=(Join-Path $Temp 'movie.mp4'); Extension='.avi'; Message='' }
    ) | Export-Csv -NoTypeInformation -Encoding UTF8 -Path $successLog

    $cleanup = @(Get-CleanupCandidates -SuccessLogPath $successLog -VerifyMp4:$false)
    Assert-Equal 'cleanup includes successful ts and avi records' $cleanup.Count 2
    Assert-True 'cleanup excludes skipped existing mp4 records' (($cleanup | Where-Object { $_.Status -eq 'SkippedExists' }).Count -eq 0)
    Assert-True 'cleanup includes avi success records' (@($cleanup | Where-Object { $_.Source -like '*.avi' }).Count -eq 1)

    $cleanupRoot = Join-Path $Temp 'cleanup-many'
    New-Item -ItemType Directory -Path $cleanupRoot | Out-Null
    $ts1 = Join-Path $cleanupRoot 'one.ts'
    $mp41 = Join-Path $cleanupRoot 'one.mp4'
    $ts2 = Join-Path $cleanupRoot 'two.ts'
    $mp42 = Join-Path $cleanupRoot 'two.mp4'
    $avi1 = Join-Path $cleanupRoot 'three.avi'
    $mp43 = Join-Path $cleanupRoot 'three.mp4'
    New-Item -ItemType File -Path $ts1 | Out-Null
    New-Item -ItemType File -Path $mp41 | Out-Null
    New-Item -ItemType File -Path $ts2 | Out-Null
    New-Item -ItemType File -Path $mp42 | Out-Null
    New-Item -ItemType File -Path $avi1 | Out-Null
    New-Item -ItemType File -Path $mp43 | Out-Null

    $multiSuccessLog = Join-Path $cleanupRoot 'success-many.csv'
    @(
        [pscustomobject]@{ Time='2026-06-01T00:00:00'; Status='Success'; Source=$ts1; Output=$mp41; Extension='.ts'; Message='' },
        [pscustomobject]@{ Time='2026-06-01T00:00:00'; Status='Success'; Source=$ts2; Output=$mp42; Extension='.ts'; Message='' },
        [pscustomobject]@{ Time='2026-06-01T00:00:00'; Status='Success'; Source=$avi1; Output=$mp43; Extension='.avi'; Message='' }
    ) | Export-Csv -NoTypeInformation -Encoding UTF8 -Path $multiSuccessLog

    $fakeFfprobe = Join-Path $Temp 'ffprobe.cmd'
    @(
        '@echo off',
        'exit /b 0'
    ) | Set-Content -LiteralPath $fakeFfprobe -Encoding ASCII

    $oldPath = $env:Path
    $env:Path = "$Temp;$oldPath"
    try {
        $multiCleanup = Invoke-OriginalCleanup -SuccessLogPath $multiSuccessLog -Delete
        Assert-Equal 'cleanup delete reports all deleted original files' $multiCleanup.Deleted 3
        Assert-True 'cleanup delete removed ts and avi files' (-not (Test-Path -LiteralPath $ts1) -and -not (Test-Path -LiteralPath $ts2) -and -not (Test-Path -LiteralPath $avi1))
    }
    finally {
        $env:Path = $oldPath
    }

    $notReady = Test-RemuxCandidatesReady -Candidates @()
    Assert-True 'remux start asks user to scan first when there are no candidates' (-not $notReady.Ready -and $notReady.Message -like '*先扫描*')

    $ready = Test-RemuxCandidatesReady -Candidates $scan
    Assert-True 'remux start is ready when scan has candidates' ($ready.Ready -and [string]::IsNullOrWhiteSpace($ready.Message))

    $emptyLog = Join-Path $Temp 'empty.csv'
    Export-RemuxRecords -Records @() -Path $emptyLog
    $emptyLogText = Get-Content -LiteralPath $emptyLog -Raw
    Assert-True 'empty record exports still write csv header' ($emptyLogText -like '*Time,Status,Source,Output,Extension,Message*')

    $scriptText = Get-Content -LiteralPath $ScriptUnderTest -Raw
    Assert-True 'menu option 3 starts without typing START' ($scriptText -notlike '*输入 START*' -and $scriptText -notlike '*Type START*')
    Assert-True 'batch summary includes live run log path' ($scriptText -like '*RunLog*' -and $scriptText -like '*运行日志*')
    Assert-True 'long ffmpeg runs print heartbeat status' ($scriptText -like '*仍在处理*' -and $scriptText -like '*已用*')
    Assert-True 'per-file status is printed before ffmpeg starts' ($scriptText -like '*正在处理*' -and $scriptText -like '*当前文件*')
}
finally {
    if (Test-Path -LiteralPath $Temp) {
        Remove-Item -LiteralPath $Temp -Recurse -Force
    }
}

if ($script:Failures -gt 0) {
    throw "$script:Failures test(s) failed."
}

Write-Host 'All tests passed.' -ForegroundColor Green
