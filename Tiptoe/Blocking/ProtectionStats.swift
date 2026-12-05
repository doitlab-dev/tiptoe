import Foundation
import Observation

/// 날짜별 막은 수 (새 탭 페이지 "이번 주 보호 현황"). 시크릿 탭은 세지 않는다. 기기 안에만 저장.
@MainActor
@Observable
final class ProtectionStats {
    static let shared = ProtectionStats()
    private static let key = "stats.blockedPerDay"

    private(set) var perDay: [String: Int]

    private init() {
        perDay = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// 광고가 많은 페이지는 한 번에 수십~수백 번 불린다: 메모리 값만 바로 올리고,
    /// 오래된 날짜 정리와 디스크 저장은 2초에 한 번으로 모은다.
    func record(_ count: Int = 1) {
        let today = Self.formatter.string(from: Date())
        perDay[today, default: 0] += count
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.flush()
        }
    }

    @ObservationIgnored private var saveTask: Task<Void, Never>?

    /// 앱이 내려갈 때 모아 둔 값을 바로 저장.
    func flushNow() {
        saveTask?.cancel()
        flush()
    }

    private func flush() {
        saveTask = nil
        // 8주보다 오래된 기록은 버린다.
        if let cutoff = Calendar.current.date(byAdding: .day, value: -56, to: Date()) {
            let limit = Self.formatter.string(from: cutoff)
            if perDay.keys.contains(where: { $0 < limit }) { perDay = perDay.filter { $0.key >= limit } }
        }
        UserDefaults.standard.set(perDay, forKey: Self.key)
    }

    /// 이번 주(월~일) 날짜별 값.
    var thisWeek: [(label: String, count: Int, isToday: Bool)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: Date())
        guard let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start else { return [] }
        let labels = ["월", "화", "수", "목", "금", "토", "일"]
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return (labels[offset], perDay[Self.formatter.string(from: day)] ?? 0, day == today)
        }
    }

    var weekTotal: Int { thisWeek.reduce(0) { $0 + $1.count } }

    func reset() {
        perDay = [:]
        UserDefaults.standard.removeObject(forKey: Self.key)
    }
}
