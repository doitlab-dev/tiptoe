import SwiftUI

/// 설정 > 검색엔진. 목록에서 고르거나, 검색 주소를 직접 넣는다(Kagi·SearXNG 등).
struct SearchEngineSettingsView: View {
    @AppStorage(SettingsKey.searchEngine) private var engine: SearchEngine = .duckDuckGo
    @AppStorage(SettingsKey.customSearchName) private var customName = ""
    @AppStorage(SettingsKey.customSearchTemplate) private var customTemplate = ""
    @State private var draftName = ""
    @State private var draftTemplate = ""
    @State private var customKeywords = SearchKeywords.custom
    @State private var draftKeyword = ""
    @State private var draftKeywordURL = ""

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

            keywordSection
        }
        .navigationTitle("검색엔진")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            draftName = customName
            draftTemplate = customTemplate
        }
    }

    /// 주소창 키워드 바로가기(`!n 날씨`). 기본 키워드 + 직접 만든 키워드(검색 주소나 북마크처럼 고정 주소).
    @ViewBuilder
    private var keywordSection: some View {
        Section {
            ForEach(customKeywords) { item in
                keywordRow(item)
            }
            .onDelete { offsets in
                customKeywords.remove(atOffsets: offsets)
                SearchKeywords.custom = customKeywords
            }
            ForEach(SearchKeywords.builtIn.filter { builtIn in
                !customKeywords.contains { SearchKeywords.normalized($0.keyword) == builtIn.keyword }
            }) { item in
                keywordRow(item)
            }
        } header: {
            Text("키워드 바로가기")
        } footer: {
            Text("주소창에 !n 날씨처럼 키워드와 검색어를 넣으면 기본 검색엔진을 바꾸지 않고 그곳에서 바로 찾아요. 직접 만든 키워드는 왼쪽으로 밀어 지울 수 있어요.")
        }

        Section {
            TextField("키워드 (예: 메일)", text: $draftKeyword)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("https://example.com/search?q=%s", text: $draftKeywordURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.callout.monospaced())
            Button("키워드 추가") {
                let keyword = SearchKeywords.normalized(draftKeyword)
                let template = draftKeywordURL.trimmingCharacters(in: .whitespaces)
                let name = URL(string: template.replacingOccurrences(of: "%s", with: "q"))?.host() ?? keyword
                customKeywords.removeAll { SearchKeywords.normalized($0.keyword) == keyword }
                customKeywords.append(SearchKeyword(keyword: keyword, name: name, template: template))
                SearchKeywords.custom = customKeywords
                draftKeyword = ""
                draftKeywordURL = ""
            }
            .disabled(!SearchKeywords.isValidKeyword(draftKeyword) || !SearchKeywords.isValidTemplate(draftKeywordURL))
        } header: {
            Text("키워드 만들기")
        } footer: {
            Text("검색어 자리에 %s를 넣으면 검색, 넣지 않으면 그 주소를 바로 열어요(북마크처럼). 같은 키워드를 만들면 기본 키워드 대신 쓰여요.")
        }
    }

    private func keywordRow(_ item: SearchKeyword) -> some View {
        HStack(spacing: 12) {
            Text("!\(item.keyword)")
                .font(.callout.monospaced().weight(.semibold))
                .foregroundStyle(Color.tiptoeAccent)
                .frame(minWidth: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                Text(item.isSearch ? "검색" : "주소 열기")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
