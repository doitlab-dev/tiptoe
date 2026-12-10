import SwiftUI

/// 설정 > 새 탭.
struct NewTabSettingsView: View {
    @AppStorage(SettingsKey.newTabBehavior) private var behavior: NewTabBehavior = .startPage
    @AppStorage(SettingsKey.newTabShowsFavorites) private var showsFavorites = true
    @AppStorage(SettingsKey.newTabShowsProtection) private var showsProtection = true
    @AppStorage(SettingsKey.newTabShowsRecent) private var showsRecent = true
    @AppStorage(SettingsKey.homepageKind) private var homepageKind: HomepageKind = .startPage

    var body: some View {
        List {
            Section {
                Picker("새 탭을 열면", selection: $behavior) {
                    ForEach(NewTabBehavior.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("새 탭을 열면")
            } footer: {
                if behavior == .homepage && homepageKind == .startPage {
                    Text("홈페이지가 새 탭 페이지로 설정돼 있어서 새 탭 페이지가 열려요. 설정 > 홈페이지에서 웹사이트를 지정하세요.")
                }
            }

            // "홈페이지"인데 홈페이지가 새 탭 페이지면 결국 새 탭 페이지가 열리므로 설정도 보인다.
            if behavior == .startPage || (behavior == .homepage && homepageKind == .startPage) {
                Section("새 탭 페이지에 보일 것") {
                    Toggle(isOn: $showsFavorites) { Label("바로가기", systemImage: "square.grid.2x2") }
                    Toggle(isOn: $showsProtection) { Label("이번 주 보호 현황", systemImage: "chart.bar") }
                    Toggle(isOn: $showsRecent) { Label("최근 방문", systemImage: "clock") }
                }
                NewTabBackgroundSection()
            }
        }
        .navigationTitle("새 탭")
    }
}

/// 설정 > 홈페이지.
struct HomepageSettingsView: View {
    let currentURL: URL?

    @AppStorage(SettingsKey.homepageKind) private var kind: HomepageKind = .startPage
    @AppStorage(SettingsKey.homepageURL) private var urlString = ""
    @State private var draft = ""
    @FocusState private var isEditing: Bool

    private var resolved: URL? {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let url = AddressResolver.resolveForSaving(text, template: "%s"), url.host() != nil,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    var body: some View {
        List {
            Section {
                Picker("홈페이지", selection: $kind) {
                    ForEach(HomepageKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            if kind == .website {
                Section {
                    TextField("example.com", text: $draft)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isEditing)
                        .submitLabel(.done)
                        .onSubmit(commit)
                    if let currentURL, currentURL.scheme?.hasPrefix("http") == true {
                        Button("지금 보는 페이지로 설정") {
                            draft = currentURL.absoluteString
                            commit()
                        }
                    }
                } header: {
                    Text("주소")
                } footer: {
                    if !draft.isEmpty && resolved == nil {
                        Text("올바른 웹 주소를 입력하세요.").foregroundStyle(.red)
                    } else {
                        Text("홈페이지는 메뉴의 \"홈페이지\"와, 탭이 하나도 없을 때 처음 여는 탭에 쓰여요. 새 탭에서도 열려면 설정 > 새 탭에서 \"홈페이지\"를 고르세요.")
                    }
                }
            }
        }
        .navigationTitle("홈페이지")
        .onAppear { draft = urlString }
        .onDisappear(perform: commit)
    }

    private func commit() {
        // 다 지우면 비운다(예전엔 이전 주소가 되살아났다). 웹 주소(http/https)만 저장한다.
        if draft.trimmingCharacters(in: .whitespaces).isEmpty { urlString = "" }
        else if let resolved { urlString = resolved.absoluteString }
        isEditing = false
    }
}
