<#
.SYNOPSIS
Reads or converts network settings for multiple Dahua or Hanwha cameras.
.DESCRIPTION
The input file contains one mapping per line: OLD_IP NEW_IP. Blank lines and
lines beginning with # are ignored. DNS is preserved unless -PrimaryDns or
-SecondaryDns is explicitly supplied.
.EXAMPLE
.\camera_network_converter_for_win.ps1 status .\ip_list.txt -Vendor dahua
.EXAMPLE
.\camera_network_converter_for_win.ps1 convert .\ip_list.txt -Vendor hanwha
.EXAMPLE
.\camera_network_converter_for_win.ps1 convert .\ip_list.txt -Gateway 192.168.50.254 -PrimaryDns 8.8.8.8
#>
[CmdletBinding()]
param(
    [Parameter(Position=0, Mandatory=$true)]
    [ValidateSet('status','convert')]
    [string]$Mode,

    [Parameter(Position=1, Mandatory=$true)]
    [ValidateNotNullOrEmpty()]
    [string]$IpListFile,

    [ValidateSet('dahua','hanwha')]
    [string]$Vendor = 'dahua',

    [string]$User = 'admin',
    [string]$Password = 'Hparcs12',
    [ValidateRange(1,3600)][int]$Timeout = 5,
    [ValidateRange(0,60)][int]$VerifyDelay = 2,

    # If omitted, the gateway is NEW_IP with its last octet replaced by 1.
    [string]$Gateway,
    [string]$SubnetMask = '255.255.255.0',
    [ValidateRange(1,32)][int]$PrefixLength = 24,
    [string]$PrimaryDns,
    [string]$SecondaryDns,

    # Dahua only. If omitted, Network.DefaultInterface is used, then eth0.
    [string]$InterfaceName
)

$ErrorActionPreference = 'Stop'

try {
    Add-Type -AssemblyName System.Net.Http -ErrorAction Stop
} catch {
    throw "System.Net.Http could not be loaded. Install/enable .NET Framework 4.5 or later. $($_.Exception.Message)"
}

function Test-IPv4([string]$Value) {
    $parsed = $null
    [Net.IPAddress]::TryParse($Value, [ref]$parsed) -and
        $parsed.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork
}

function Get-AutomaticGateway([string]$Address) {
    $parts = $Address.Split('.')
    return "$($parts[0]).$($parts[1]).$($parts[2]).1"
}

function Read-IpMappings([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "IP list file not found: $Path"
    }

    $result = @()
    $lineNumber = 0
    foreach ($rawLine in Get-Content -LiteralPath $Path) {
        $lineNumber++
        $line = $rawLine.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $columns = @($line -split '\s+')
        if ($columns.Count -ne 2) {
            throw "Invalid line $lineNumber in '$Path': expected OLD_IP NEW_IP"
        }
        if (-not (Test-IPv4 $columns[0])) { throw "Invalid old IP at line ${lineNumber}: $($columns[0])" }
        if (-not (Test-IPv4 $columns[1])) { throw "Invalid new IP at line ${lineNumber}: $($columns[1])" }
        $result += [pscustomobject]@{ OldIp=$columns[0]; NewIp=$columns[1]; Line=$lineNumber }
    }
    if (-not $result.Count) { throw "No IP mappings found in: $Path" }

    $duplicateOld = @($result | Group-Object OldIp | Where-Object Count -gt 1)
    $duplicateNew = @($result | Group-Object NewIp | Where-Object Count -gt 1)
    if ($duplicateOld.Count) { throw "Duplicate old IP(s): $(($duplicateOld.Name) -join ', ')" }
    if ($duplicateNew.Count) { throw "Duplicate new IP(s): $(($duplicateNew.Name) -join ', ')" }

    # Converting onto an address that is still occupied by another listed camera is unsafe.
    $oldSet = @{}; foreach ($item in $result) { $oldSet[$item.OldIp] = $true }
    $collisions = @($result | Where-Object { $_.NewIp -ne $_.OldIp -and $oldSet.ContainsKey($_.NewIp) })
    if ($collisions.Count) {
        throw "New IP overlaps an old IP in the same file: $(($collisions.NewIp) -join ', ')"
    }
    return $result
}

function Invoke-CameraRequest([string]$Uri) {
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.Credentials = [Net.NetworkCredential]::new($User, $Password)
    $client = [Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($Timeout)
    try {
        $response = $client.GetAsync($Uri).GetAwaiter().GetResult()
        $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $response.EnsureSuccessStatusCode() | Out-Null
        return $body
    } finally {
        $client.Dispose()
        $handler.Dispose()
    }
}

function Get-DahuaNetwork([string]$Address, [switch]$Quiet) {
    $uri = "http://${Address}/cgi-bin/configManager.cgi?action=getConfig&name=Network"
    $body = Invoke-CameraRequest $uri
    if (-not $Quiet) {
        Write-Host "URL: $uri"
        Write-Host $body
    }
    return $body
}

function Get-HanwhaNetwork([string]$Address, [switch]$Quiet) {
    $interfaceUri = "http://${Address}/stw-cgi/network.cgi?msubmenu=interface&action=view"
    $dnsUri = "http://${Address}/stw-cgi/network.cgi?msubmenu=dns&action=view"
    $interface = Invoke-CameraRequest $interfaceUri
    $dns = Invoke-CameraRequest $dnsUri
    if (-not $Quiet) {
        Write-Host "INTERFACE URL: $interfaceUri"
        Write-Host $interface
        Write-Host "DNS URL: $dnsUri"
        Write-Host $dns
    }
    return [pscustomobject]@{ Interface=$interface; Dns=$dns }
}

function Show-NetworkStatus([string]$Address) {
    Write-Host ('=' * 60)
    Write-Host "[STATUS] $Address ($Vendor)"
    try {
        if ($Vendor -eq 'dahua') { Get-DahuaNetwork $Address | Out-Null }
        else { Get-HanwhaNetwork $Address | Out-Null }
        Write-Host '[STATUS RESULT] OK'
        return $true
    } catch {
        Write-Warning $_.Exception.Message
        Write-Host '[STATUS RESULT] FAIL'
        return $false
    }
}

function Set-DahuaNetwork([string]$OldIp, [string]$NewIp, [string]$TargetGateway) {
    $current = Get-DahuaNetwork $OldIp -Quiet
    $networkInterface = $InterfaceName
    if (-not $networkInterface -and $current -match '(?m)^table\.Network\.DefaultInterface=(.+)\s*$') {
        $networkInterface = $Matches[1].Trim()
    }
    if (-not $networkInterface) { $networkInterface = 'eth0' }

    $parameters = @(
        "Network.$networkInterface.DhcpEnable=false",
        "Network.$networkInterface.IPAddress=$NewIp",
        "Network.$networkInterface.SubnetMask=$SubnetMask",
        "Network.$networkInterface.DefaultGateway=$TargetGateway"
    )
    if ($PrimaryDns) { $parameters += "Network.$networkInterface.DnsServers[0]=$PrimaryDns" }
    if ($SecondaryDns) { $parameters += "Network.$networkInterface.DnsServers[1]=$SecondaryDns" }
    $uri = "http://${OldIp}/cgi-bin/configManager.cgi?action=setConfig&$($parameters -join '&')"
    Write-Host "INTERFACE: $networkInterface"
    Write-Host "SET URL: $uri"
    return (Invoke-CameraRequest $uri)
}

function Set-HanwhaNetwork([string]$OldIp, [string]$NewIp, [string]$TargetGateway) {
    # SUNAPI exposes DNS separately. Set it while the old IP is still reachable.
    if ($PrimaryDns -or $SecondaryDns) {
        $dnsParameters = @('msubmenu=dns','action=set')
        if ($PrimaryDns) { $dnsParameters += "PrimaryDNS=$PrimaryDns" }
        if ($SecondaryDns) { $dnsParameters += "SecondaryDNS=$SecondaryDns" }
        $dnsUri = "http://${OldIp}/stw-cgi/network.cgi?$($dnsParameters -join '&')"
        Write-Host "DNS SET URL: $dnsUri"
        $dnsResult = Invoke-CameraRequest $dnsUri
        if ($dnsResult) { Write-Host $dnsResult }
    }

    $uri = "http://${OldIp}/stw-cgi/network.cgi?msubmenu=interface&action=set&IPv4Type=Manual&IPv4Address=$NewIp&IPv4PrefixLength=$PrefixLength&IPv4Gateway=$TargetGateway"
    Write-Host "SET URL: $uri"
    return (Invoke-CameraRequest $uri)
}

function Test-NewAddress([string]$Address, [string]$ExpectedGateway) {
    if ($VerifyDelay -gt 0) { Start-Sleep -Seconds $VerifyDelay }
    try {
        if ($Vendor -eq 'dahua') {
            $status = Get-DahuaNetwork $Address -Quiet
            $valid = $status -match "(?m)\.IPAddress=$([regex]::Escape($Address))\s*$" -and
                     $status -match "(?m)\.DefaultGateway=$([regex]::Escape($ExpectedGateway))\s*$"
            if ($PrimaryDns) { $valid = $valid -and $status -match "(?m)\.DnsServers\[0\]=$([regex]::Escape($PrimaryDns))\s*$" }
            if ($SecondaryDns) { $valid = $valid -and $status -match "(?m)\.DnsServers\[1\]=$([regex]::Escape($SecondaryDns))\s*$" }
            return $valid
        }
        $status = Get-HanwhaNetwork $Address -Quiet
        $valid = $status.Interface -match "(?m)^IPv4Address=$([regex]::Escape($Address))\s*$" -and
                 $status.Interface -match "(?m)^IPv4Gateway=$([regex]::Escape($ExpectedGateway))\s*$"
        if ($PrimaryDns) { $valid = $valid -and $status.Dns -match "(?m)^PrimaryDNS=$([regex]::Escape($PrimaryDns))\s*$" }
        if ($SecondaryDns) { $valid = $valid -and $status.Dns -match "(?m)^SecondaryDNS=$([regex]::Escape($SecondaryDns))\s*$" }
        return $valid
    } catch {
        Write-Warning "Verification at new IP failed: $($_.Exception.Message)"
        return $false
    }
}

foreach ($value in @($Gateway,$SubnetMask,$PrimaryDns,$SecondaryDns)) {
    if ($value -and -not (Test-IPv4 $value)) { throw "Invalid IPv4 option value: $value" }
}

$mappings = @(Read-IpMappings $IpListFile)
$ok = 0; $failed = 0

foreach ($mapping in $mappings) {
    if ($Mode -eq 'status') {
        if (Show-NetworkStatus $mapping.OldIp) { $ok++ } else { $failed++ }
        continue
    }

    $targetGateway = if ($Gateway) { $Gateway } else { Get-AutomaticGateway $mapping.NewIp }
    Write-Host ('=' * 60)
    Write-Host "[CONVERT] $($mapping.OldIp) -> $($mapping.NewIp) ($Vendor)"
    Write-Host "GATEWAY: $targetGateway"
    Write-Host "SUBNET: $(if ($Vendor -eq 'dahua') { $SubnetMask } else { "/$PrefixLength" })"
    Write-Host "DNS: $(if ($PrimaryDns -or $SecondaryDns) { "$PrimaryDns, $SecondaryDns" } else { 'preserve existing' })"

    $requestSucceeded = $false
    try {
        $body = if ($Vendor -eq 'dahua') {
            Set-DahuaNetwork $mapping.OldIp $mapping.NewIp $targetGateway
        } else {
            Set-HanwhaNetwork $mapping.OldIp $mapping.NewIp $targetGateway
        }
        if ($body) { Write-Host $body }
        $requestSucceeded = $true
    } catch {
        # A camera may close the old-IP connection as soon as its address changes.
        Write-Warning "Set request did not complete normally: $($_.Exception.Message)"
    }

    if (Test-NewAddress $mapping.NewIp $targetGateway) {
        Write-Host '[CONVERT RESULT] OK (verified at new IP)'
        $ok++
    } else {
        if ($requestSucceeded) { Write-Warning 'Set request returned, but the new IP could not be verified.' }
        Write-Host '[CONVERT RESULT] FAIL'
        $failed++
    }
}

Write-Host ('=' * 60)
Write-Host "[SUMMARY] MODE=$Mode VENDOR=$Vendor OK=$ok FAIL=$failed"
if ($failed) { exit 1 }
