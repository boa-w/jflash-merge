#Requires -Version 5.1
<#
Author: @boa-z
Date: 2026-01-06
Version: 2.3-ps

说明：
- 在当前目录查找 .hex 作为 Bootloader、查找 .bin 作为 Application
- 可选择/自定义合并地址（0x + 7位十六进制）
- 从 Bootloader 文件名中提取 8 位日期（20xxxxxx），可回车确认或手动输入新日期
- 调用 JFlash.exe 执行 -open/-merge/-saveas/-exit
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# 尽量保证中文输出正常（Windows PowerShell 5.1）
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

# --- 配置区 ---
# J-Flash.exe 的完整路径，请根据您的安装位置修改
$JFLASH_PATH = "C:\Program Files\SEGGER\Flasher\JFlash.exe"

# 默认合并地址
$DEFAULT_MERGE_ADDR = "0x8008000"
$MERGE_ADDR = $DEFAULT_MERGE_ADDR
# --- 配置区结束 ---

# --- 启动即检查 JFlash 路径 ---
if ([string]::IsNullOrWhiteSpace($JFLASH_PATH)) {
    Write-Host "[!] 错误: JFLASH_PATH 为空，请在脚本配置区设置 JFlash.exe 的完整路径。"
    Pause-And-Exit 1
}

if (-not (Test-Path -LiteralPath $JFLASH_PATH)) {
    Write-Host "[!] 错误: 找不到 JFlash.exe：$JFLASH_PATH"
    Write-Host "    请确认 SEGGER Flasher 已安装，或修改脚本中的 JFLASH_PATH。"
    Pause-And-Exit 1
}

function Pause-And-Exit([int]$Code = 0) {
    [void](Read-Host "按回车退出...")
    exit $Code
}

function Read-Choice([string]$Prompt) {
    return (Read-Host $Prompt)
}

function Prompt-Index([string]$Prompt, [int]$Min, [int]$Max) {
    while ($true) {
        $raw = Read-Choice $Prompt
        if ([string]::IsNullOrWhiteSpace($raw)) {
            Write-Host "  [!] 请输入 $Min 到 $Max 之间的数字。"
            continue
        }
        [int]$value = 0
        if (-not [int]::TryParse($raw, [ref]$value) -or $value -lt $Min -or $value -gt $Max) {
            Write-Host "  [!] 输入无效，请输入 $Min 到 $Max 之间的数字。"
            continue
        }
        return $value
    }
}

function Prompt-Date([string]$Prompt, [string]$DefaultValue) {
    while ($true) {
        $raw = Read-Choice $Prompt
        if ([string]::IsNullOrWhiteSpace($raw)) { return $DefaultValue }
        if ($raw -match '^\d{8}$') { return $raw }
        Write-Host "  [!] 日期格式无效，请输入 8 位数字 (YYYYMMDD)。"
    }
}

function Prompt-Index-List([string]$Prompt, [int]$Min, [int]$Max) {
    while ($true) {
        $raw = Read-Choice $Prompt
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return $Min..$Max
        }

        $result = New-Object System.Collections.Generic.HashSet[int]
        $parts = $raw -split ','
        $isValid = $true
        $hasRangeError = $false

        foreach ($partRaw in $parts) {
            $part = $partRaw.Trim()
            if ([string]::IsNullOrWhiteSpace($part)) { continue }
            if ($part -match '^\d+$') {
                $value = [int]$part
                if ($value -lt $Min -or $value -gt $Max) {
                    Write-Host "  [!] 输入超出范围：$value 不在 $Min-$Max 内。"
                    $isValid = $false
                    $hasRangeError = $true
                    break
                }
                [void]$result.Add($value)
                continue
            }
            if ($part -match '^(\d+)\s*-\s*(\d+)$') {
                $start = [int]$Matches[1]
                $end = [int]$Matches[2]
                if ($start -gt $end) { $tmp = $start; $start = $end; $end = $tmp }
                if ($start -lt $Min -or $end -gt $Max) {
                    Write-Host "  [!] 输入超出范围：$start-$end 不在 $Min-$Max 内。"
                    $isValid = $false
                    $hasRangeError = $true
                    break
                }
                for ($i = $start; $i -le $end; $i++) { [void]$result.Add($i) }
                continue
            }
            $isValid = $false
            break
        }

        if (-not $isValid -or $result.Count -eq 0) {
            if (-not $hasRangeError) {
                Write-Host "  [!] 输入无效，请使用 1,3,5 或 1-4 的格式。"
            }
            continue
        }

        return @($result | Sort-Object)
    }
}

# --- 配置合并地址（预设 + 自定义）---
while ($true) {
    Write-Host ""
    Write-Host "------------------------------------------"
    Write-Host "  请选择合并地址:"
    Write-Host "    1) 0x8002000"
    Write-Host "    2) 0x8004000"
    Write-Host "    3) 0x8008000  (默认)"
    Write-Host "    4) 自定义输入"
    Write-Host "------------------------------------------"

    $MERGE_CHOICE = Read-Choice "请输入选项 [1-4] (直接回车=3): "

    # 容错：去掉开头可能多出来的 ":"，并清理空白
    if ($null -ne $MERGE_CHOICE) {
        $MERGE_CHOICE = ($MERGE_CHOICE -replace '^\s*:\s*', '').Trim()
    }

    # 直接回车默认选 3
    if ([string]::IsNullOrWhiteSpace($MERGE_CHOICE)) { $MERGE_CHOICE = "3" }


    switch ($MERGE_CHOICE) {
        "1" { $MERGE_ADDR = "0x8002000"; break }
        "2" { $MERGE_ADDR = "0x8004000"; break }
        "3" { $MERGE_ADDR = $DEFAULT_MERGE_ADDR; break }
        "4" {
            while ($true) {
                $USER_INPUT_ADDR = Read-Choice "请输入自定义合并地址 (回车使用默认 [$DEFAULT_MERGE_ADDR]): "
                if ([string]::IsNullOrWhiteSpace($USER_INPUT_ADDR)) {
                    $MERGE_ADDR = $DEFAULT_MERGE_ADDR
                    break
                }

                # 线性验证：必须 0x + 7位十六进制
                if ($USER_INPUT_ADDR -notmatch '^(?i)0x[0-9a-f]{7}$') {
                    Write-Host ""
                    Write-Host "  [!] 错误: 输入的地址格式无效!"
                    Write-Host "      格式必须为 0x 后跟7位十六进制数 (例如: 0x8008000)。"
                    Write-Host "      请重新输入。"
                    continue
                }

                # 再做一次“可被解析为十六进制”的验证（对齐 bat 的 set /a test=0x...）
                $hexPart = $USER_INPUT_ADDR.Substring(2)
                try {
                    [void][Int64]::Parse($hexPart, [System.Globalization.NumberStyles]::HexNumber)
                    $MERGE_ADDR = $USER_INPUT_ADDR
                    break
                }
                catch {
                    Write-Host ""
                    Write-Host "  [!] 错误: 输入的地址格式无效!"
                    Write-Host "      格式必须为 0x 后跟7位十六进制数 (例如: 0x8008000)。"
                    Write-Host "      请重新输入。"
                }
            }
            break
        }
        default {
            Write-Host ""
            Write-Host "  [!] 错误: 请输入 1~4 之间的数字（或直接回车）。"
            continue
        }
    }

    # 正常选定后退出外层循环
    break
}

Write-Host ""
Write-Host "  [√] 已确认合并地址: $MERGE_ADDR"
Write-Host "------------------------------------------"
Write-Host ""

# 检查 Bootloader 文件是否存在
$hexFiles = @(Get-ChildItem -File -Filter *.hex | Sort-Object Name)
if ($hexFiles.Count -eq 0) {
    Write-Host ""
    Write-Host "错误: 当前目录下未找到任何 .hex 文件作为 Bootloader!"
    Write-Host "请确保 Bootloader 文件和本脚本在同一目录下。"
    Write-Host ""
    Pause-And-Exit 1
}

while ($true) {
    Write-Host "Bootloader 列表："
    for ($i = 0; $i -lt $hexFiles.Count; $i++) {
        Write-Host ("  {0}. {1}" -f ($i + 1), $hexFiles[$i].Name)
    }
    if ($hexFiles.Count -eq 1) {
        $BOOTLOADER_FILE = $hexFiles[0].Name
        Write-Host "仅发现 1 个 .hex 文件，已自动选择。"
    }
    else {
        $blIndex = Prompt-Index ("请选择 Bootloader 文件编号 [1-{0}]: " -f $hexFiles.Count) 1 $hexFiles.Count
        $BOOTLOADER_FILE = $hexFiles[$blIndex - 1].Name
    }

    Write-Host ("已选择 Bootloader: {0}" -f $BOOTLOADER_FILE)
    $confirmBoot = Read-Choice ("确认使用此 Bootloader？[Y/n]: ")
    if ([string]::IsNullOrWhiteSpace($confirmBoot) -or $confirmBoot.Trim().ToLower() -ne "n") { break }
    Write-Host "请重新选择 Bootloader 文件。"
    Write-Host ""
}

Write-Host ""
Write-Host "正在搜索当前目录下的 .bin 文件..."
Write-Host ""

# 1. 查找并列出所有的 .bin 文件
$binFiles = @(Get-ChildItem -File -Filter *.bin | Sort-Object Name)
if ($binFiles.Count -eq 0) {
    Write-Host "未找到任何 .bin 文件。"
    Pause-And-Exit 1
}

Write-Host "Application 列表："
for ($i = 0; $i -lt $binFiles.Count; $i++) {
    Write-Host ("  {0}. {1}" -f ($i + 1), $binFiles[$i].Name)
}
Write-Host ""

# 2. 根据文件数量决定下一步操作
$APP_FILES = @()
while ($true) {
    $APP_FILES = @()
    if ($binFiles.Count -eq 1) {
        Write-Host "找到唯一一个 .bin 文件，已自动选择。"
        $APP_FILES = @($binFiles[0].Name)
    }
    else {
        $appIndexes = Prompt-Index-List ("请选择 Application 文件编号 [1-{0}] (例如 1,3,5 或 1-4，回车=全部): " -f $binFiles.Count) 1 $binFiles.Count
        foreach ($appIndex in $appIndexes) {
            $APP_FILES += $binFiles[$appIndex - 1].Name
        }
    }

    Write-Host "将合并以下 Application 文件："
    foreach ($app in $APP_FILES) { Write-Host ("  - {0}" -f $app) }
    Write-Host ""

    if ($binFiles.Count -eq 1) { break }
    $confirmApps = Read-Choice ("确认以上 Application 选择？[Y/n]: ")
    if ([string]::IsNullOrWhiteSpace($confirmApps) -or $confirmApps.Trim().ToLower() -ne "n") { break }
    Write-Host "请重新选择 Application 文件。"
    Write-Host ""
}

# 3. 从引导文件名中提取日期（8位连续数字），如20211021
$TODAY = ""
$FNAME = [System.IO.Path]::GetFileNameWithoutExtension($BOOTLOADER_FILE)
Write-Host "正在分析文件名: $FNAME"

for ($i = 0; $i -le $FNAME.Length - 8; $i++) {
    $candidate = $FNAME.Substring($i, 8)

    # 检查是否以 20 开头，且全为数字
    if ($candidate.StartsWith("20") -and $candidate -match '^\d{8}$') {
        $yy = $candidate.Substring(2, 2)
        $mm = $candidate.Substring(4, 2)
        $dd = $candidate.Substring(6, 2)

        # 基本验证：月份1-12，日期1-31（对齐 bat 的简单判断）
        $mmInt = [int]$mm
        $ddInt = [int]$dd
        if ($mmInt -ge 1 -and $mmInt -le 12 -and $ddInt -ge 1 -and $ddInt -le 31) {
            $TODAY = $candidate
            Write-Host ("在位置 {0} 找到日期: {1}" -f $i, $TODAY)
            break
        }
    }
}

if ([string]::IsNullOrWhiteSpace($TODAY)) {
    Write-Host "未能从文件名中提取到日期，使用默认日期。"
    $TODAY = "19190810"
}
else {
    Write-Host "成功提取到日期: $TODAY"
}

$TODAY = Prompt-Date ("检测到引导文件日期为 [{0}]，回车确认或输入新日期(YYYYMMDD): " -f $TODAY) $TODAY

# 调用 JFlash
if (-not (Test-Path -LiteralPath $JFLASH_PATH)) {
    Write-Host "[!] 错误: 找不到 JFlash.exe：$JFLASH_PATH"
    Pause-And-Exit 1
}

foreach ($APP_FILE in $APP_FILES) {
    $APP_BASENAME = [System.IO.Path]::GetFileNameWithoutExtension($APP_FILE)
    $OUTPUT_FILE = "{0}(引导{1}-二合一).hex" -f $APP_BASENAME, $TODAY

    Write-Host "------------------------------------------"
    Write-Host "        即将执行合并操作"
    Write-Host "------------------------------------------"
    Write-Host "  引导 (Bootloader): $BOOTLOADER_FILE"
    Write-Host "  程序 (Application): $APP_FILE"
    Write-Host "  合并地址: $MERGE_ADDR"
    Write-Host "  输出文件: $OUTPUT_FILE"
    Write-Host "------------------------------------------"
    Write-Host ""

    # 注意：保持与 bat 的参数拼接形式一致：-open"xxx" -merge"yyy",0x8008000 -saveas"zzz" -exit
    $args = @(
        ('-open"{0}"' -f $BOOTLOADER_FILE),
        ('-merge"{0}",{1}' -f $APP_FILE, $MERGE_ADDR),
        ('-saveas"{0}"' -f $OUTPUT_FILE),
        '-exit'
    )

    & $JFLASH_PATH @args
}

Write-Host ""
Write-Host "合并完成！"
Pause-And-Exit 0
