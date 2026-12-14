import UIKit
import WebKit
import QuickLook
import UniformTypeIdentifiers

/// 파일 내려받기 (`<a download>`, 첨부 응답, 화면에 띄울 수 없는 파일).
///
/// - 일반 탭: Safari처럼 `Documents/Downloads`에 바로 저장한다(파일 앱 > 나의 iPhone > Tiptoe > Downloads에도 보임).
///   PDF는 저장과 함께 새 탭에서 열고, 그 밖의 파일은 "열기" 알림을 띄운다. 목록은 메뉴 > 다운로드(`DownloadsView`).
/// - 시크릿 탭: 기기에 남기지 않는다. PDF는 새 시크릿 탭에서 보여 주고, 그 밖의 파일은 공유 시트로 보관할 곳을 고르게 한 뒤 지운다.
@MainActor
final class DownloadManager: NSObject, WKDownloadDelegate {
    static let shared = DownloadManager()

    /// 받은 PDF를 열 탭 저장소. 앱 시작 때 설정된다.
    weak var store: TabStore?

    private struct Pending {
        let isPrivate: Bool
        var nameHints: [String] = []
        var destination: URL?
        var isPDF = false
        var onEnd: (() -> Void)?
    }

    private var pending: [ObjectIdentifier: Pending] = [:]

    /// 일반 탭 다운로드가 저장되는 폴더.
    static var folder: URL {
        URL.documentsDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
    }

    /// - Parameter onEnd: 다운로드가 끝나거나 실패한 뒤 (새 창 다운로드가 남긴 빈 탭 닫기).
    func track(_ download: WKDownload, isPrivate: Bool, nameHints: [String] = [], onEnd: (() -> Void)? = nil) {
        download.delegate = self
        pending[ObjectIdentifier(download)] = Pending(isPrivate: isPrivate, nameHints: nameHints, onEnd: onEnd)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let key = ObjectIdentifier(download)
        guard var item = pending[key] else { return nil }
        var repaired = Self.repairedFilename(suggestedFilename, response: response)
        // 서버가 이름을 "????"로 보냈으면 누른 링크 주변에 적힌 이름을 쓴다(Gmail 첨부파일).
        if Self.isLossy(repaired),
           let hinted = DownloadNameHints.filename(from: item.nameHints, extension: (repaired as NSString).pathExtension) {
            repaired = hinted
        }
        let rawDisposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        let serverNamedFile = rawDisposition?.lowercased().contains("filename") == true
        // 서버가 이름을 안 줘서 주소 끝("download.do")이 이름이 된 경우: 파일 종류(MIME)로 확장자를 정하고 누른 곳 이름을 찾는다.
        // (서버가 filename으로 준 이름은 script.py 같은 진짜 파일이므로 건드리지 않는다.)
        if !serverNamedFile, Self.serverScriptExtensions.contains((repaired as NSString).pathExtension.lowercased()),
           let ext = response.mimeType.flatMap({ UTType(mimeType: $0)?.preferredFilenameExtension }) {
            repaired = DownloadNameHints.filename(from: item.nameHints, extension: ext)
                ?? ((repaired as NSString).deletingPathExtension + "." + ext)
        }
        let name = Self.safeFilename(repaired)
        // 서버가 PDF라고 해도 받은 뒤 실제 내용(%PDF-)을 다시 확인한다(finishNormal·OpenedFiles.importFile, M9).
        // 이름이 .pdf여야 PDF로 연다(서버가 PDF라고 해도 이름이 .html이면 아님). 받은 뒤 내용도 다시 확인한다.
        item.isPDF = name.lowercased().hasSuffix(".pdf")

        let destination: URL
        do {
            if item.isPrivate {
                let folder = FileManager.default.temporaryDirectory
                    .appending(path: "Downloads", directoryHint: .isDirectory)
                    .appending(path: UUID().uuidString, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                destination = folder.appending(path: name)
            } else {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                // 받는 중인 다른 다운로드가 잡아 둔 경로도 피한다(같은 이름을 동시에 받으면 겹쳐 실패하며 앞 파일까지 지워졌다).
                let reserved = Set(pending.values.compactMap { $0.destination?.standardizedFileURL.path })
                destination = Self.uniqueURL(for: name, in: Self.folder, avoiding: reserved)
            }
        } catch {
            pending[key] = nil
            item.onEnd?()
            return nil
        }
        item.destination = destination
        pending[key] = item
        #if DEBUG
        if !item.isPrivate {
            DownloadDiagnostics.record(for: destination.lastPathComponent, suggested: suggestedFilename,
                                       disposition: rawDisposition, mimeType: response.mimeType, url: response.url,
                                       hints: item.nameHints)
        }
        #endif
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard var item = pending.removeValue(forKey: ObjectIdentifier(download)) else { return }
        defer { item.onEnd?() }
        guard let file = item.destination else { return }
        // 이름이나 서버가 PDF라 해도 내용이 PDF가 아니면 웹뷰로 열지 않고 일반 파일로 다룬다(위장 방지).
        if item.isPDF, !OpenedFiles.isRealPDF(file) { item.isPDF = false }
        if item.isPrivate {
            finishPrivate(file, isPDF: item.isPDF)
        } else {
            finishNormal(file, isPDF: item.isPDF)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        if let item = pending.removeValue(forKey: ObjectIdentifier(download)) {
            if let file = item.destination {
                try? FileManager.default.removeItem(at: item.isPrivate ? file.deletingLastPathComponent() : file)
            }
            item.onEnd?()
        }
        if (error as NSError).code == NSURLErrorCancelled { return }
        Task { await Presenter.alert(message: "파일을 내려받지 못했어요.\n\(error.localizedDescription)", host: nil) }
    }

    // MARK: - 마무리

    private func finishNormal(_ file: URL, isPDF: Bool) {
        if isPDF, let store, let copy = OpenedFiles.importFile(file) {
            // 저장한 원본은 다운로드 폴더에 두고, 보기용 사본을 새 탭에서 연다(문서 폴더 전체를 웹뷰에 열어 주지 않게).
            // 시크릿 탭을 보는 중이면 일반 탭으로 끌어오지 않는다(뒤에 열어 두기만).
            let viewingPrivate = store.selectedTab?.isPrivate == true
            store.newTab(url: copy, select: !viewingPrivate)
            if !viewingPrivate { store.offerNotice("다운로드에 저장했어요") }
        } else if store?.selectedTab?.isPrivate != true {
            // 시크릿 탭을 보는 중에는 일반 탭에서 받은 파일 이름을 띄우지 않는다(메뉴 > 다운로드에 있음).
            store?.offerNotice("‘\(file.lastPathComponent)’ 받았어요", actionTitle: "열기") {
                Self.preview(file)
            }
        }
    }

    private func finishPrivate(_ file: URL, isPDF: Bool) {
        let folder = file.deletingLastPathComponent()
        if isPDF, let store, let copy = OpenedFiles.importFile(file, isPrivate: true) {
            try? FileManager.default.removeItem(at: folder)
            // 시크릿 탭을 보는 중일 때만 그 탭으로 넘어간다(일반 탭을 보는 중이면 뒤에 열어 두기만).
            store.newTab(url: copy, isPrivate: true, select: store.selectedTab?.isPrivate == true)
            return
        }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: folder)
        }
        if !Presenter.present(sheet) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - 미리보기

    private static var previewSource: PreviewSource?

    /// 받은 파일을 시스템 미리보기로 연다(공유·다른 앱으로 보내기는 미리보기 안의 버튼으로).
    static func preview(_ file: URL) {
        let source = PreviewSource(url: file)
        previewSource = source
        let controller = QLPreviewController()
        controller.dataSource = source
        _ = Presenter.present(controller)
    }

    private final class PreviewSource: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }

    // MARK: - 파일 이름

    /// 한글 파일 이름 바로잡기.
    /// 서버가 `filename=`에 UTF-8·EUC-KR 바이트를 그대로 넣으면 WebKit이 라틴 문자로 읽거나("ë³´ê³ "), 아예 "????"로 바꿔 넘긴다(11/30 실기기).
    /// WebKit이 준 이름보다 원본 헤더·주소를 먼저 본다:
    /// 1) `filename*=UTF-8''…` 2) 헤더의 `filename=` 3) WebKit이 준 이름 4) 다운로드 주소의 마지막 경로.
    /// 각 후보는 퍼센트 인코딩을 풀고, 라틴 문자로 잘못 읽힌 경우 UTF-8·EUC-KR로 다시 읽는다. 글자가 이미 "?"로 바뀐 후보는 건너뛴다.
    static func repairedFilename(_ suggested: String, response: URLResponse?) -> String {
        let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        if let disposition, let extended = extendedFilename(in: disposition) { return extended }

        var candidates: [String] = []
        if let disposition, let plain = plainFilename(in: disposition) { candidates.append(plain) }
        candidates.append(suggested)
        // 주소 끝이 "download.do", "down.jsp"처럼 서버 프로그램 이름이면 파일 이름이 아니다(한국 관공서·그룹웨어).
        if let last = response?.url?.lastPathComponent, last.contains("."),
           !serverScriptExtensions.contains((last as NSString).pathExtension.lowercased()) {
            candidates.append(last)
        }

        let repaired = candidates.map(repair)
        // 물음표·대체 문자가 없는 첫 후보. 다 망가졌으면 WebKit이 준 이름.
        return repaired.first { !isLossy($0) && !$0.isEmpty } ?? repair(suggested)
    }

    private static let serverScriptExtensions: Set<String> = [
        "do", "jsp", "jspx", "php", "asp", "aspx", "ashx", "cgi", "action", "nhn", "pl", "py", "rb", "cfm",
    ]

    private static func repair(_ raw: String) -> String {
        var name = raw
        // 메일 첨부파일 이름에 흔한 RFC 2047 형식: =?UTF-8?B?7ZWc6riA?=.pdf (Safari는 풀어서 보여 준다).
        if let decoded = decodeEncodedWords(name) { return decoded }
        if name.contains("%"), let decoded = name.removingPercentEncoding { name = decoded }
        return reinterpretedLatin1(name) ?? name
    }

    /// `=?charset?B|Q?text?=` 조각들을 풀어 이어 붙인다. 조각이 없으면 nil.
    static func decodeEncodedWords(_ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "=\\?([^?]+)\\?([BbQq])\\?([^?]*)\\?=") else { return nil }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return nil }
        var result = ""
        var cursor = 0
        for match in matches {
            let between = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            // 조각 사이의 공백은 버린다(RFC 2047).
            if !between.trimmingCharacters(in: .whitespaces).isEmpty { result += between }
            let charset = ns.substring(with: match.range(at: 1)).lowercased()
            let mode = ns.substring(with: match.range(at: 2)).uppercased()
            let payload = ns.substring(with: match.range(at: 3))
            let data: Data?
            if mode == "B" {
                var padded = payload
                while padded.count % 4 != 0 { padded += "=" }
                data = Data(base64Encoded: padded)
            } else {
                var bytes = [UInt8]()
                var chars = Array(payload.utf8)[...]
                while let c = chars.popFirst() {
                    if c == UInt8(ascii: "_") { bytes.append(0x20) }
                    else if c == UInt8(ascii: "="), chars.count >= 2,
                            let v = UInt8(String(decoding: chars.prefix(2), as: UTF8.self), radix: 16) {
                        bytes.append(v); chars = chars.dropFirst(2)
                    } else { bytes.append(c) }
                }
                data = Data(bytes)
            }
            let encoding: String.Encoding = ["euc-kr", "ks_c_5601-1987", "cp949"].contains(charset) ? cp949 : .utf8
            guard let data, let piece = String(data: data, encoding: encoding) else { return nil }
            result += piece
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    /// 변환 중에 글자를 잃은 이름(물음표나 U+FFFD).
    static func isLossy(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        return stem.contains("\u{FFFD}") || (stem.contains("?") && stem.filter { $0 == "?" }.count * 2 >= stem.count)
    }

    /// `filename="한글.pdf"` 또는 `filename=한글.pdf`.
    private static func plainFilename(in disposition: String) -> String? {
        for part in disposition.split(separator: ";") {
            let item = part.trimmingCharacters(in: .whitespaces)
            guard item.lowercased().hasPrefix("filename=") else { continue }
            let value = item.dropFirst("filename=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            if !value.isEmpty { return value }
        }
        return nil
    }

    /// `filename*=UTF-8''%ED%95%9C.pdf` 형식.
    private static func extendedFilename(in disposition: String) -> String? {
        for part in disposition.split(separator: ";") {
            let item = part.trimmingCharacters(in: .whitespaces)
            guard item.lowercased().hasPrefix("filename*=") else { continue }
            let value = item.dropFirst("filename*=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            let pieces = value.components(separatedBy: "'")
            guard pieces.count >= 3 else { continue }
            let charset = pieces[0].lowercased()
            let encoded = pieces[2...].joined(separator: "'")
            if charset == "utf-8", let decoded = encoded.removingPercentEncoding, !decoded.isEmpty { return decoded }
        }
        return nil
    }

    private static let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))

    /// 라틴 문자(ISO-8859-1) 또는 Windows-1252로 잘못 읽힌 이름이면 원래 바이트로 되돌려 UTF-8, 안 되면 EUC-KR(CP949)로 다시 읽는다.
    /// (Windows-1252로 읽히면 0x80~0x9F 바이트가 "€ ‚ ƒ" 같은 기호가 되어 0~255 범위 검사만으로는 못 잡는다.)
    private static func reinterpretedLatin1(_ name: String) -> String? {
        guard name.unicodeScalars.contains(where: { $0.value >= 0x80 }) else { return nil }
        for encoding in [String.Encoding.isoLatin1, .windowsCP1252] {
            guard let bytes = name.data(using: encoding, allowLossyConversion: false) else { continue }
            if let utf8 = String(data: bytes, encoding: .utf8), utf8 != name { return utf8 }
            if let korean = String(data: bytes, encoding: cp949), korean != name, containsHangul(korean) { return korean }
        }
        return nil
    }

    private static func containsHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
    }

    /// 경로 구분자·제어 문자 등 파일 이름에 쓸 수 없는 문자를 바꾸고, 비어 있으면 기본 이름을 쓴다.
    /// 파일 이름은 UTF-8로 255바이트까지라(한글 약 85자) 번호(" (99)") 붙일 자리를 남기고 확장자는 살려서 자른다.
    static func safeFilename(_ name: String) -> String {
        var cleaned = String(String.UnicodeScalarView(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        cleaned = cleaned.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned.hasPrefix(".") { cleaned = "download" + cleaned }
        let limit = 240
        guard cleaned.utf8.count > limit else { return cleaned }
        let ext = (cleaned as NSString).pathExtension
        let suffix = ext.isEmpty || ext.utf8.count > 20 ? "" : "." + ext
        var stem = suffix.isEmpty ? cleaned : (cleaned as NSString).deletingPathExtension
        while stem.utf8.count + suffix.utf8.count > limit { stem.removeLast() }
        return stem.trimmingCharacters(in: .whitespaces) + suffix
    }

    // MARK: - 페이지를 PDF로 저장

    /// 시크릿 탭 PDF를 공유 시트로 내보내는 동안만 두는 곳. 앱이 그사이 꺼졌으면 다음 실행 때 지운다.
    static var privatePDFFolder: URL { FileManager.default.temporaryDirectory.appending(path: "PrivatePDF", directoryHint: .isDirectory) }
    /// 앱을 켤 때: 지난번에 앱이 꺼지며 남은 시크릿 PDF·시크릿 다운로드 임시 파일을 지운다.
    static func removePrivatePDFLeftovers() {
        try? FileManager.default.removeItem(at: privatePDFFolder)
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: "Downloads", directoryHint: .isDirectory))
    }

    /// 지금 페이지를 A4 여러 쪽 PDF로 만든다(인쇄와 같은 모양). 일반 탭은 다운로드 폴더에 저장하고 "열기" 알림,
    /// 시크릿 탭은 기기에 남기지 않도록 공유 시트로만 내보낸 뒤 지운다.
    func savePagePDF(from tab: BrowserTab) {
        guard !tab.isShutDown, tab.hasWebView, let pageURL = tab.webView.url, pageURL.host() != nil else { return }
        let paper = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)  // A4 (pt)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(tab.webView.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paper.insetBy(dx: 28, dy: 36)), forKey: "printableRect")
        guard renderer.numberOfPages > 0 else { return }
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        #if DEBUG
        NSLog("[PDF] pages=%d bytes=%d", renderer.numberOfPages, data.length)
        #endif
        guard data.length > 0 else { return }

        let pageTitle = tab.webView.title ?? ""
        let title = pageTitle.isEmpty ? (pageURL.host() ?? "page") : pageTitle
        let name = Self.safeFilename(title + ".pdf")
        if tab.isPrivate {
            let folder = Self.privatePDFFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: name)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return }
            let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: folder) }
            if !Presenter.present(sheet) { try? FileManager.default.removeItem(at: folder) }
            return
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let file = Self.uniqueURL(for: name, in: Self.folder)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        store?.offerNotice("PDF로 저장했어요", actionTitle: "열기") { Self.preview(file) }
    }

    /// 같은 이름이 있으면 "이름 (1).pdf"처럼 번호를 붙인다.
    private static func uniqueURL(for name: String, in folder: URL, avoiding reserved: Set<String> = []) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appending(path: name)
        var number = 1
        while FileManager.default.fileExists(atPath: candidate.path) || reserved.contains(candidate.standardizedFileURL.path) {
            let numbered = ext.isEmpty ? "\(base) (\(number))" : "\(base) (\(number)).\(ext)"
            candidate = folder.appending(path: numbered)
            number += 1
        }
        return candidate
    }
}
