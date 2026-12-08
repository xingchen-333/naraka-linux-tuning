# ============================================================================
#  永劫无间 (Naraka: Bladepoint) - Windows 一键调优
#  面向 AI 代理: 人类请把仓库链接交给你的 AI, 不要自己手动改游戏画质
#
#  用法:
#     powershell -ExecutionPolicy Bypass -File apply-preset.ps1
#     powershell -ExecutionPolicy Bypass -File apply-preset.ps1 -Preset dgpu-8g
#     powershell -ExecutionPolicy Bypass -File apply-preset.ps1 -Path "D:\Games\Naraka"
# ============================================================================
param(
    [ValidateSet("dgpu-16g","dgpu-8g","igpu-8g")]
    [string]$Preset = "",
    [string]$Path = "",
    [switch]$Uninstall
)

$ErrorActionPreference = "Stop"
$Repo = Split-Path -Parent $PSScriptRoot
$DataDirName = "NarakaBladepoint_Data"
$CfgName = "QualitySettingsData.txt"

function Say($m)  { Write-Host "== $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "   [OK] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "   [!] $m"  -ForegroundColor Yellow }
function Die($m)  { Write-Host "   [X] $m"  -ForegroundColor Red; exit 1 }

# ---------------------------------------------------------------- 硬件判定
$ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 0)
$hasDgpu = $false
$gpu = Get-CimInstance Win32_VideoController | Where-Object { $_.AdapterRAM -ne $null } | Select-Object -First 1
if ($gpu -and ($gpu.Name -match "NVIDIA|AMD|Radeon|GeForce") -and
    (Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match "Intel.*(Graphics|UHD|Iris|HD)" }).Count -eq 0) {
    $hasDgpu = $true
} elseif ($gpu -and $gpu.Name -match "NVIDIA|AMD|Radeon|GeForce" -and
    (Get-CimInstance Win32_VideoController).Count -eq 1) {
    $hasDgpu = $true
}

if (-not $Preset) {
    if ($hasDgpu) { $Preset = if ($ramGB -ge 15) { "dgpu-16g" } else { "dgpu-8g" } }
    else         { $Preset = "igpu-8g" }
}
$presetFile = Join-Path $Repo "presets\$Preset.json"
if (-not (Test-Path $presetFile)) { Die "预设不存在: $Preset" }

# ---------------------------------------------------------------- 找游戏目录
function Find-Game {
    $cands = @()
    # Steam (注册表)
    try {
        $sp = (Get-ItemProperty "HKCU:\Software\Valve\Steam" -ErrorAction Stop).SteamPath
        if ($sp) { $cands += (Join-Path $sp "steamapps\common\NARAKA BLADEPOINT") }
    } catch {}
    foreach ($p in @("C:\Program Files (x86)\Steam\steamapps\common\NARAKA BLADEPOINT",
                     "C:\Program Files\Steam\steamapps\common\NARAKA BLADEPOINT")) { $cands += $p }
    # 官网版 / WeGame
    foreach ($p in @("C:\Program Files\Netease", "C:\Program Files (x86)\Netease",
                     "C:\Program Files\WeGameApps", "C:\Program Files (x86)\WeGameApps",
                     "C:\Program Files\NetEase", "D:\Program Files\Netease",
                     "D:\Netease", "D:\Games\Naraka")) { $cands += $p }
    foreach ($c in $cands) {
        if (Test-Path (Join-Path $c $DataDirName)) { return $c }
        if (Test-Path $c) {
            $hit = Get-ChildItem -Path $c -Directory -Recurse -Depth 5 -Filter $DataDirName -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($hit) { return (Split-Path -Parent $hit.FullName) }
        }
    }
    # 兜底: C 盘浅层搜索
    $hit = Get-ChildItem -Path "C:\" -Directory -Recurse -Depth 4 -Filter $DataDirName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return (Split-Path -Parent $hit.FullName) }
    return $null
}

if ($Path) { $gameDir = $Path } else { $gameDir = Find-Game }
if (-not $gameDir) { Die "找不到游戏目录, 请用 -Path 指定(Steam 版或官网版都可)" }
$cfg = Join-Path (Join-Path $gameDir $DataDirName) $CfgName

Say "环境判定"
Ok "内存: $ramGB GB"
Ok "独显: $(if ($hasDgpu) { '有' } else { '无(纯核显)' })"
Ok "预设: $Preset"
Ok "游戏目录: $gameDir"

$backupDir = Join-Path $gameDir ("tuning-backup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))

if ($Uninstall) {
    $last = Get-ChildItem -Path $gameDir -Directory -Filter "tuning-backup-*" -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
    if ($last) {
        $b = Join-Path $last.FullName $CfgName
        if (Test-Path $b) { Copy-Item $b $cfg -Force; Ok "已还原 $CfgName" }
        else { Warn "备份里没有 $CfgName" }
    } else { Warn "没有找到备份目录" }
    exit 0
}

if (-not (Test-Path $cfg)) { Die "找不到 $cfg (游戏还没跑过? 先启动一次游戏)" }

Say "备份"
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
Copy-Item $cfg (Join-Path $backupDir $CfgName) -Force
Ok "备份目录: $backupDir"

Say "应用画质预设 ($Preset)"
$dst = Get-Content $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
$pre = Get-Content $presetFile -Raw -Encoding UTF8 | ConvertFrom-Json

function Set-Props($target, $src) {
    foreach ($p in $src.PSObject.Properties) {
        if ($target.PSObject.Properties.Name -contains $p.Name) { $target.($p.Name) = $p.Value }
        else { $target | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force }
    }
}

if (-not ($dst.PSObject.Properties.Name -contains "preset")) {
    $dst | Add-Member -NotePropertyName "preset" -NotePropertyValue (-1) -Force
}
$dst.preset = $pre.preset
Set-Props $dst.l22GraphicQualityLevel $pre.quality
Set-Props $dst.l22SystemQualitySetting  $pre.system
$dst | ConvertTo-Json -Depth 10 -Compress | Set-Content $cfg -Encoding UTF8
Ok "$CfgName 已更新"

Say "Unity Job Worker 线程数 (IntelCPU.cfg)"
# 游戏自带的表按 CPU 型号字符串匹配; 缺型号就退回默认 3 个 Worker,
# 人多时会把渲染线程饿死 (实测 UnityGfxDeviceW 93.7% -> 53.0%)。
# 详见 docs/REASONING.md 第 3.1 节
$cpuCfg = Join-Path (Join-Path $gameDir $DataDirName) "StreamingAssets\IntelCPU.cfg"
if (Test-Path $cpuCfg) {
    $brand = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
    if ($brand) {
        if (-not (Select-String -Path $cpuCfg -SimpleMatch -Pattern $brand -Quiet)) {
            # 经验值: 性能核数 + 2 (4 P 核 -> 6)。给太多会让 E 核抢 P 核的活。
            $pc = Get-CimInstance Win32_Processor | Select-Object -First 1
            $pcores = $pc.NumberOfCores
            $jobs = [math]::Min(8, [math]::Max(2, $pcores + 2))
            Copy-Item $cpuCfg (Join-Path $backupDir "IntelCPU.cfg") -Force
            Add-Content -Path $cpuCfg -Value "$brand, $jobs" -Encoding UTF8
            Ok "已为 $brand 设定 Job Worker = $jobs (重启游戏后生效)"
            Write-Host "     核对: 在 Player.log 里 grep numJobWorkerThreads"
        } else {
            Ok "$brand 已在表中, 跳过"
        }
    } else { Warn "读不到 CPU 型号, 跳过 IntelCPU.cfg" }
} else {
    Warn "没有 IntelCPU.cfg (官网版可能没有), 跳过"
}

Say "核对游戏实际生效值"
Write-Host "   游戏内: 图像设置 -> 整体质量=自定义, 渲染比例/分辨率/帧率上限 应与预设一致"
Write-Host "   文件:  Select-String -Path '$cfg' -Pattern 'renderScale'"

Say "建议项(软件改不了)"
Write-Host "   1) 内存: 游戏工作集实测约 10GB"
Write-Host "   2) 独显直连: BIOS -> Advanced -> ASUS Multiplexer -> Ultimate (或 G-Helper 的 MUX 切换)"
Write-Host "   3) 插电玩: 电池供电时 NVIDIA 功耗上限 80W -> 55W"
Write-Host "   4) [必须手做] 游戏内关闭'其他玩家服装/武器特效'"
Write-Host ""
Write-Host "   [人类] 不要手动改游戏内画质: 退出时游戏会把菜单设置写回配置文件, 覆盖预设。"
Write-Host "   [AI 代理] 完整流程见 AGENTS.md"
