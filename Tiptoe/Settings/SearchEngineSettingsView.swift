import SwiftUI

/// 설정 > 검색엔진. 목록에서 고르거나, 검색 주소를 직접 넣는다(Kagi·SearXNG 등).
struct SearchEngineSettingsView: View {
    @AppStorage(SettingsKey.searchEngine) private var engine: SearchEngine = .duckDuckGo
    @AppStorage(SettingsKey.customSearchName) private var customName = ""
    @AppStorage(SettingsKey.customSearchTemplate) private var customTemplate = ""
    @State private var draftName = ""
    @State private var draftTemplate = ""

    private var draftIsValid: Bool { SearchEngine.isValidTemplate(draftTemplate) }

    var body: some View {
        List {
            Section {
                ForEach(SearchEngine.allCases.filter { $0 != .custom }) { item in
                    row(item.name, selected: engine == item) { engine = item }
                }
                if SearchEngine.isValidTemplate(customTemplate) {
                    row(SearchEngine.custom.name, selected: engine == .custom) { engine = .custom }
                }
            } footer: {
                Text("주소창에 주소가 아닌 글자를 넣으면 이 검색엔진으로 찾아요. Tiptoe는 입력 중인 글자를 검색엔진에 미리 보내지 않아요.")
            }

            Section {
                TextField("이름 (예: Kagi)", text: $draftName)
                    .textInputAutocapitalization(.never)
                TextField("https://example.com/search?q=%s", text: $draftTemplate)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                Button("저장하고 사용하기") {
                    customName = draftName.trimmingCharacters(in: .whitespaces)
                    customTemplate = draftTemplate.trimmingCharacters(in: .whitespaces)
                    engine = .custom
                }
                .disabled(!draftIsValid)
            } header: {
                Text("직접 입력")
            } footer: {
                Text(!draftTemplate.isEmpty && !draftIsValid
                     ? "https://로 시작하고(내부망 주소만 http:// 가능) 검색어 자리에 %s가 들어간 주소를 넣어 주세요."
                     : "검색 결과 주소에서 검색어 자리를 %s로 바꿔 넣으세요. 예: https://kagi.com/search?q=%s")
            }
        }
        .navigationTitle("검색엔진")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            draftName = customName
            draftTemplate = customTemplate
        }
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.tiptoeAccent).fontWeight(.semibold) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
