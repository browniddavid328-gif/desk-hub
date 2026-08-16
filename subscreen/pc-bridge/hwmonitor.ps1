$ErrorActionPreference = 'Continue'
$out = 'D:\MonitorTools\data\hwmonitor_5min.csv'
$smi = 'C:\Windows\System32\nvidia-smi.exe'

$cols = @(
  'time','cpu_util_pct','cpu_maxfreq_pct','cpu_mhz','thermal_c',
  'ram_used_gb','ram_avail_gb','commit_used_gb','commit_limit_gb',
  'eft_cpu_pct','eft_ram_mb','spt_cpu_pct','spt_ram_mb','gpt_cpu_pct','gpt_ram_mb',
  'gpu_util_pct','gpu_temp_c','gpu_power_w','gpu_vram_mb','gpu_clock_mhz'
)

[System.IO.File]::WriteAllText($out, ($cols -join ',') + "`r`n", [System.Text.UTF8Encoding]::new($false))

$counters = @(
  '\Processor Information(_Total)\% Processor Utility',
  '\Processor Information(_Total)\% of Maximum Frequency',
  '\Processor Information(_Total)\Processor Frequency',
  '\Thermal Zone Information(*)\Temperature',
  '\Process(EscapeFromTarkov)\% Processor Time',
  '\Process(EscapeFromTarkov)\Working Set',
  '\Process(SPT.Server)\% Processor Time',
  '\Process(SPT.Server)\Working Set',
  '\Process(ChatGPT)\% Processor Time',
  '\Process(ChatGPT)\Working Set'
)

$start = Get-Date
$end = $start.AddMinutes(5)
$first = $true

while ((Get-Date) -lt $end) {
  $t0 = Get-Date
  $row = @{}
  $row.time = $t0.ToString('HH:mm:ss')

  try {
    $cs = (Get-Counter -Counter $counters -SampleInterval 1 -MaxSamples 1 -ErrorAction Stop).CounterSamples
    foreach ($s in $cs) {
      $path = $s.Path
      $inst = ($path -split '\\')[-2]
      $metric = ($path -split '\\')[-1]
      $v = $s.CookedValue
      if ($metric -eq 'Processor Frequency') { $row.cpu_mhz = [math]::Round($v) }
      elseif ($metric -eq '% of Maximum Frequency') { $row.cpu_maxfreq_pct = [math]::Round($v,1) }
      elseif ($metric -eq '% Processor Utility') { $row.cpu_util_pct = [math]::Round($v,1) }
      elseif ($metric -eq 'Temperature' -and $path -match 'Thermal Zone Information') {
        $t = [math]::Round($v - 273.15, 1)
        if (-not $row.ContainsKey('thermal_c') -or $t -gt $row.thermal_c) { $row.thermal_c = $t }
      }
      elseif ($metric -eq '% Processor Time') {
        if ($inst -match 'escapefromtarkov') { $row.eft_cpu_pct = [math]::Round($v,1) }
        elseif ($inst -match 'spt.server') { $row.spt_cpu_pct = [math]::Round($v,1) }
        elseif ($inst -match 'chatgpt') {
          if (-not $row.ContainsKey('gpt_cpu_pct')) { $row.gpt_cpu_pct = 0.0 }
          $row.gpt_cpu_pct = [math]::Round([double]$row.gpt_cpu_pct + $v, 1)
        }
      }
      elseif ($metric -eq 'Working Set') {
        $mb = [math]::Round($v / 1MB)
        if ($inst -match 'escapefromtarkov') { $row.eft_ram_mb = $mb }
        elseif ($inst -match 'spt.server') { $row.spt_ram_mb = $mb }
        elseif ($inst -match 'chatgpt') {
          if (-not $row.ContainsKey('gpt_ram_mb')) { $row.gpt_ram_mb = 0 }
          $row.gpt_ram_mb += $mb
        }
      }
    }
  } catch { $row.err_cpu = $_.Exception.Message }

  try {
    $os = Get-CimInstance Win32_OperatingSystem
    $row.ram_used_gb = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB, 2)
    $row.ram_avail_gb = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    $row.commit_used_gb = [math]::Round(($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1MB, 2)
    $row.commit_limit_gb = [math]::Round($os.TotalVirtualMemorySize / 1MB, 2)
  } catch { $row.err_os = $_.Exception.Message }

  try {
    $g = & $smi --query-gpu=utilization.gpu,temperature.gpu,power.draw,memory.used,clocks.gr --format=csv,noheader,nounits
    $parts = ($g -split ',') | ForEach-Object { $_.Trim() }
    if ($parts[0] -notmatch 'N/A') { $row.gpu_util_pct = [double]$parts[0] }
    if ($parts[1] -notmatch 'N/A') { $row.gpu_temp_c = [double]$parts[1] }
    if ($parts[2] -notmatch 'N/A') { $row.gpu_power_w = [double]$parts[2] }
    if ($parts[3] -notmatch 'N/A') { $row.gpu_vram_mb = [double]$parts[3] }
    if ($parts[4] -notmatch 'N/A') { $row.gpu_clock_mhz = [double]$parts[4] }
  } catch { $row.err_gpu = $_.Exception.Message }

  $line = ($cols | ForEach-Object { [string]$row[$_] }) -join ','
  [System.IO.File]::AppendAllText($out, $line + "`r`n", [System.Text.UTF8Encoding]::new($false))

  if ($first) {
    $first = $false
    [System.IO.File]::AppendAllText($out, "# script_start=" + $start.ToString('yyyy-MM-dd HH:mm:ss') + "`r`n", [System.Text.UTF8Encoding]::new($false))
  }

  $elapsed = ((Get-Date) - $t0).TotalSeconds
  if ($elapsed -lt 5) { Start-Sleep -Milliseconds (5000 - [int]($elapsed * 1000)) }
}

[System.IO.File]::AppendAllText($out, "# DONE " + (Get-Date).ToString('HH:mm:ss') + "`r`n", [System.Text.UTF8Encoding]::new($false))
