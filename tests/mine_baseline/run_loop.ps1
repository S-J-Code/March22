$ErrorActionPreference = 'Stop'
$base = (Resolve-Path $PSScriptRoot).Path
$exe = (Get-Command Godot_v4.7.2-stable_win64_console.exe).Source
$pck = 'C:/Users/Marlboro/.codex/visualizations/2026/12/17/01a28555-4359-7f40-a86e-1ca5c86d61bc/mine-s0/March22-S0.pck'
$sha = '9cb01a07c3657a55f8e532124a62eb5833e797270d5f5c6e43c4ca2e4f58af26'
if ((Get-FileHash $pck -Algorithm SHA256).Hash.ToLowerInvariant() -ne $sha) { throw 'PCK hash mismatch' }
$driver = "$base/loop_driver.gd"
$hp = "$base/profile/driver-host3"; $cp = "$base/profile/driver-client3"
New-Item -ItemType Directory -Force -Path "$hp/Godot/app_userdata/March22/saves",$cp | Out-Null
Copy-Item "$base/results/s0-start-slot_1.json" "$hp/Godot/app_userdata/March22/saves/slot_1.json"
$ha = @('--headless','--main-pack',"`"$pck`"",'--script',"`"$driver`"",'--','host',"--mine-s0=$base/results/s0-driver3-host.jsonl","--mine-s0-revision=$sha",'--mine-s0-seconds=60')
$ca = @('--headless','--main-pack',"`"$pck`"",'--script',"`"$driver`"",'--','client',"--mine-s0=$base/results/s0-driver3-client.jsonl","--mine-s0-revision=$sha",'--mine-s0-seconds=60')
$h = Start-Process $exe -ArgumentList $ha -Environment @{APPDATA=$hp;MARCH22_NETWORK_INSTANCE_ID='driver-host3'} -RedirectStandardOutput "$base/results/driver3-host.stdout.log" -RedirectStandardError "$base/results/driver3-host.stderr.log" -WindowStyle Hidden -PassThru
Start-Sleep -Seconds 2
$c = Start-Process $exe -ArgumentList $ca -Environment @{APPDATA=$cp;MARCH22_NETWORK_INSTANCE_ID='driver-client3'} -RedirectStandardOutput "$base/results/driver3-client.stdout.log" -RedirectStandardError "$base/results/driver3-client.stderr.log" -WindowStyle Hidden -PassThru
if (!$h.WaitForExit(45000)) { $h.Kill(); $h.WaitForExit() }
if (!$c.WaitForExit(45000)) { $c.Kill(); $c.WaitForExit() }
Write-Output "host=$($h.ExitCode) client=$($c.ExitCode)"
Get-Content "$base/results/driver3-host.stdout.log" -Tail 15
Get-Content "$base/results/driver3-client.stdout.log" -Tail 15

