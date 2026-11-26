# 수동 작성용 현장 설정 견본. README 장비표가 있는 현장은 메뉴 "A. 새 현장 추가"로 자동 생성하는 것이 빠르다.
# 사용법: 이 폴더를 복사해 폴더 이름을 현장 코드로 바꾸고 아래 값을 채운다. (_ 로 시작하는 폴더는 메뉴에 안 보임)
@{
    Site   = 'SiteCode'
    # 기본 제조사 (IP 변경 메뉴에 사용): dahua | hanwha
    Vendor = 'dahua'

    # 호모그래피용 스냅샷 기대 해상도. 지우면 app\settings.psd1 값 사용
    ExpectedSize = '1536x1536'

    # 작업 대역 (어안카메라 기준). 노트북 IP 는 IpPrefix.252 로 자동 (LaptopIp = '...' 로 지정 가능)
    Groups = @(
        @{
            Key             = '31'
            Label           = 'B1F 어안 10대'
            Vendor          = 'dahua'
            IpPrefix        = '192.168.31'
            Range           = '100-109'
            MulticastPrefix = '224.0.31'
            MulticastRange  = '100-109'
        }
    )
}
