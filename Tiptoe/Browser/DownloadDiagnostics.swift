import Foundation

/// 받은 파일의 원본 이름 정보(서버 헤더·WebKit이 준 이름)를 기기 안에 남겨
/// 다운로드 목록에서 "원본 정보 복사"로 꺼내 볼 수 있게 한다(한글 파일 이름이 깨지는 사이트를 고치기 위해, 11/30).
/// 12/1부터 개발 빌드에서만 기록한다: TestFlight 판정(샌드박스 영수증)은 앱 심사 환경에서도 참이고,
/// 누른 곳 글자(페이지 내용)까지 남기므로 배포 빌드에는 넣지 않는다. 최근 20개만 둔다.
enum DownloadDiagnostics {
    static let key = "debug.downloadDiagnostics"

    /// 배포 빌드: 예전 TestFlight 빌드(39·40)가 남긴 기록을 지운다.
    static func removeLeftovers() {
        #if !DEBUG
        UserDefaults.standard.removeObject(forKey: key)
        #endif
    }

    #if DEBUG

    static func record(for savedName: String, suggested: String, disposition: String?, mimeType: String?, url: URL?, hints: [String] = []) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        let host = url?.host() ?? "-"
        let dispositionDump = disposition.map(describe) ?? "(없음)"
        all[savedName] = """
        저장 이름: \(savedName)
        WebKit 이름: \(describe(suggested))
        Content-Disposition: \(dispositionDump)
        MIME: \(mimeType ?? "-")
        호스트: \(host)
        누른 곳 글자: \(hints.prefix(12).map { $0.replacingOccurrences(of: "\n", with: " / ").prefix(80) }.joined(separator: " | "))
        """
        if all.count > 20 { all.removeValue(forKey: all.keys.sorted().first!) }
        UserDefaults.standard.set(all, forKey: key)
    }

    static func info(for savedName: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[savedName]
    }

    /// 글자와 함께 유니코드 값도 남긴다(어떤 인코딩으로 잘못 읽혔는지 보려고).
    private static func describe(_ text: String) -> String {
        let codes = text.unicodeScalars.filter { $0.value >= 0x80 || $0 == "?" }.prefix(40)
            .map { String(format: "%04X", $0.value) }.joined(separator: " ")
        return codes.isEmpty ? text : "\(text)  [\(codes)]"
    }
    #endif
}
