import AppIntents
import Foundation

// 단축어·Siri 전용 인텐트(앱에만 있음). 위젯과 같이 쓰는 것은 `SharedIntents/QuickActions.swift`.

struct SearchInTiptoeIntent: AppIntent {
    static let title: LocalizedStringResource = "Tiptoe에서 검색"
    static let description = IntentDescription("기본 검색엔진으로 검색해요. 주소를 넣으면 그 주소를 열어요.")
    static let openAppWhenRun = true

    @Parameter(title: "검색어", requestValueDialog: "무엇을 찾을까요?")
    var query: String

    static var parameterSummary: some ParameterSummary {
        Summary("Tiptoe에서 \(\.$query) 검색")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionInbox.post(.search(query))
        return .result()
    }
}

struct OpenURLInTiptoeIntent: AppIntent {
    static let title: LocalizedStringResource = "Tiptoe에서 열기"
    static let description = IntentDescription("웹 주소를 Tiptoe 새 탭에서 열어요. 추적 파라미터 제거 설정을 따라요.")
    static let openAppWhenRun = true

    @Parameter(title: "주소")
    var url: URL

    static var parameterSummary: some ParameterSummary {
        Summary("Tiptoe에서 \(\.$url) 열기")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionInbox.post(.open(url))
        return .result()
    }
}

/// 단축어용: 받은 주소에서 추적용 중간 주소·AMP·추적 파라미터를 지워 돌려준다(앱을 열지 않음, 기기 안에서만).
struct CleanLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "깨끗한 링크로"
    static let description = IntentDescription("링크에 붙은 추적 파라미터를 지운 주소를 돌려줘요. 기기 안에서만 처리해요.")

    @Parameter(title: "주소")
    var url: URL

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$url)을 깨끗한 링크로")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<URL> {
        .result(value: TrackingParameters.fullyCleaned(url))
    }
}
