# 停止副屏：停掉桥接程序（屏幕流由计划任务管理，可稍后结束）
$ErrorActionPreference = 'Continue'
$bridge = Get-CimInstance Win32_Process -Filter "Name='pwsh.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -like '*subscreen_feed.ps1' }
foreach ($b in $bridge) {
  Stop-Process -Id $b.ProcessId -Force -ErrorAction SilentlyContinue
  Write-Output ("桥接已停止 (PID {0})" -f $b.ProcessId)
}
if (-not $bridge) { Write-Output '桥接未在运行' }
Write-Output '提示：屏幕 PresentMon 流是提权进程，如需立即结束，请以管理员运行:'
Write-Output '  schtasks /end /tn SubscreenPM'
