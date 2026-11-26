<#
현장 카메라 작업 키트 - 메뉴 (IP 할당 / 카메라 설정 / 이미지 수집)
  실행    : 키트 폴더의 "현장작업_실행.bat" 더블클릭
  구조    : app\ (이 프로그램)  tools\ (작업 스크립트)  sites\<현장>\ (현장 설정)  output\<현장>\ (로그/이미지)
  테스트용: -Site <현장> -Group <대역> -Action ping|convert [-RawDir <폴더>]
#>
param(
    [string]$Site   = '',
    [string]$Group  = '',
    [string]$Action = '',
    [string]$RawDir = ''
)

$ErrorActionPreference = 'Stop'
$KitRoot  = Split-Path $PSScriptRoot
$App      = Import-PowerShellDataFile (Join-Path $PSScriptRoot 'settings.psd1')
$SitesDir = Join-Path $KitRoot 'sites'
$OutRoot  = Join-Path $KitRoot 'output'
$NewSiteScript = Join-Path $PSScriptRoot 'new_site.ps1'

$Scripts = @{
    Profile  = Join-Path $KitRoot 'tools\dahua_camera_Profile_setting_for_win_fixed.ps1'
    Network  = Join-Path $KitRoot 'tools\camera_network_converter_for_win.ps1'
    Snapshot = Join-Path $KitRoot 'tools\camera_snapshot_collector_for_win.ps1'
}

########################################
# 현장 불러오기
########################################
function Get-SiteNames {
    @(Get-ChildItem $SitesDir -Directory | Where-Object { $_.Name -notlike '_*' } | Sort-Object Name | ForEach-Object Name)
}

function Import-Site([string]$Name) {
    $dir = Join-Path $SitesDir $Name
    if (-not (Test-Path (Join-Path $dir 'site_config.psd1'))) { throw "현장 설정 없음: $dir" }
    $script:Cfg     = Import-PowerShellDataFile (Join-Path $dir 'site_config.psd1')
    $script:Devices = @(Import-Csv (Join-Path $dir 'cameras.csv'))
    $script:Cams    = @($script:Devices | Where-Object { $_.Type -eq 'CAM' })
    $script:IpList  = Join-Path $dir 'ip_list.txt'
    $script:SiteDir = $dir
    $script:NameOf  = @{}
    foreach ($c in $script:Cams) { $script:NameOf[$c.IP] = $c.Name }
    $script:Expected = if ($script:Cfg.ExpectedSize) { $script:Cfg.ExpectedSize } else { $App.ExpectedSize }
    $script:LogDir  = Join-Path $OutRoot "$Name\logs"
    $script:ShotDir = Join-Path $OutRoot "$Name\snapshots"
    New-Item -ItemType Directory -Force $script:LogDir, $script:ShotDir | Out-Null
    $script:G = $script:Cfg.Groups[0]
}

function Select-Site {
    while ($true) {
        Clear-Host
        $names = @(Get-SiteNames)
        Write-Host '==================================================================' -ForegroundColor DarkCyan
        Write-Host ' 현장 카메라 작업 키트 - 현장 선택' -ForegroundColor Cyan
        Write-Host '==================================================================' -ForegroundColor DarkCyan
        for ($i = 0; $i -lt $names.Count; $i++) { Write-Host ("  {0,2}. {1}" -f ($i + 1), $names[$i]) }
        Write-Host ''
        Write-Host '   A. 새 현장 추가 (apgs-docker README 장비표로 자동 생성)'
        Write-Host '   Q. 종료'
        $c = (Read-Host '선택').Trim()
        if ($c -match '^[Qq]$') { return $null }
        if ($c -match '^[Aa]$') { Add-Site; continue }
        if ($c -match '^\d+$' -and [int]$c -ge 1 -and [int]$c -le $names.Count) { return $names[[int]$c - 1] }
    }
}

function Add-Site {
    $name = (Read-Host '현장 코드 (저장소 data 폴더 이름과 같게, 예: EUMCSeoul)').Trim()
    if (-not $name) { return }
    $force = $false
    if (Test-Path (Join-Path $SitesDir $name)) {
        $ans = Read-Host "$name 은 이미 있습니다. README 로 다시 만들면 site_config/cameras/ip_list 를 덮어씁니다. 덮어쓰려면 Y"
        if ($ans -ne 'Y' -and $ans -ne 'y') { return }
        $force = $true
    }
    try { & $NewSiteScript -Site $name -Force:$force } catch { Write-Host "실패: $($_.Exception.Message)" -ForegroundColor Red }
    Read-Host '계속하려면 Enter' | Out-Null
}

########################################
# 공통
########################################
function Get-LaptopIpFor($Grp) {
    if ($Grp.LaptopIp) { return $Grp.LaptopIp }
    return "$($Grp.IpPrefix).$($App.LaptopHost)"
}

function Get-GroupIps {
    $a, $b = $script:G.Range -split '-'
    [int]$a..[int]$b | ForEach-Object { "$($script:G.IpPrefix).$_" }
}

function Get-CamLabel([string]$Ip) {
    if ($script:NameOf.ContainsKey($Ip)) { return "$Ip ($($script:NameOf[$Ip]))" }
    return $Ip
}

function New-LogPath([string]$Name) {
    Join-Path $script:LogDir ('{0}_{1}_{2}.txt' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $script:G.Key, $Name)
}

# 작업 스크립트를 별도 PowerShell 로 실행하고 화면+로그에 남긴다. 반환값: 종료 코드
function Invoke-Tool([string]$ScriptPath, [string[]]$Arguments, [string]$LogName) {
    $log = New-LogPath $LogName
    Write-Host ''
    Write-Host (">> {0} {1}" -f (Split-Path $ScriptPath -Leaf), ($Arguments -join ' ')) -ForegroundColor Cyan
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScriptPath @Arguments 2>&1 |
            Tee-Object -FilePath $log | Out-Host
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    Write-Host "로그: $log" -ForegroundColor DarkGray
    return $code
}

function Confirm-Run([string]$What, [string]$TargetText) {
    Write-Host ''
    Write-Host "[$What] 대상: $TargetText" -ForegroundColor Yellow
    $ans = Read-Host '실행하려면 Y 입력 (그 외는 취소)'
    return ($ans -eq 'Y' -or $ans -eq 'y')
}

# 대상 선택: 대역 전체 또는 1대 (IP 끝자리)
function Select-Target {
    $ips = @(Get-GroupIps)
    $in = Read-Host "대상: Enter = 대역 전체 ($($ips[0]) ~ $($ips[-1]), $($ips.Count)대) / 1대만 하려면 IP 끝자리 입력 (예: 105)"
    if ([string]::IsNullOrWhiteSpace($in)) {
        return @{ All = $true; Args = @('-IpPrefix', $script:G.IpPrefix, '-Range', $script:G.Range)
                  Ips = $ips; Text = "$($ips[0]) ~ $($ips[-1]) ($($ips.Count)대)" }
    }
    if ($in -notmatch '^\d{1,3}$' -or [int]$in -gt 254) { Write-Host '잘못된 입력' -ForegroundColor Red; return $null }
    $ip = "$($script:G.IpPrefix).$in"
    return @{ All = $false; Args = @('-Ip', $ip); Ips = @($ip); Text = (Get-CamLabel $ip) }
}

function Get-GroupVendor {
    if ($script:G.Vendor) { return $script:G.Vendor }
    return $script:Cfg.Vendor
}

function Test-DahuaOnly {
    $v = Get-GroupVendor
    if ($v -ne 'dahua') {
        Write-Host "이 대역은 제조사가 '$v' 입니다. 카메라 설정 스크립트는 다후아 전용이라 실행하지 않습니다." -ForegroundColor Red
        return $false
    }
    return $true
}

########################################
# 연결 확인
########################################
function Test-Reach([string[]]$Ips, [int]$TimeoutMs = 700) {
    foreach ($ip in $Ips) {
        $p = New-Object System.Net.NetworkInformation.Ping
        $up = $false
        try { $up = ($p.Send($ip, $TimeoutMs).Status -eq 'Success') } catch { $up = $false } finally { $p.Dispose() }
        [pscustomobject]@{ IP = $ip; Up = $up }
    }
}

function Show-Reach {
    $ips = @(Get-GroupIps)
    Write-Host "ping 확인 중... ($($ips.Count)대)"
    $r = @(Test-Reach $ips)
    $down = @($r | Where-Object { -not $_.Up })
    Write-Host ("응답 {0}대 / 무응답 {1}대" -f ($r.Count - $down.Count), $down.Count) -ForegroundColor $(if ($down.Count) { 'Yellow' } else { 'Green' })
    foreach ($d in $down) { Write-Host ("  무응답: {0}" -f (Get-CamLabel $d.IP)) }
    $log = New-LogPath 'ping'
    $r | ForEach-Object { "{0}`t{1}" -f (Get-CamLabel $_.IP), $(if ($_.Up) { 'OK' } else { 'NO' }) } | Set-Content $log -Encoding UTF8
    Write-Host "로그: $log" -ForegroundColor DarkGray
}

function Wait-AfterReboot([string[]]$Ips) {
    Write-Host '재부팅 대기: 60초 뒤부터 응답 확인 (최대 4분)' -ForegroundColor Yellow
    Start-Sleep -Seconds 60
    $deadline = (Get-Date).AddMinutes(3)
    do {
        $down = @(Test-Reach $Ips 500 | Where-Object { -not $_.Up })
        if (-not $down.Count) { Write-Host '모든 카메라 응답 확인' -ForegroundColor Green; return $true }
        Write-Host "아직 무응답 $($down.Count)대... 10초 뒤 다시 확인"
        Start-Sleep -Seconds 10
    } while ((Get-Date) -lt $deadline)
    Write-Host '시간 안에 응답하지 않은 카메라:' -ForegroundColor Red
    foreach ($d in $down) { Write-Host "  $(Get-CamLabel $d.IP)" }
    return $false
}

########################################
# 노트북 IP
########################################
function Show-LaptopIp {
    $ad = Get-NetAdapter -Name $App.Adapter -ErrorAction SilentlyContinue
    if (-not $ad) { return "어댑터 '$($App.Adapter)' 없음 (app\settings.psd1 의 Adapter 확인)" }
    $ips = @(Get-NetIPAddress -InterfaceAlias $App.Adapter -AddressFamily IPv4 -ErrorAction SilentlyContinue |
             ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" })
    $state = if ($ad.Status -eq 'Up') { '연결됨' } else { '케이블 빠짐' }
    return "$($App.Adapter) [$state] $($ips -join ', ')"
}

function Set-LaptopIp {
    $ip = Get-LaptopIpFor $script:G
    if (-not (Confirm-Run '노트북 IP 변경' "$($App.Adapter) -> $ip / 255.255.255.0 (관리자 권한 창이 뜹니다)")) { return }
    $netshArgs = "interface ipv4 set address name=`"$($App.Adapter)`" static $ip 255.255.255.0"
    Start-Process -FilePath 'netsh.exe' -ArgumentList $netshArgs -Verb RunAs -Wait -WindowStyle Hidden
    Start-Sleep -Seconds 3
    Write-Host "현재: $(Show-LaptopIp)"
}

########################################
# IP 할당
########################################
function Get-IpListActiveCount {
    @(Get-Content $script:IpList -Encoding UTF8 | Where-Object { $_ -match '^\s*\d' }).Count
}

function Invoke-IpStatus {
    if (-not (Get-IpListActiveCount)) { Write-Host "ip_list 에 작업할 줄이 없습니다. E 로 파일을 열어 '#OLD_IP' 를 현재 IP로 바꾸세요." -ForegroundColor Red; return }
    Invoke-Tool $Scripts.Network @('status', $script:IpList, '-Vendor', $script:Cfg.Vendor) 'ip_status' | Out-Null
}

function Invoke-IpConvert {
    $n = Get-IpListActiveCount
    if (-not $n) { Write-Host "ip_list 에 작업할 줄이 없습니다. E 로 파일을 열어 '#OLD_IP' 를 현재 IP로 바꾸세요." -ForegroundColor Red; return }
    if (-not (Confirm-Run 'IP 변경' "ip_list 의 $n 줄 (기존IP -> 새IP)")) { return }
    Invoke-Tool $Scripts.Network @('convert', $script:IpList, '-Vendor', $script:Cfg.Vendor) 'ip_convert' | Out-Null
}

########################################
# 카메라 설정
########################################
$Steps = @(
    @{ Key = '1';  Mode = 'fisheye';          Desc = '어안 보정 모드 Original' }
    @{ Key = '2';  Mode = 'multicast';        Desc = '멀티캐스트 주소/포트' }
    @{ Key = '3';  Mode = 'ntp';              Desc = '시간 동기화 (time.windows.com)' }
    @{ Key = '4';  Mode = 'ntsc';             Desc = '영상 표준 NTSC' }
    @{ Key = '5';  Mode = 'reboot';           Desc = '재부팅 (응답 대기 포함)' }
    @{ Key = '6';  Mode = 'color';            Desc = '주야간 모드 Color' }
    @{ Key = '7';  Mode = 'exposure';         Desc = '노출 모드 0' }
    @{ Key = '8';  Mode = 'osd';              Desc = '화면 글자(OSD) 끄기' }
    @{ Key = '9';  Mode = 'set'; Profile = 1; Desc = 'Profile 1 메인 2048x2048' }
    @{ Key = '10'; Mode = 'set'; Profile = 2; Desc = 'Profile 2 보조1 1536x1536 (호모그래피용)' }
    @{ Key = '11'; Mode = 'set'; Profile = 3; Desc = 'Profile 3 보조2 3008x3000' }
    @{ Key = '12'; Mode = 'auto_restart_off'; Desc = '자동 재부팅 끄기 (권장 순서 밖, 선임 확인 후)' }
)

function Get-StepName($Step) {
    if ($Step.Mode -eq 'set') { return "set_profile$($Step.Profile)" }
    return $Step.Mode
}

function Get-StepArgs($Step, $Target) {
    $a = @($Step.Mode) + $Target.Args
    if ($Step.Mode -eq 'set') { $a += @('-Profile', [string]$Step.Profile) }
    if ($Step.Mode -eq 'multicast') {
        $a += @('-MulticastPrefix', $script:G.MulticastPrefix)
        if ($Target.All) { $a += @('-MulticastRange', $script:G.MulticastRange) }
    }
    return $a
}

function Invoke-Step($Step, $Target) {
    if ($Step.Mode -eq 'multicast' -and -not $script:G.MulticastPrefix) {
        Write-Host '이 대역의 MulticastPrefix 가 비어 있어 multicast 를 건너뜁니다 (sites\<현장>\site_config.psd1 에 입력).' -ForegroundColor Red
        return 1
    }
    $code = Invoke-Tool $Scripts.Profile (Get-StepArgs $Step $Target) (Get-StepName $Step)
    if ($Step.Mode -eq 'reboot') { Wait-AfterReboot $Target.Ips | Out-Null }
    return $code
}

function Invoke-CameraStatus {
    if (-not (Test-DahuaOnly)) { return }
    $t = Select-Target; if (-not $t) { return }
    Invoke-Tool $Scripts.Profile (@('status') + $t.Args) 'status' | Out-Null
}

function Invoke-FullSetup {
    if (-not (Test-DahuaOnly)) { return }
    $t = Select-Target; if (-not $t) { return }
    $order = $Steps | Where-Object { $_.Key -ne '12' }
    Write-Host ''
    Write-Host '권장 순서대로 실행합니다:' -ForegroundColor Yellow
    foreach ($s in $order) { Write-Host ("  {0,2}. {1,-15} {2}" -f $s.Key, (Get-StepName $s), $s.Desc) }
    if (-not (Confirm-Run '초기 설정 전체' $t.Text)) { return }
    foreach ($s in $order) {
        $code = Invoke-Step $s $t
        if ($code -ne 0) {
            Write-Host "[$(Get-StepName $s)] 실패가 있습니다. 위 화면/로그를 확인하세요." -ForegroundColor Red
            $ans = Read-Host '다음 단계로 계속하려면 Y (그 외는 중단)'
            if ($ans -ne 'Y' -and $ans -ne 'y') { Write-Host '중단했습니다.'; return }
        }
    }
    Write-Host '초기 설정 전체 완료' -ForegroundColor Green
}

function Invoke-OneStep {
    if (-not (Test-DahuaOnly)) { return }
    Write-Host ''
    foreach ($s in $Steps) { Write-Host ("  {0,2}. {1,-17} {2}" -f $s.Key, (Get-StepName $s), $s.Desc) }
    $k = Read-Host '실행할 번호'
    $s = $Steps | Where-Object { $_.Key -eq $k } | Select-Object -First 1
    if (-not $s) { Write-Host '잘못된 번호' -ForegroundColor Red; return }
    $t = Select-Target; if (-not $t) { return }
    if (-not (Confirm-Run (Get-StepName $s) $t.Text)) { return }
    Invoke-Step $s $t | Out-Null
}

########################################
# 이미지 수집 + png 변환/이름 변경
########################################
function Convert-Snapshots([string]$Src, [string]$Out) {
    Add-Type -AssemblyName System.Drawing
    New-Item -ItemType Directory -Force $Out | Out-Null
    $lines = @(); $bad = @(); $done = @{}
    $files = Get-ChildItem $Src -File -Recurse |
        Where-Object { $_.Extension -match '^\.(jpg|jpeg|bmp|png)$' -and $_.FullName -notlike "$Out*" } |
        Sort-Object Name
    foreach ($f in $files) {
        if ($f.BaseName -notmatch '^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})') { $lines += "SKIP  $($f.Name) (파일 이름이 IP로 시작하지 않음)"; continue }
        $ip = $Matches[1]
        if (-not $script:NameOf.ContainsKey($ip)) { $lines += "SKIP  $($f.Name) (어안카메라 목록에 없는 IP)"; continue }
        $name = $script:NameOf[$ip]
        if ($done.ContainsKey($name)) { $lines += "DUP   $name <- $($f.Name) (같은 카메라 파일이 이미 변환됨, 건너뜀)"; continue }
        $img = [System.Drawing.Image]::FromFile($f.FullName)
        try {
            $size = "$($img.Width)x$($img.Height)"
            $img.Save((Join-Path $Out "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        } finally { $img.Dispose() }
        $done[$name] = $true
        $flag = ''
        if ($size -ne $script:Expected) { $flag = "  [해상도 확인 필요: 기대값 $($script:Expected)]"; $bad += "$name $size" }
        $lines += "OK    $name.png <- $($f.Name)  $size$flag"
    }
    $missing = @($script:Cams | Where-Object { $_.IP.StartsWith("$($script:G.IpPrefix).") -and -not $done.ContainsKey($_.Name) } |
                 ForEach-Object { "$($_.Name) ($($_.IP))" })
    if ($missing.Count) { $lines += ''; $lines += "이 대역에서 이미지가 없는 카메라 $($missing.Count)대:"; $lines += ($missing | ForEach-Object { "  $_" }) }
    $lines | Set-Content (Join-Path $Out '변환목록.txt') -Encoding UTF8

    Write-Host ''
    Write-Host ("png 변환 {0}장 -> {1}" -f $done.Count, $Out) -ForegroundColor Green
    if ($bad.Count) {
        Write-Host "해상도가 $($script:Expected) 이 아닌 이미지 $($bad.Count)장 (호모그래피에 쓰기 전 확인):" -ForegroundColor Red
        $bad | Select-Object -First 10 | ForEach-Object { Write-Host "  $_" }
    }
    if ($missing.Count) { Write-Host "이 대역에서 이미지가 없는 카메라 $($missing.Count)대 (변환목록.txt 참고)" -ForegroundColor Yellow }
}

function Invoke-Snapshot {
    $t = Select-Target; if (-not $t) { return }
    if (-not (Confirm-Run '이미지 수집' $t.Text)) { return }
    $base = Join-Path $script:ShotDir ('{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmm'), $script:G.Key)
    $raw = Join-Path $base 'raw'
    Invoke-Tool $Scripts.Snapshot (@('-Vendor', (Get-GroupVendor), '-OutputDir', $raw) + $t.Args) 'snapshot' | Out-Null
    if (Test-Path $raw) {
        Convert-Snapshots $raw (Join-Path $base 'png')
        Start-Process explorer.exe $base
    }
}

function Invoke-ConvertFolder([string]$Path) {
    if (-not $Path) { $Path = (Read-Host '변환할 이미지 폴더 경로 (IP 이름 파일, 하위 폴더 포함)').Trim('"', ' ') }
    if (-not (Test-Path $Path)) { Write-Host "폴더 없음: $Path" -ForegroundColor Red; return }
    $out = Join-Path $script:ShotDir ('{0}_{1}_converted' -f (Get-Date -Format 'yyyyMMdd_HHmm'), $script:G.Key)
    Convert-Snapshots $Path $out
}

########################################
# 시작
########################################
if (-not $Site) {
    if ($Action) { throw '-Action 은 -Site 와 함께 써야 합니다.' }
    $Site = Select-Site
    if (-not $Site) { return }
}
Import-Site $Site
if ($Group) {
    $script:G = $script:Cfg.Groups | Where-Object { $_.Key -eq $Group } | Select-Object -First 1
    if (-not $script:G) { throw "$Site 에 없는 대역: $Group" }
}

if ($Action) {
    switch ($Action) {
        'ping'    { Show-Reach }
        'convert' { Invoke-ConvertFolder $RawDir }
        default   { throw "알 수 없는 Action: $Action" }
    }
    return
}

while ($true) {
    Clear-Host
    $mc = if ($script:G.MulticastPrefix) { "$($script:G.MulticastPrefix).$($script:G.MulticastRange)" } else { '미입력' }
    Write-Host '==================================================================' -ForegroundColor DarkCyan
    Write-Host " 현장 $($script:Cfg.Site)  |  대역 $($script:G.Key): $($script:G.Label)  |  $(Get-GroupVendor)" -ForegroundColor Cyan
    Write-Host "   카메라 $($script:G.IpPrefix).$($script:G.Range)   멀티캐스트 $mc"
    Write-Host "   노트북 $(Show-LaptopIp)   (이 대역 권장: $(Get-LaptopIpFor $script:G))"
    Write-Host '==================================================================' -ForegroundColor DarkCyan
    Write-Host '  P. 현장 바꾸기      G. 작업 대역 바꾸기'
    Write-Host '  N. 노트북 IP를 이 대역으로 맞추기 (관리자 권한)'
    Write-Host '  1. 연결 확인 (ping)'
    Write-Host '  ---- IP 할당 ----'
    Write-Host '  E. ip_list 파일 열기 (기존IP 입력)'
    Write-Host '  2. ip_list 대상 네트워크 조회'
    Write-Host '  3. IP 변경 실행'
    Write-Host '  ---- 카메라 설정 ----'
    Write-Host '  4. 카메라 설정 조회 (status)'
    Write-Host '  5. 초기 설정 전체 (권장 순서 11단계)'
    Write-Host '  6. 설정 하나만 실행'
    Write-Host '  ---- 이미지 ----'
    Write-Host '  7. 이미지 수집 + png 변환/이름 변경'
    Write-Host '  8. 이미 받은 이미지 폴더를 png로 변환'
    Write-Host '  ----'
    Write-Host '  C. 현장 설정 폴더 열기   L. 로그 폴더 열기   S. 이미지 폴더 열기   Q. 종료'
    $c = (Read-Host '선택').Trim().ToUpper()
    try {
        switch ($c) {
            'P' {
                $ns = Select-Site
                if (-not $ns) { return }
                Import-Site $ns
            }
            'G' {
                foreach ($g in $script:Cfg.Groups) { Write-Host "  $($g.Key): $($g.Label) ($($g.IpPrefix).$($g.Range))" }
                $k = Read-Host '대역 번호'
                $ng = $script:Cfg.Groups | Where-Object { $_.Key -eq $k } | Select-Object -First 1
                if ($ng) { $script:G = $ng } else { Write-Host '잘못된 대역' -ForegroundColor Red }
            }
            'N' { Set-LaptopIp }
            '1' { Show-Reach }
            'E' { Start-Process notepad.exe $script:IpList }
            '2' { Invoke-IpStatus }
            '3' { Invoke-IpConvert }
            '4' { Invoke-CameraStatus }
            '5' { Invoke-FullSetup }
            '6' { Invoke-OneStep }
            '7' { Invoke-Snapshot }
            '8' { Invoke-ConvertFolder '' }
            'C' { Start-Process explorer.exe $script:SiteDir }
            'L' { Start-Process explorer.exe $script:LogDir }
            'S' { Start-Process explorer.exe $script:ShotDir }
            'Q' { return }
            default { Write-Host '메뉴에 없는 입력입니다.' -ForegroundColor Red }
        }
    } catch {
        Write-Host "오류: $($_.Exception.Message)" -ForegroundColor Red
    }
    if ($c -in @('P', 'G', 'E', 'C', 'L', 'S')) { continue }
    Write-Host ''
    Read-Host '메뉴로 돌아가려면 Enter' | Out-Null
}
