param(
    [Parameter(Mandatory=$true)][ValidateSet('host','client')][string]$Role,
    [Parameter(Mandatory=$true)][ValidateSet('off','on')][string]$Mode,
    [Parameter(Mandatory=$true)][ValidateSet('01','02','03')][string]$Run,
    [string]$Address = '',
    [switch]$Headless
)
$ErrorActionPreference = 'Stop'
$base = $PSScriptRoot
$sha = '7d78c7be6b6eb7c71c655de76d4421031c363c4dbe89043ef82e916335a39239'
$pck = Join-Path $base 'March22-S3.pck'
if ((Get-FileHash -LiteralPath $pck -Algorithm SHA256).Hash.ToLowerInvariant() -ne $sha) { throw 'PCK hash mismatch' }
if ($Role -eq 'client' -and !$Address) { throw 'Specify -Address with host IPv4' }
$name = "s3-$Run-$Mode-$Role"
$profile = Join-Path $base "profiles/$name"
$results = Join-Path $base 'results'
if ((Test-Path -LiteralPath $profile) -or (Test-Path -LiteralPath (Join-Path $results "$name.jsonl"))) {
    throw "Run already exists: $name. Preserve it and use a fresh folder."
}
New-Item -ItemType Directory -Force -Path $profile,$results | Out-Null
if ($Role -eq 'host') {
    $save = Join-Path $profile 'Godot/app_userdata/March22/saves'
    New-Item -ItemType Directory -Force -Path $save | Out-Null
    Copy-Item -LiteralPath (Join-Path $base 'slot_1.json') -Destination (Join-Path $save 'slot_1.json')
}
$trace = Join-Path $results "$name.jsonl"
$physics = Join-Path $results "$name-physics.jsonl"
$boot = Join-Path $base 'S3Lan.gd'
$probe = Join-Path $base 'S3Probe.gd'
$arguments = '--main-pack "' + $pck + '" --script "' + $boot + '" --windowed --resolution 800x600 --disable-vsync --max-fps 120 --rendering-method gl_compatibility'
if ($Headless) { $arguments += ' --headless' }
$arguments += ' -- "--mine-s0=' + $trace + '" --mine-s0-revision=' + $sha + ' "--s3-probe=' + $probe + '" "--s3-output=' + $physics + '" --s3-role=' + $Role
if ($Address) { $arguments += ' --s3-address=' + $Address }
if ($Mode -eq 'on') { $arguments += ' --mine-s3' }
$start = [System.Diagnostics.ProcessStartInfo]::new()
$start.FileName = Join-Path $base 'Godot.exe'
$start.Arguments = $arguments
$start.WorkingDirectory = $base
$start.UseShellExecute = $false
$start.RedirectStandardOutput = $true
$start.RedirectStandardError = $true
$start.EnvironmentVariables['APPDATA'] = $profile
Write-Host "Starting $name. The scenario runs and closes automatically."
$p = [System.Diagnostics.Process]::Start($start)
$stdout = $p.StandardOutput.ReadToEndAsync()
$stderr = $p.StandardError.ReadToEndAsync()
$p.WaitForExit()
$stdout.Result | Set-Content -LiteralPath (Join-Path $results "$name.stdout.log") -Encoding utf8
$stderr.Result | Set-Content -LiteralPath (Join-Path $results "$name.stderr.log") -Encoding utf8
Write-Host "Exit=$($p.ExitCode). Results: $results"
