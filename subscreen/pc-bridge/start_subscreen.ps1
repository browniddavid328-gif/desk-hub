# 一键启动副屏：屏幕 PresentMon 流 + 桥接推送
$ErrorActionPreference = 'Continue'
Write-Output '启动副屏...'

# 1) 屏幕 PresentMon 流（计划任务，提权免 UAC）
$lock = 'D:\MonitorTools\data\screen_stream.pid'
$streamRunning = $false
if (Test-Path -LiteralPath $lock) {
  try {
    $oldPid = [int](Get-Content -LiteralPath $lock -ErrorAction Stop)
    if (Get-Process -Id $oldPid -ErrorAction SilentlyContinue) { $streamRunning = $true }
  } catch { }
}
if ($streamRunning) {
  Write-Output '屏幕流已在运行，跳过启动'
} else {
  schtasks /run /tn SubscreenPM 2>&1 | Out-Null
  Write-Output '屏幕流已启动'
}

# 2) 桥接程序（普通权限，串口推送）
$bridgeLock = 'D:\MonitorTools\data\bridge.pid'
$bridgeRunning = $false
if (Test-Path -LiteralPath $bridgeLock) {
  try {
    $oldPid = [int](Get-Content -LiteralPath $bridgeLock -ErrorAction Stop)
    if (Get-Process -Id $oldPid -ErrorAction SilentlyContinue) { $bridgeRunning = $true }
  } catch { }
}
if ($bridgeRunning) {
  Write-Output '桥接已在运行，跳过启动'
} else {
  Start-Process -FilePath 'pwsh' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File','D:\MonitorTools\subscreen_feed.ps1') -WindowStyle Hidden
  Write-Output '桥接已启动'
}
Write-Output '副屏启动完成（屏幕流约 3 秒后开始出数据）'
