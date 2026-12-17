import Foundation

extension TrackingParameters {
    /// 밖으로 내보낼 주소(공유·복사·주소 편집). 페이지가 이동한 뒤 스크립트로 추적 파라미터를 다시 붙이는 사이트가 있어
    /// (유튜브 si, 쿠팡 등) 이동할 때만 지워서는 공유 링크에 남는다. 설정이 꺼져 있으면 그대로.
    static func shareable(_ url: URL) -> URL {
        guard SettingsKey.bool(SettingsKey.stripTrackingParameters) else { return url }
        return fullyCleaned(url)
    }
}
