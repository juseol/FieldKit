# 이 노트북/이 키트 공통 설정 (현장과 무관한 값)
@{
    # 노트북 유선 랜 어댑터 이름 (Windows 설정 > 네트워크 > 이더넷 에 보이는 이름)
    Adapter      = '이더넷'

    # 작업 대역에서 노트북이 쓸 IP 끝자리 (예: 192.168.31.252)
    LaptopHost   = 252

    # 새 현장 만들 때 읽을 apgs-docker 저장소 위치 (읽기만 함)
    RepoPath     = 'C:\Users\user\git\apgs-docker'

    # 호모그래피용 스냅샷 기대 해상도 기본값 (현장 site_config.psd1 에서 바꿀 수 있음)
    ExpectedSize = '1536x1536'
}
