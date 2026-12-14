import Foundation

/// 파일 앱·공유 시트에서 "Tiptoe로 열기"로 받은 문서(PDF·HTML).
///
/// 받은 파일은 파일마다 따로 만든 폴더(Caches/OpenedFiles/<UUID>/)에 복사해서 연다.
/// 웹뷰에는 그 폴더만 읽을 수 있게 허락한다: HTML 안의 스크립트가 앱의 다른 파일(기록·쿠키 등)을 읽지 못하게.
/// 웹 페이지에서 file:// 주소로 가는 것은 이 폴더 안의 파일 말고는 계속 막는다(`BrowserTab` 이동 정책).
enum OpenedFiles {
    /// Info.plist `CFBundleDocumentTypes`와 맞춘다.
    static let supportedExtensions: Set<String> = ["pdf", "html", "htm", "xhtml"]

    private static var root: URL {
        URL.cachesDirectory.appending(path: "OpenedFiles", directoryHint: .isDirectory)
    }

    /// 시크릿 탭에서 연 문서 폴더. 시크릿 세션이 끝나면 바로 지운다(`removePrivate`).
    @MainActor private static var privateFolders: Set<URL> = []

    /// 다른 앱에서 넘어온 파일을 앱 전용 폴더로 복사하고 그 위치를 돌려준다.
    /// - Parameter isPrivate: 시크릿 탭에서 볼 사본이면 시크릿 세션이 끝날 때 지운다.
    @MainActor
    static func importFile(_ source: URL, isPrivate: Bool = false) -> URL? {
        guard source.isFileURL else { return nil }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        // 열 수 있는 문서(PDF·HTML)만 받는다. PDF라고 하면 실제로 PDF인지(%PDF-) 확인한다:
        // HTML을 .pdf로 위장해 웹뷰로 열리게 하는 것을 막는다(12/10 보안 리포트 M10).
        let ext = source.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { return nil }
        if ext == "pdf", !isRealPDF(source) { return nil }

        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let name = source.lastPathComponent.isEmpty ? "document" : source.lastPathComponent
        let destination = folder.appending(path: name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            if isInInbox(source) { try? FileManager.default.removeItem(at: source) }
            return nil
        }
        if isPrivate { privateFolders.insert(folder) }
        addCharsetIfMissing(destination)
        // 시스템이 Documents/Inbox에 넣어 준 사본은 바로 지운다(앱 안에 문서가 쌓이지 않게).
        if isInInbox(source) { try? FileManager.default.removeItem(at: source) }
        return destination
    }

    /// 이름이 .pdf이고, 파일이 PDF 머리글(%PDF-)로 시작하는지(앞의 빈칸·BOM만 허용).
    /// 앞부분 아무 데나 %PDF-를 넣은 HTML(<!-- %PDF-1.4 -->)을 PDF로 보지 않게(12/10 재리뷰).
    static func isRealPDF(_ file: URL) -> Bool {
        guard file.pathExtension.lowercased() == "pdf", let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        var head = (try? handle.read(upToCount: 64)) ?? Data()
        if head.starts(with: [0xEF, 0xBB, 0xBF]) { head.removeFirst(3) }
        while let first = head.first, first == 0x20 || first == 0x09 || first == 0x0A || first == 0x0D || first == 0x00 { head.removeFirst() }
        return head.starts(with: Data("%PDF-".utf8))
    }

    /// 이 앱이 받아 둔 문서인지. file:// 주소 중 이것만 열어 준다.
    static func contains(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(base)
    }

    /// 웹뷰에 읽기를 허락할 폴더: 그 문서 하나만 들어 있는 폴더.
    static func readAccessFolder(for url: URL) -> URL {
        url.deletingLastPathComponent()
    }

    /// 시크릿 세션이 끝났을 때: 시크릿 탭에서 연 문서 사본을 지운다.
    @MainActor
    static func removePrivate() {
        for folder in privateFolders { try? FileManager.default.removeItem(at: folder) }
        privateFolders.removeAll()
    }

    /// 저장해 둔 주소를 지금 위치로 고친다. 앱을 업데이트하면 앱 폴더 경로(…/Application/<UUID>/)가 바뀌어
    /// 예전 절대 경로로는 문서를 찾지 못한다(12/1 리뷰). "OpenedFiles/<문서 폴더>/<파일>" 부분만 살려 다시 붙인다.
    static func relocated(_ url: URL) -> URL {
        guard url.isFileURL, !contains(url) else { return url }
        let parts = url.standardizedFileURL.pathComponents
        guard let index = parts.lastIndex(of: "OpenedFiles"), parts.count == index + 3 else { return url }
        return root.appending(path: parts[index + 1], directoryHint: .isDirectory).appending(path: parts[index + 2])
    }

    /// 열린 탭이 쓰지 않는 문서 폴더를 지운다(앱 시작 때).
    static func removeUnused(keeping urls: [URL]) {
        let used = Set(urls.filter(contains).map { readAccessFolder(for: $0).resolvingSymlinksInPath().standardizedFileURL.path })
        guard let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders where !used.contains(folder.resolvingSymlinksInPath().standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// 인코딩 선언이 없는 HTML은 웹뷰가 라틴 문자로 읽어 한글이 깨진다.
    /// UTF-8로 읽히는 파일이면 받은 사본에 UTF-8 선언을 넣는다(원본은 건드리지 않음).
    /// `<!DOCTYPE>`보다 앞에 넣으면 호환 모드(quirks)로 그려져 레이아웃이 깨지므로 DOCTYPE 바로 뒤에 넣는다.
    static func addCharsetIfMissing(_ file: URL) {
        guard ["html", "htm"].contains(file.pathExtension.lowercased()),
              let data = try? Data(contentsOf: file),
              let text = String(data: data, encoding: .utf8) else { return }
        guard !text.prefix(2048).lowercased().contains("charset") else { return }
        try? Data(withCharset(text).utf8).write(to: file, options: .atomic)
    }

    static func withCharset(_ text: String) -> String {
        let meta = "<meta charset=\"utf-8\">"
        let leading = text.prefix { $0 == "\u{FEFF}" || $0.isWhitespace }
        let rest = text.dropFirst(leading.count)
        guard rest.prefix(9).lowercased() == "<!doctype", let close = rest.firstIndex(of: ">") else { return meta + text }
        let afterDoctype = rest.index(after: close)
        return String(leading) + rest[..<afterDoctype] + meta + rest[afterDoctype...]
    }

    private static func isInInbox(_ url: URL) -> Bool {
        let inbox = URL.documentsDirectory.appending(path: "Inbox").resolvingSymlinksInPath().standardizedFileURL.path + "/"
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(inbox)
    }
}

extension URL {
    /// 주소창에 보여 줄 이름: 웹 주소는 호스트, 받은 문서는 파일 이름.
    /// 주소창에 보일 호스트. 국제 도메인은 ASCII(punycode, xn--)로 보여 준다: 키릴 문자 а로 만든 аpple.com 같은
    /// 가짜 주소를 진짜와 구분하게(12/10 보안 리포트 M20). 퍼센트 인코딩된 그대로(%D0%B0…)도 보이지 않게 한다.
    var displayHost: String? {
        if isFileURL { return lastPathComponent }
        // 풀어 쓴 호스트에 ASCII가 아닌 글자가 있으면(퍼센트 인코딩으로 들어온 аpple.com 등) 인코딩된 그대로 보여 준다.
        let decoded = host(percentEncoded: false)
        if let decoded, decoded.unicodeScalars.contains(where: { !$0.isASCII }) { return host(percentEncoded: true) }
        return decoded
    }
}
