# 提权运行：屏幕专用 PresentMon 流（输出到共享可读的文件，供桥接程序实时读取）
$ErrorActionPreference = 'Continue'
$out = 'D:\MonitorTools\data\fps_screen.csv'
$lock = 'D:\MonitorTools\data\screen_stream.pid'
$diag = 'D:\MonitorTools\screen_stream_diag.txt'
# 捕获所有进程的呈现事件；由桥接程序按“当前前台窗口”过滤显示对应帧率

# 隐藏自己的控制台窗口（后台运行不弹黑窗）
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class HideW2 {
  [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
'@ -ErrorAction SilentlyContinue
$hideH = [HideW2]::GetConsoleWindow()
if ($hideH -ne [IntPtr]::Zero) { [HideW2]::ShowWindow($hideH, 0) | Out-Null }

function DLog {
  param([string]$Msg)
  try { [System.IO.File]::AppendAllText($diag, (Get-Date -Format 'HH:mm:ss') + ' ' + $Msg + "`r`n", [System.Text.UTF8Encoding]::new($false)) } catch { }
}

# 幂等：已有屏幕流在跑就直接退出（防止重复启动写同一个文件）
if (Test-Path -LiteralPath $lock) {
  try {
    $oldPid = [int](Get-Content -LiteralPath $lock -ErrorAction Stop)
    if (Get-Process -Id $oldPid -ErrorAction SilentlyContinue) {
      Write-Output 'screen stream already running'
      exit 0
    }
  } catch { }
}
[System.IO.File]::WriteAllText($lock, ([string]$PID), [System.Text.UTF8Encoding]::new($false))
DLog ("stream start, pwsh PID=$PID")

# 用可读共享方式打开输出文件，避免独占锁
$fs = [System.IO.File]::Open($out,
      [System.IO.FileMode]::Create,
      [System.IO.FileAccess]::Write,
      [System.IO.FileShare]::ReadWrite)
$sw = New-Object System.IO.StreamWriter($fs)

try {
  DLog 'launching PresentMon --output_stdout'
  & 'D:\MonitorTools\PresentMon-2.5.1-x64.exe' `
     --session_name ScreenPM_$PID `
     --output_stdout `
     --no_console_stats 2>&1 | ForEach-Object {
       $sw.WriteLine([string]$_.ToString())
       $sw.Flush()
     }
  DLog 'PresentMon exited'
} finally {
  $sw.Close()
  Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue
  DLog 'stream stopped'
}
