<#
새 현장 폴더 만들기: apgs-docker 저장소의 data\<Site>\README.md 장비표를 읽어
sites\<Site>\ 에 site_config.psd1, cameras.csv, ip_list.txt 를 만든다.
저장소 파일은 읽기만 한다.

README 표 형식이 현장마다 달라서 칸 순서가 아니라 칸 내용으로 판별한다.
  이름  : 'xxx.CAM.001' / 'xxx.LPR.001' / 'xxx.THM.001' 형식 칸
  IP    : 224 로 시작하지 않는 IPv4 칸
  멀티캐스트 : 224 로 시작하는 IPv4 칸
  MAC   : aa:bb:cc:dd:ee:ff 형식 칸
  제조사 : Dahua / Hanwha 칸 (없으면 빈 값)
#>
param(
    [Parameter(Mandatory = $true)][string]$Site,
    [string]$RepoPath = '',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$KitRoot = Split-Path $PSScriptRoot
$App = Import-PowerShellDataFile (Join-Path $PSScriptRoot 'settings.psd1')
if (-not $RepoPath) { $RepoPath = $App.RepoPath }

$readme = Join-Path $RepoPath "data\$Site\README.md"
if (-not (Test-Path $readme)) { throw "README 없음: $readme (현장 코드 철자/저장소 경로 확인)" }

$outDir = Join-Path $KitRoot "sites\$Site"
if ((Test-Path $outDir) -and -not $Force) { throw "이미 있는 현장입니다: $outDir (덮어쓰려면 -Force)" }

########################################
# README 장비표 읽기
########################################
$ipRe  = '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$'
$macRe = '^[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}$'
$seen = @{}
$devices = foreach ($line in (Get-Content $readme -Encoding UTF8)) {
    if ($line -notmatch '^\s*\|') { continue }
    $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
    $name = $cells | Where-Object { $_ -match '\.(CAM|LPR|THM)\.\d{3}$' } | Select-Object -First 1
    if (-not $name) { continue }
    $ip = $cells | Where-Object { $_ -match $ipRe -and $_ -notmatch '^224\.' } | Select-Object -First 1
    if (-not $ip -or $seen.ContainsKey($name)) { continue }
    $seen[$name] = $true
    $null = $name -match '\.(CAM|LPR|THM)\.\d{3}$'
    $type = $Matches[1]
    [pscustomobject]@{
        Type      = $type
        Floor     = ($name -replace '\.(CAM|LPR|THM)\.\d{3}$', '')
        Name      = $name
        IP        = $ip
        Multicast = ($cells | Where-Object { $_ -match $ipRe -and $_ -match '^224\.' } | Select-Object -First 1)
        MAC       = ($cells | Where-Object { $_ -match $macRe } | Select-Object -First 1)
        Vendor    = ($cells | Where-Object { $_ -match '^(Dahua|Hanwha|Hikvision)$' } | Select-Object -First 1)
    }
}
$devices = @($devices)
$cams = @($devices | Where-Object Type -eq 'CAM')
if (-not $cams.Count) { throw "README 에서 어안카메라(.CAM.)를 찾지 못했습니다: $readme" }

########################################
# 대역(그룹) 계산: IP 앞 3자리 기준, 어안만
########################################
function Get-Prefix([string]$ip) { ($ip -split '\.')[0..2] -join '.' }
function Get-Last([string]$ip) { [int](($ip -split '\.')[3]) }

$vendorTop = ($cams | Where-Object Vendor | Group-Object Vendor | Sort-Object Count -Descending | Select-Object -First 1).Name
$vendorNote = ''
if (-not $vendorTop) { $vendorTop = 'dahua'; $vendorNote = '   # README 에 제조사 칸이 없어 dahua 로 가정함. 현장 장비 확인 필요' }
$vendorTop = $vendorTop.ToLower()

$groupBlocks = @(); $warnings = @()
foreach ($g in ($cams | Group-Object { Get-Prefix $_.IP } | Sort-Object { [int](($_.Name -split '\.')[2]) })) {
    $prefix = $g.Name
    $lasts = @($g.Group | ForEach-Object { Get-Last $_.IP } | Sort-Object)
    $lo = $lasts[0]; $hi = $lasts[-1]
    $floors = (@($g.Group | Select-Object -ExpandProperty Floor -Unique) -join ', ')
    $label = "$floors 어안 $($g.Count)대"
    $gv = ($g.Group | Where-Object Vendor | Group-Object Vendor | Sort-Object Count -Descending | Select-Object -First 1).Name
    $gVendor = if ($gv) { $gv.ToLower() } else { $vendorTop }
    $notes = @()
    $mixed = @($g.Group | Where-Object Vendor | Group-Object Vendor | ForEach-Object { "$($_.Name) $($_.Count)대" })
    if ($mixed.Count -gt 1) {
        $notes += "이 대역 안에 제조사가 섞여 있음 ($($mixed -join ', ')). 다른 제조사 카메라는 이 키트의 카메라 설정 대상이 아니므로 제조사 도구로 따로 처리할 것"
        $warnings += "$prefix 대역: 제조사 혼재 ($($mixed -join ', '))"
    }
    if (($hi - $lo + 1) -ne $g.Count) { $notes += "범위 $lo-$hi 중 빈 번호 있음 (ping 에서 무응답으로 보일 수 있음)" }

    # 멀티캐스트: 모든 카메라가 224.x.y.<IP 끝자리> 규칙이면 자동, 아니면 비워두고 경고
    $mcPrefix = ''; $mcRange = ''
    $withMc = @($g.Group | Where-Object Multicast)
    if ($withMc.Count -eq $g.Count) {
        $mp = @($withMc | ForEach-Object { Get-Prefix $_.Multicast } | Select-Object -Unique)
        $sameLast = -not @($withMc | Where-Object { (Get-Last $_.Multicast) -ne (Get-Last $_.IP) }).Count
        if ($mp.Count -eq 1 -and $sameLast) { $mcPrefix = $mp[0]; $mcRange = "$lo-$hi" }
    }
    if (-not $mcPrefix) { $notes += '멀티캐스트 규칙을 README 에서 확정하지 못함 -> MulticastPrefix 직접 입력 전까지 multicast 단계는 실행 안 됨'; $warnings += "$prefix 대역: 멀티캐스트 미확정" }

    $noteLines = ($notes | ForEach-Object { "            # 주의: $_" }) -join "`r`n"
    $groupBlocks += @"
        @{
            Key             = '$(($prefix -split '\.')[2])'
            Label           = '$label'
            Vendor          = '$gVendor'
            IpPrefix        = '$prefix'
            Range           = '$lo-$hi'
            MulticastPrefix = '$mcPrefix'
            MulticastRange  = '$mcRange'
$noteLines
        }
"@
}

########################################
# 파일 쓰기
########################################
New-Item -ItemType Directory -Force $outDir | Out-Null
$stamp = Get-Date -Format 'yyyy-MM-dd'
$commit = ''
try { $commit = (& git -C $RepoPath log -1 --format=%h 2>$null) } catch { }

$config = @"
# $Site 현장 설정 (new_site.ps1 이 $stamp 에 README 로 생성, 저장소 커밋 $commit)
# 생성 후 사람이 확인/수정해도 된다. 다시 생성하면 덮어쓰므로 수정 내용은 따로 기록할 것.
@{
    Site   = '$Site'
    # 기본 제조사 (IP 변경 메뉴에 사용). 대역별 제조사는 아래 Groups 의 Vendor
    Vendor = '$vendorTop'$vendorNote

    # 호모그래피용 스냅샷 기대 해상도. 현장마다 다르면 이 값을 바꾼다. 지우면 app\settings.psd1 값 사용
    ExpectedSize = '$($App.ExpectedSize)'

    # 작업 대역 (어안카메라 기준). 노트북 IP 는 대역.$($App.LaptopHost) 으로 자동 지정 (LaptopIp 를 넣으면 그 값 사용)
    Groups = @(
$($groupBlocks -join "`r`n")
    )
}
"@
Set-Content -Path (Join-Path $outDir 'site_config.psd1') -Value $config -Encoding UTF8

$devices | Export-Csv (Join-Path $outDir 'cameras.csv') -NoTypeInformation -Encoding UTF8

$ipl = @(
    "# $Site ip_list.txt  (IP 변경용. 메뉴 E 로 열어서 편집)"
    '# 형식: 기존IP 새IP   (한 줄에 IP 두 개만, 줄 끝에 주석 금지)'
    '# 사용법: 작업할 장비 줄의 "#OLD_IP" 를 그 장비의 현재(임시) IP로 바꾼다. 안 바꾼 줄은 무시된다.'
    "# 새 IP 출처: data/$Site/README.md (커밋 $commit). 게이트웨이는 새IP의 .1 로 자동 설정."
    '# MAC 이 적힌 장비는 ConfigTool 검색 결과의 MAC 과 대조해 위치를 찾는다.'
)
foreach ($sec in ($devices | Group-Object { "{0}|{1}" -f (Get-Prefix $_.IP), $_.Type } | Sort-Object @{ e = { [int](($_.Group[0].IP -split '\.')[2]) } }, @{ e = { ($_.Group | ForEach-Object { Get-Last $_.IP } | Measure-Object -Minimum).Minimum } })) {
    $first = $sec.Group[0]
    $ipl += ''
    $ipl += "# ===== $(Get-Prefix $first.IP).x / $($first.Type) $($sec.Count)대 ====="
    foreach ($d in ($sec.Group | Sort-Object { Get-Last $_.IP })) {
        $mac = if ($d.MAC) { "  MAC $($d.MAC)" } else { '' }
        $ipl += "# $($d.Name)$mac"
        $ipl += "#OLD_IP $($d.IP)"
    }
}
Set-Content -Path (Join-Path $outDir 'ip_list.txt') -Value $ipl -Encoding UTF8

$byType = ($devices | Group-Object Type | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ', '
Write-Host "생성 완료: $outDir" -ForegroundColor Green
Write-Host "  장비 $($devices.Count)대 ($byType), 어안 대역 $($groupBlocks.Count)개, 제조사 $vendorTop"
foreach ($w in $warnings) { Write-Host "  주의: $w" -ForegroundColor Yellow }
if ($vendorNote) { Write-Host '  주의: README 에 제조사 칸이 없어 dahua 로 가정함' -ForegroundColor Yellow }
