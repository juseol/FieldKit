<#
.SYNOPSIS
Collects one JPEG snapshot per camera on Windows.
.DESCRIPTION
Dahua and Hanwha snapshots use each vendor's HTTP API with Digest authentication.
.EXAMPLE
.\camera_snapshot_collector_for_win.ps1 -Vendor dahua -Range 100-101
.EXAMPLE
.\camera_snapshot_collector_for_win.ps1 -Vendor dahua -Ip 192.168.50.108 -Channel 1
.EXAMPLE
.\camera_snapshot_collector_for_win.ps1 -Vendor hanwha -Ip 192.168.0.100 -Channel 0 -Profile 2
#>
[CmdletBinding()]
param(
    [ValidateSet('dahua','hanwha')][string]$Vendor = 'dahua',
    [string]$OutputDir = (Join-Path -Path (Get-Location).Path -ChildPath (Get-Date -Format 'yyyyMMdd_HHmm')),
    [string]$User = 'admin',
    [string]$Password = 'Hparcs12',
    [int]$Channel = -1,
    [ValidateRange(0,999)][int]$Profile = 2,
    [ValidateRange(1,3600)][int]$Timeout = 5,
    [string]$IpPrefix = '192.168.50',
    [Alias('Ranges')][string[]]$Range = @('108-108'),
    [Alias('Ips')][string[]]$Ip = @()
)

$ErrorActionPreference = 'Stop'

# Windows PowerShell 5.1 does not always load System.Net.Http automatically.
try {
    Add-Type -AssemblyName System.Net.Http -ErrorAction Stop
} catch {
    throw "System.Net.Http could not be loaded. Install/enable .NET Framework 4.5 or later. $($_.Exception.Message)"
}

function Test-IPv4([string]$Value) {
    $parsed = $null
    [System.Net.IPAddress]::TryParse($Value, [ref]$parsed) -and
        $parsed.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork
}

function Get-TargetIps {
    if ($Ip.Count) { return $Ip }
    foreach ($item in $Range) {
        if ($item -notmatch '^(\d+)-(\d+)$') { throw "Invalid range: $item (use START-END)" }
        $start = [int]$Matches[1]; $end = [int]$Matches[2]
        if ($start -gt $end -or $start -lt 0 -or $end -gt 255) { throw "Invalid range: $item" }
        for ($i = $start; $i -le $end; $i++) { "$IpPrefix.$i" }
    }
}

function Invoke-DigestDownload([string]$Uri, [string]$Destination) {
    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.Credentials = [System.Net.NetworkCredential]::new($User, $Password)
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($Timeout)
    try {
        $response = $client.GetAsync($Uri).GetAwaiter().GetResult()
        $response.EnsureSuccessStatusCode() | Out-Null
        $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        if (-not $bytes.Length) { throw 'Empty response' }
        [System.IO.File]::WriteAllBytes($Destination, $bytes)
    } finally { $client.Dispose(); $handler.Dispose() }
}

if ($Channel -lt 0) { $Channel = if ($Vendor -eq 'dahua') { 1 } else { 0 } }
if (($Vendor -eq 'dahua' -and $Channel -lt 1) -or ($Vendor -eq 'hanwha' -and $Channel -lt 0)) {
    throw "Invalid channel $Channel for $Vendor"
}
if ([string]::IsNullOrWhiteSpace($OutputDir)) { throw 'OutputDir cannot be empty' }

$targets = @(Get-TargetIps)
foreach ($target in $targets) { if (-not (Test-IPv4 $target)) { throw "Invalid IPv4 address: $target" } }

[System.IO.Directory]::CreateDirectory($OutputDir) | Out-Null
$ok = 0; $failed = 0
foreach ($target in $targets) {
    $output = Join-Path $OutputDir "$target.jpg"
    Write-Host ('=' * 60)
    Write-Host "[SNAPSHOT] $target ($Vendor)"
    try {
        if ($Vendor -eq 'dahua') {
            $url = "http://${target}/cgi-bin/snapshot.cgi?channel=$Channel"
        } else {
            $url = "http://${target}/stw-cgi/video.cgi?msubmenu=snapshot&action=view&Channel=$Channel&Profile=$Profile"
        }
        Write-Host "URL: $url"
        Invoke-DigestDownload $url $output
        Write-Host '[RESULT] OK'; $ok++
    } catch {
        Remove-Item -LiteralPath $output -Force -ErrorAction SilentlyContinue
        Write-Warning $_.Exception.Message
        Write-Host '[RESULT] FAIL'; $failed++
    }
}
Write-Host ('=' * 60)
Write-Host "[SUMMARY] OK=$ok FAIL=$failed OUTPUT_DIR=$OutputDir"
if ($failed) { exit 1 }
