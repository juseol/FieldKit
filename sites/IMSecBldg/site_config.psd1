# IMSecBldg 현장 설정 (new_site.ps1 이 2026-11-26 에 README 로 생성, 저장소 커밋 0c0dd2d7)
# 생성 후 사람이 확인/수정해도 된다. 다시 생성하면 덮어쓰므로 수정 내용은 따로 기록할 것.
@{
    Site   = 'IMSecBldg'
    # 기본 제조사 (IP 변경 메뉴에 사용). 대역별 제조사는 아래 Groups 의 Vendor
    Vendor = 'dahua'

    # 호모그래피용 스냅샷 기대 해상도. 현장마다 다르면 이 값을 바꾼다. 지우면 app\settings.psd1 값 사용
    ExpectedSize = '1536x1536'

    # 작업 대역 (어안카메라 기준). 노트북 IP 는 대역.252 으로 자동 지정 (LaptopIp 를 넣으면 그 값 사용)
    Groups = @(
        @{
            Key             = '31'
            Label           = 'B2F, B3F 어안 30대'
            Vendor          = 'dahua'
            IpPrefix        = '192.168.31'
            Range           = '100-129'
            MulticastPrefix = '224.0.31'
            MulticastRange  = '100-129'

        }
        @{
            Key             = '32'
            Label           = 'B4F, B5F, B6F 어안 48대'
            Vendor          = 'dahua'
            IpPrefix        = '192.168.32'
            Range           = '100-147'
            MulticastPrefix = '224.0.32'
            MulticastRange  = '100-147'

        }
    )
}
