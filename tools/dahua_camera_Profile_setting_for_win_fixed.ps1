# LOCAL MODIFIED COPY - not the repository version.
# Source: apgs-docker/sh/dahua_camera_Profile_setting_for_win.ps1 (commit 38b17c1a)
# Changes are marked with [LOCAL FIX 1..3]. Everything else is unchanged.
<#
.SYNOPSIS
Reads or changes Dahua camera profiles and system settings on Windows.
.EXAMPLE
.\dahua_camera_Profile_setting_for_win.ps1 status
.EXAMPLE
.\dahua_camera_Profile_setting_for_win.ps1 set -Profile 2 -Resolution 1920x1080 -FrameRate 4 -MaxBitrate 8192
.EXAMPLE
.\dahua_camera_Profile_setting_for_win.ps1 multicast -Range 100-130 -MulticastRange 100-130
.EXAMPLE
.\dahua_camera_Profile_setting_for_win.ps1 passwd -Ip 192.168.1.110 -Password admin123 -NewPassword Hparcs12
#>
[CmdletBinding()]
param(
    [Parameter(Position=0, Mandatory=$true)]
    [ValidateSet('status','set','color','osd','ntp','ntsc','auto_restart_off','exposure','fisheye','multicast','passwd','reboot')]
    [string]$Mode,
    [ValidateRange(1,3)][int]$Profile = 1,
    [string]$Resolution,
    [double]$FrameRate = 0,
    [Alias('Bitrate')][int]$MaxBitrate = 0,
    [ValidateSet('H264','H.264','H265','H.265','MJPG','MPEG4','MPEG-4')][string]$EncodingType = 'H265',
    [ValidateSet('CBR','VBR')][string]$BitrateControlType,
    [int]$GovLength = 0,
    [string]$User = 'admin', [string]$Password = 'Hparcs12', [string]$NewPassword = 'Hparcs12',
    [ValidateRange(1,3600)][int]$Timeout = 5,
    [string]$IpPrefix = '192.168.50',
    [Alias('Ranges')][string[]]$Range = @('108-108','108-108'),
    [Alias('Ips')][string[]]$Ip = @(),
    [string]$MulticastPrefix = '224.0.0',
    [string[]]$MulticastRange = @('100-130','140-180'),
    [ValidateRange(1,65535)][int]$MulticastPort = 12000,
    [ValidateRange(0,99)][int]$MulticastRtpIndex = 1,
    [ValidateRange(0,99)][int]$ChannelIndex = 0,
    [ValidateRange(0,99)][int]$DayNightSceneIndex = 0
)

$ErrorActionPreference = 'Stop'

# Windows PowerShell 5.1 does not always load System.Net.Http automatically.
try {
    Add-Type -AssemblyName System.Net.Http -ErrorAction Stop
} catch {
    throw "System.Net.Http could not be loaded. Install/enable .NET Framework 4.5 or later. $($_.Exception.Message)"
}

function Expand-Ranges([string]$Prefix, [string[]]$Items) {
    foreach ($item in $Items) {
        if ($item -notmatch '^(\d+)-(\d+)$') { throw "Invalid range: $item" }
        $first=[int]$Matches[1]; $last=[int]$Matches[2]
        if ($first -gt $last -or $first -lt 0 -or $last -gt 255) { throw "Invalid range: $item" }
        for ($n=$first; $n -le $last; $n++) { "$Prefix.$n" }
    }
}
function Test-IPv4([string]$Value) {
    $parsed=$null
    [Net.IPAddress]::TryParse($Value,[ref]$parsed) -and $parsed.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork
}
function Invoke-Camera([string]$Uri) {
    $handler=[Net.Http.HttpClientHandler]::new()
    $handler.Credentials=[Net.NetworkCredential]::new($User,$Password)
    $client=[Net.Http.HttpClient]::new($handler); $client.Timeout=[TimeSpan]::FromSeconds($Timeout)
    try {
        $response=$client.GetAsync($Uri).GetAwaiter().GetResult()
        $body=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $response.EnsureSuccessStatusCode() | Out-Null
        return $body
    } finally { $client.Dispose(); $handler.Dispose() }
}
function Invoke-Operation([string]$Label,[string]$Address,[string]$Uri,[string]$DisplayUri=$Uri) {
    Write-Host ('=' * 60); Write-Host "[$Label] $Address"; Write-Host "URL: $DisplayUri"
    try { $result=Invoke-Camera $Uri; if ($result) { Write-Host $result }; Write-Host "[$Label RESULT] OK"; return $true }
    catch { Write-Warning $_.Exception.Message; Write-Host "[$Label RESULT] FAIL"; return $false }
}
function Get-Status([string]$Address) {
    $a="http://${Address}/cgi-bin/configManager.cgi?action=getConfig&name=Encode"
    $b="http://${Address}/cgi-bin/configManager.cgi?action=getConfig&name=VideoInDayNight"
    $one=Invoke-Operation 'ENCODE STATUS' $Address $a
    $two=Invoke-Operation 'DAY-NIGHT STATUS' $Address $b
    return ($one -and $two)
}

$defaults=@{
  1=@('2048x2048',30,8192,'VBR',60)
  2=@('1536x1536',4,2048,'CBR',4)
  3=@('3008x3000',4,2048,'CBR',4)
}[$Profile]
if (-not $Resolution) { $Resolution=$defaults[0] }
if ($Resolution -notmatch '^(\d+)x(\d+)$') { throw "Invalid resolution: $Resolution" }
$width=$Matches[1]; $height=$Matches[2]
if ($FrameRate -le 0) { $FrameRate=$defaults[1] }
if ($MaxBitrate -le 0) { $MaxBitrate=$defaults[2] }
if (-not $BitrateControlType) { $BitrateControlType=$defaults[3] }
if ($GovLength -le 0) { $GovLength=$defaults[4] }
$compression = switch ($EncodingType.ToUpperInvariant()) { 'H264' {'H.264'} 'H265' {'H.265'} 'MPEG-4' {'MPEG4'} default {$EncodingType.ToUpperInvariant()} }

# [LOCAL FIX 1] Wrap the whole if/else in @() so a single target stays an array.
# Before: one target collapsed to a string and $targets[0] returned its first character ("1").
$targets = @(if ($Ip.Count) { $Ip } else { Expand-Ranges $IpPrefix $Range })
foreach ($target in $targets) { if (-not (Test-IPv4 $target)) { throw "Invalid IPv4 address: $target" } }
if ($Mode -eq 'passwd' -and [string]::IsNullOrEmpty($NewPassword)) { throw 'NewPassword cannot be empty' }

$multicastTargets=@()
if ($Mode -eq 'multicast') {
    if ($Ip.Count) { $multicastTargets=@($targets | ForEach-Object { "$MulticastPrefix.$(($_ -split '\.')[-1])" }) }
    else {
        if ($Range.Count -ne $MulticastRange.Count) { throw 'Range and MulticastRange counts differ' }
        for ($i=0; $i -lt $Range.Count; $i++) {
            if ($Range[$i] -notmatch '^(\d+)-(\d+)$') { throw "Invalid range: $($Range[$i])" }
            $ipSize=[int]$Matches[2]-[int]$Matches[1]
            if ($MulticastRange[$i] -notmatch '^(\d+)-(\d+)$') { throw "Invalid multicast range: $($MulticastRange[$i])" }
            if ($ipSize -ne ([int]$Matches[2]-[int]$Matches[1])) { throw "Range size mismatch at index $i" }
        }
        $multicastTargets=@(Expand-Ranges $MulticastPrefix $MulticastRange)
    }
}

$failed=0
for ($i=0; $i -lt $targets.Count; $i++) {
    $target=$targets[$i]; $base="http://${target}/cgi-bin"
    # [LOCAL FIX 2] Reset $uri/$query per target. Before: $uri kept the first camera's URL,
    # so every later target was sent to the first camera.
    $label=$Mode.ToUpperInvariant(); $display=$null; $uri=$null; $query=$null
    switch ($Mode) {
      'status' { if (-not (Get-Status $target)) { $failed++ } }
      'set' {
        $path = @("Encode[$ChannelIndex].MainFormat[0]","Encode[$ChannelIndex].ExtraFormat[0]","Encode[$ChannelIndex].ExtraFormat[1]")[$Profile-1]
        $query="action=setConfig&$path.VideoEnable=true&$path.Video.resolution=$Resolution&$path.Video.Width=$width&$path.Video.Height=$height&$path.Video.FPS=$FrameRate&$path.Video.BitRate=$MaxBitrate&$path.Video.Compression=$compression&$path.Video.BitRateControl=$BitrateControlType&$path.Video.GOP=$GovLength"
      }
      'color' { $query="action=setConfig&VideoInDayNight[$ChannelIndex][$DayNightSceneIndex].Mode=Color" }
      'osd' { $query="action=setConfig&VideoWidget[$ChannelIndex].ChannelTitle.EncodeBlend=false&VideoWidget[$ChannelIndex].TimeTitle.EncodeBlend=false" }
      'ntp' { $query='action=setConfig&NTP.Address=time.windows.com&NTP.Enable=true' }
      'ntsc' { $query='action=setConfig&VideoStandard=NTSC' }
      'auto_restart_off' { $query='action=setConfig&AutoMaintain.AutoRebootEnable=false' }
      'exposure' { $query="action=setConfig&VideoInExposure[$ChannelIndex][0].Mode=0" }
      'fisheye' { $query="action=setConfig&FishEye[$ChannelIndex].CalibrateMode=Original" }
      'multicast' { $m=$multicastTargets[$i]; $query="action=setConfig&Multicast.RTP[$MulticastRtpIndex].Enable=true&Multicast.RTP[$MulticastRtpIndex].MulticastAddr=$m&Multicast.RTP[$MulticastRtpIndex].Port=$MulticastPort" }
      'passwd' {
        $eu=[Uri]::EscapeDataString($User); $en=[Uri]::EscapeDataString($NewPassword); $eo=[Uri]::EscapeDataString($Password)
        $uri="$base/userManager.cgi?action=modifyPassword&name=$eu&pwd=$en&pwdOld=$eo"
        $display="$base/userManager.cgi?action=modifyPassword&name=$eu&pwd=******&pwdOld=******"
      }
      'reboot' { $uri="$base/magicBox.cgi?action=reboot" }
    }
    # [LOCAL FIX 3] 'continue' inside switch does not skip the rest of the for body,
    # so status mode sent one extra empty request. Skip it here instead.
    if ($Mode -eq 'status') { continue }
    if (-not $uri) { $uri="$base/configManager.cgi?$query" }
    if (-not $display) { $display=$uri }
    $success=Invoke-Operation $label $target $uri $display
    if (-not $success) { $failed++; continue }
    if ($Mode -in @('set','color')) { Write-Host "[VERIFY AFTER $label] $target"; if (-not (Get-Status $target)) { $failed++ } }
}
if ($failed) { exit 1 }
