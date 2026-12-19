param(
    [Parameter(Mandatory=$true)][ValidateSet('host','client')][string]$Role,
    [string]$Address = ''
)
$ErrorActionPreference = 'Stop'
if ($Role -eq 'client' -and !$Address) { throw 'Specify -Address with host IPv4' }
$series = @(
    @{ Run='01'; Mode='off' }, @{ Run='01'; Mode='on' },
    @{ Run='02'; Mode='on' },  @{ Run='02'; Mode='off' },
    @{ Run='03'; Mode='off' }, @{ Run='03'; Mode='on' }
)
foreach ($entry in $series) {
    if ($Role -eq 'client') { Start-Sleep -Seconds 6 }
    $params = @{ Role=$Role; Run=$entry.Run; Mode=$entry.Mode }
    if ($Role -eq 'client') { $params.Address=$Address }
    & (Join-Path $PSScriptRoot 'Launch-S3.ps1') @params
    $physics = Join-Path $PSScriptRoot ("results/s3-{0}-{1}-{2}-physics.jsonl" -f $entry.Run,$entry.Mode,$Role)
    if (!(Test-Path -LiteralPath $physics)) { throw "Missing physics trace: $physics" }
    $last = Get-Content -LiteralPath $physics -Tail 1 | ConvertFrom-Json
    if ($last.event -ne 'finish' -or $last.reason -notin @('completed','host_finished') -or !$last.physical_miss) {
        throw "Incomplete run $($entry.Run) $($entry.Mode). Preserve results: $physics"
    }
}
Write-Host 'All six runs completed. Send the results folder.'
