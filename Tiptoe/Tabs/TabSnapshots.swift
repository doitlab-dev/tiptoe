import UIKit

/// 카드형 탭 화면의 미리보기 그림을 기기에 저장해 둔다(일반 탭만, 시크릿 탭은 메모리에만).
///
/// 예전에는 탭 화면을 열 때 보고 있던 탭 하나만 찍고 저장도 안 해서, 앱을 다시 켜거나 다른 탭은
/// 사이트 아이콘만 보였다(12/1 사용자). 이제 페이지를 다 불러올 때·앱을 내릴 때도 찍고 Caches에 남긴다.
/// 데이터 관리의 캐시·모두 지우기에서 함께 지운다.
/// 인코딩·쓰기·지우기는 한 줄짜리 작업 큐에서 순서대로 처리한다(메인 스레드를 막지 않고, 저장과 지우기가 엇갈리지 않게).
enum TabSnapshots {
    private static let queue = DispatchQueue(label: "dev.doitlab.tiptoe.tab-snapshots", qos: .utility)

    private static var folder: URL {
        URL.cachesDirectory.appending(path: "TabSnapshots", directoryHint: .isDirectory)
    }

    private static func file(for id: UUID) -> URL {
        folder.appending(path: id.uuidString + ".jpg")
    }

    static func save(_ image: UIImage, for id: UUID) {
        let target = file(for: id)
        nonisolated(unsafe) let image = image
        queue.async {
            guard let data = image.jpegData(compressionQuality: 0.7) else { return }
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: target, options: .atomic)
        }
    }

    /// 작은 JPEG 하나라 바로 읽는다(복원한 탭을 만들 때).
    static func load(for id: UUID) -> UIImage? {
        UIImage(contentsOfFile: file(for: id).path)
    }

    /// 탭 하나의 그림을 지운다(로그인 저장소가 바뀌어 이전 화면을 남기지 않을 때).
    static func remove(for id: UUID) {
        let target = file(for: id)
        queue.async { try? FileManager.default.removeItem(at: target) }
    }

    /// 열린 탭이 아닌 그림을 지운다(앱 시작 때).
    static func removeUnused(keeping ids: Set<UUID>) {
        let folder = folder
        queue.async {
            guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
            for file in files where UUID(uuidString: file.deletingPathExtension().lastPathComponent).map(ids.contains) != true {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// 데이터 관리에서 지울 때: 저장해 둔 그림을 모두 지운다.
    static func removeAll() {
        let folder = folder
        queue.async { try? FileManager.default.removeItem(at: folder) }
    }
}
