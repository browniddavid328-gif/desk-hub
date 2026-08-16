# 副屏桥接 v2：0.5 秒刷新（.NET 高速计数器 + nvidia-smi + 屏幕帧流）
param(
  [string]$Port = 'COM3',
  [int]$IntervalMs = 500
)

$ErrorActionPreference = 'Continue'
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$smi = 'C:\Windows\System32\nvidia-smi.exe'
$fpsScreen = 'D:\MonitorTools\data\fps_screen.csv'
$logPath = 'D:\MonitorTools\subscreen_feed_log.txt'

# 隐藏控制台窗口
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class HideW3 {
  [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
'@ -ErrorAction SilentlyContinue
$hideH = [HideW3]::GetConsoleWindow()
if ($hideH -ne [IntPtr]::Zero) { [HideW3]::ShowWindow($hideH, 0) | Out-Null }

# 前台窗口检测
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class FG {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
}
'@ -ErrorAction SilentlyContinue

function Log {
  param([string]$Msg)
  try {
    [System.IO.File]::AppendAllText($logPath, (Get-Date -Format 'HH:mm:ss.fff') + ' ' + $Msg + "`r`n", [System.Text.UTF8Encoding]::new($false))
  } catch { }
}

Log 'bridge v2 starting'

# 单实例锁：防止多个桥接同时跑（互相抢 COM3）
$bridgeLock = 'D:\MonitorTools\data\bridge.pid'
if (Test-Path -LiteralPath $bridgeLock) {
  try {
    $oldPid = [int](Get-Content -LiteralPath $bridgeLock -ErrorAction Stop)
    if (Get-Process -Id $oldPid -ErrorAction SilentlyContinue) {
      Write-Output 'another bridge already running, exit'
      exit 0
    }
  } catch { }
}
[System.IO.File]::WriteAllText($bridgeLock, ([string]$PID), [System.Text.UTF8Encoding]::new($false))
Log ("bridge lock acquired, PID=$PID")

# ── 串口（带重试） ──
function Open-Serial {
  for ($attempt = 1; $attempt -le 30; $attempt++) {
    try {
      $s = [System.IO.Ports.SerialPort]::new($Port, 115200, [System.IO.Ports.Parity]::None, 8, [System.IO.Ports.StopBits]::One)
      $s.WriteTimeout = 3000   # 避免绑到幽灵端口时永久卡死，超时自动重开
      $s.Open()
      Log ("serial opened: $Port (attempt $attempt)")
      return $s
    } catch {
      Log ("serial retry ${attempt}: " + $_.Exception.Message)
      Start-Sleep -Seconds 10
    }
  }
  Log 'serial open failed after 30 attempts, exit'
  exit 1
}
$serial = Open-Serial

# ── 高速性能计数器（初始化一次，避免 Get-Counter 的 1 秒采样延迟） ──
function New-PC {
  param($Cat, $Counter, $Inst)
  try { return New-Object System.Diagnostics.PerformanceCounter($Cat, $Counter, $Inst) } catch { return $null }
}
$pcCpu  = New-PC 'Processor Information' '% Processor Utility' '_Total'
$pcFreq = New-PC 'Processor Information' '% of Maximum Frequency' '_Total'
$pcMem  = New-PC 'Memory' 'Available MBytes' ''

# 热区温度（可能多个实例，取最大值）
$pcThermal = @()
try {
  $tz = New-Object System.Diagnostics.PerformanceCounterCategory('Thermal Zone Information')
  foreach ($ti in $tz.GetInstanceNames()) {
    $pcThermal += New-Object System.Diagnostics.PerformanceCounter('Thermal Zone Information', 'Temperature', $ti)
  }
} catch { }

# EFT 进程计数器
$eftInst = 'escapefromtarkov'
$pcEftCpu = New-PC 'Process' '% Processor Time' $eftInst
$pcEftWs  = New-PC 'Process' 'Working Set' $eftInst

# 预热（NextValue 首次返回 0）
if ($pcCpu)  { $null = $pcCpu.NextValue() }
if ($pcFreq) { $null = $pcFreq.NextValue() }
if ($pcMem)  { $null = $pcMem.NextValue() }
foreach ($c in $pcThermal) { $null = $c.NextValue() }
# EFT 计数器：进程没开时跳过（等游戏启动后由循环自动重建）
try { if ($pcEftCpu) { $null = $pcEftCpu.NextValue() } } catch { $pcEftCpu = $null }
try { if ($pcEftWs)  { $null = $pcEftWs.NextValue() } } catch { $pcEftWs = $null }

$totalRamGB = 15.2
try {
  $os = Get-CimInstance Win32_OperatingSystem
  $totalRamGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
} catch { }

# ── 帧率滚动状态 ──
$frameTimes = New-Object System.Collections.Generic.List[double]
$stutters = 0
$lastPos = 0
$script:fgPid = 0
$script:fgName = 'MONITOR'
$script:fgNameFull = ''

function Read-FpsTail {
  try {
    $fs = [System.IO.File]::Open($fpsScreen, 'Open', 'Read', 'ReadWrite')
    try {
      if ($script:lastPos -gt $fs.Length) { $script:lastPos = 0 }
      $fs.Seek($script:lastPos, [System.IO.SeekOrigin]::Begin) | Out-Null
      $sr = New-Object System.IO.StreamReader($fs)
      $targetExe = $script:fgNameFull + '.exe'
      while (-not $sr.EndOfStream) {
        $line = $sr.ReadLine()
        if ($line -match '^[^,]+,') {
          $cols = $line -split ','
          if ($cols.Count -gt 10 -and $cols[0] -ieq $targetExe) {
            $x = 0.0
            if ([double]::TryParse($cols[10], [ref]$x) -and $x -gt 0) {
              $frameTimes.Add($x)
              if ($x -gt 100) { $script:stutters++ }
            }
          }
        }
      }
      $script:lastPos = $fs.Position
    } finally { $fs.Close() }
  } catch { }
  while ($frameTimes.Count -gt 900) { $frameTimes.RemoveAt(0) }
}

function F {
  param($Name)
  if ($row.ContainsKey($Name)) { return $row[$Name] }
  return 0
}

function Fmt {
  param([double]$V, [string]$FmtStr)
  return $V.ToString($FmtStr, $inv)
}

# 启动时跳过旧数据（fps_screen.csv 可能积累到几十上百 MB，不用从头读）
try {
  $script:lastPos = (Get-Item -LiteralPath $fpsScreen -ErrorAction SilentlyContinue).Length
  Log ("skipped old data, start from byte {0}" -f $script:lastPos)
} catch { }

Log 'bridge v2 loop starting'
$loopCount = 0
while ($true) {
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  if ($loopCount -lt 3) { Log ("DBG loop start {0}" -f $loopCount) }
  try {
    $row = @{}

    # 检测当前前台窗口；切换时清空帧率统计并更新标题
    try {
      if ($loopCount -lt 3) { Log 'DBG fg1: GetForegroundWindow' }
      $fgH = [FG]::GetForegroundWindow()
      if ($loopCount -lt 3) { Log 'DBG fg2: got handle' }
      $fgP = 0
      [void][FG]::GetWindowThreadProcessId($fgH, [ref]$fgP)
      if ($loopCount -lt 3) { Log ("DBG fg3: pid={0}" -f $fgP) }
      if ($fgP -ne $script:fgPid) {
        $script:fgPid = $fgP
        $frameTimes.Clear()
        $script:stutters = 0
        $name = 'NONE'
        $script:fgNameFull = ''
        $proc = Get-Process -Id $fgP -ErrorAction SilentlyContinue
        if ($proc) {
          $script:fgNameFull = $proc.ProcessName
          $name = $proc.ProcessName
          if ($name.Length -gt 19) { $name = $name.Substring(0, 19) }
        }
        $script:fgName = $name
        try {
          if ($loopCount -lt 3) { Log 'DBG fg4: writing T line' }
          $serial.WriteLine('T,' + $name)
          if ($loopCount -lt 3) { Log 'DBG fg5: T written' }
          Log ('T,' + $name)
        } catch { }
      }
      if ($loopCount -lt 3) { Log 'DBG foreground done' }
    } catch { }

    # CPU / 频率 / 温度 / EFT（.NET 计数器，微秒级）
    if ($pcCpu)  { $row.cpu  = [math]::Round($pcCpu.NextValue(), 1) }
    if ($pcFreq) { $row.freq = [math]::Round($pcFreq.NextValue(), 1) }
    $maxT = 0.0
    foreach ($c in $pcThermal) {
      try {
        $v = $c.NextValue()
        # 原始值可能是 K 或 0.1K
        if ($v -gt 2000) { $t = $v / 10 - 273.15 } else { $t = $v - 273.15 }
        if ($t -gt $maxT) { $maxT = $t }
      } catch { }
    }
    if ($maxT -gt 0) { $row.ctemp = [math]::Round($maxT, 1) }
    # EFT 进程计数器（进程没开时返回 0，不中断其他数据）
    try {
      if ($pcEftCpu) { $row.eftcpu = [math]::Round($pcEftCpu.NextValue(), 1) }
    } catch {
      $row.eftcpu = 0
      $pcEftCpu = New-PC 'Process' '% Processor Time' $eftInst
    }
    try {
      if ($pcEftWs) { $row.eftram = [math]::Round($pcEftWs.NextValue() / 1MB) }
    } catch {
      $row.eftram = 0
      $pcEftWs = New-PC 'Process' 'Working Set' $eftInst
    }

    # 内存
    if ($pcMem) {
      $availMB = $pcMem.NextValue()
      if ($availMB -gt 0) {
        $row.ramav = [math]::Round($availMB / 1024, 2)
        $row.ram = [math]::Round($totalRamGB - $row.ramav, 2)
      }
    }

    # GPU（nvidia-smi）
    try {
      $g = & $smi --query-gpu=utilization.gpu,temperature.gpu,power.draw,memory.used --format=csv,noheader,nounits
      $parts = ($g -split ',') | ForEach-Object { $_.Trim() }
      if ($parts[0] -notmatch 'N/A') { $row.gpu = [double]$parts[0] }
      if ($parts[1] -notmatch 'N/A') { $row.gtemp = [double]$parts[1] }
      if ($parts[2] -notmatch 'N/A') { $row.gpow = [double]$parts[2] }
      if ($parts[3] -notmatch 'N/A') { $row.vram = [int]$parts[3] }
      if ($loopCount -lt 3) { Log 'DBG gpu done' }
    } catch { }

    # 帧率
    Read-FpsTail
    if ($loopCount -lt 3) { Log 'DBG fps read done' }
    $tAfterFps = $sw.Elapsed.TotalMilliseconds
    if ($frameTimes.Count -ge 5) {
      $n = $frameTimes.Count
      $startIdx = [Math]::Max(0, $n - 60)
      $sumMs = 0.0
      for ($i = $startIdx; $i -lt $n; $i++) { $sumMs += $frameTimes[$i] }
      $avgMs = $sumMs / ($n - $startIdx)
      $sorted = @($frameTimes | Sort-Object)
      $idx = [math]::Min([math]::Floor(($sorted.Count - 1) * 0.99), $sorted.Count - 1)
      $row.fps = 1000.0 / $avgMs
      $row.low1 = 1000.0 / $sorted[$idx]
      $row.stut = $stutters
    } else {
      $row.fps = 0; $row.low1 = 0; $row.stut = 0
    }

    # 组行并发送
    $line = ('S,{0},{1},{2},{3},{4},{5},{6},{7},{8},{9},{10},{11},{12},{13}' -f
      (Fmt (F 'cpu') '0.0'), (Fmt (F 'freq') '0.0'), (Fmt (F 'ctemp') '0.0'),
      (Fmt (F 'gpu') '0.0'), (Fmt (F 'gtemp') '0.0'), (Fmt (F 'gpow') '0.0'),
      [int](F 'vram'), (Fmt (F 'ram') '0.00'), (Fmt (F 'ramav') '0.00'),
      (Fmt (F 'eftcpu') '0.0'), [int](F 'eftram'),
      (Fmt (F 'fps') '0.0'), (Fmt (F 'low1') '0.0'), [int](F 'stut'))
    try {
      $serial.WriteLine($line)
      if ($loopCount -lt 3) { Log 'DBG write done' }
      Log $line
      $tAfterWrite = $sw.Elapsed.TotalMilliseconds
      $loopCount++
      if ($loopCount % 8 -eq 0) {
        Log ("PERF total={0:N0}ms fpsRead={1:N0}ms write={2:N0}ms" -f $sw.Elapsed.TotalMilliseconds, $tAfterFps, $tAfterWrite)
      }
    } catch {
      Log ("write err, reopening serial: " + $_.Exception.Message)
      try { $serial.Close() } catch { }
      Start-Sleep -Seconds 2
      $serial = Open-Serial
    }
  } catch {
    Log ("loop err: " + $_.Exception.Message)
  }

  # 自适应间隔：保证整体节奏 ~IntervalMs
  $elapsed = $sw.Elapsed.TotalMilliseconds
  $sleep = [int]($IntervalMs - $elapsed)
  if ($sleep -gt 0) { Start-Sleep -Milliseconds $sleep }
}
