import Foundation
import Observation

/// 날짜별 막은 수 (새 탭 페이지 "이번 주 보호 현황"·주간 보호 리포트). 시크릿 탭은 세지 않는다. 기기 안에만 저장.
/// 리포트용으로 날짜별 지운 추적 파라미터 수·HTTPS로 바꾼 수, 주별 막은 추적 도메인(상위 일부)도 남긴다.
@MainActor
@Observable
final class ProtectionStats {
    static let shared = ProtectionStats()
    private static let key = "stats.blockedPerDay"

    private static let cleanedKey = "stats.cleanedPerDay"
    private static let upgradedKey = "stats.upgradedPerDay"
    private static let domainsKey = "stats.blockedDomainsPerWeek"

    private(set) var perDay: [String: Int]
    private(set) var cleanedPerDay: [String: Int]
    private(set) var upgradedPerDay: [String: Int]
    /// 주 시작일(월요일, yyyy-MM-dd) → 막은 도메인별 수.
    private(set) var domainsPerWeek: [String: [String: Int]]

    private init() {
        let defaults = UserDefaults.standard
        perDay = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        cleanedPerDay = defaults.dictionary(forKey: Self.cleanedKey) as? [String: Int] ?? [:]
        upgradedPerDay = defaults.dictionary(forKey: Self.upgradedKey) as? [String: Int] ?? [:]
        domainsPerWeek = defaults.dictionary(forKey: Self.domainsKey) as? [String: [String: Int]] ?? [:]
    }

    private static var mondayCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }

    private static var thisWeekKey: String {
        let calendar = mondayCalendar
        let start = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        return formatter.string(from: start)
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
    func record(_ count: Int = 1, domains: [String: Int] = [:]) {
        let today = Self.formatter.string(from: Date())
        perDay[today, default: 0] += count
        if !domains.isEmpty {
            let week = Self.thisWeekKey
            var counts = domainsPerWeek[week] ?? [:]
            for (host, n) in domains { counts[Self.baseDomain(host), default: 0] += n }
            // 한 주에 너무 많이 쌓이지 않게 상위 200개만 남긴다.
            if counts.count > 300 {
                counts = Dictionary(uniqueKeysWithValues: counts.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) })
            }
            domainsPerWeek[week] = counts
        }
        scheduleFlush()
    }

    /// 열기 전에 지운 추적 파라미터(중간 주소 포함) 수.
    func recordCleaned(_ count: Int) {
        guard count > 0 else { return }
        cleanedPerDay[Self.formatter.string(from: Date()), default: 0] += count
        scheduleFlush()
    }

    /// http 주소를 https로 바꿔 연 수.
    func recordUpgrade() {
        upgradedPerDay[Self.formatter.string(from: Date()), default: 0] += 1
        scheduleFlush()
    }

    /// ads.example.co.kr → example.co.kr 정도로 묶는다(정확한 공개 접미사 목록 없이 흔한 2단계 접미사만).
    static func baseDomain(_ host: String) -> String {
        let labels = host.lowercased().split(separator: ".")
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let secondLevel: Set<String> = ["co", "com", "net", "org", "ac", "go", "or", "ne", "gov", "edu"]
        let keep = labels.count >= 3 && secondLevel.contains(String(labels[labels.count - 2])) && labels.last!.count == 2 ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    private func scheduleFlush() {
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
            cleanedPerDay = cleanedPerDay.filter { $0.key >= limit }
            upgradedPerDay = upgradedPerDay.filter { $0.key >= limit }
        }
        // 도메인 목록은 이번 주·지난주만.
        if let lastWeek = Calendar.current.date(byAdding: .day, value: -14, to: Date()) {
            let limit = Self.formatter.string(from: lastWeek)
            domainsPerWeek = domainsPerWeek.filter { $0.key >= limit }
        }
        let defaults = UserDefaults.standard
        defaults.set(perDay, forKey: Self.key)
        defaults.set(cleanedPerDay, forKey: Self.cleanedKey)
        defaults.set(upgradedPerDay, forKey: Self.upgradedKey)
        defaults.set(domainsPerWeek, forKey: Self.domainsKey)
    }

    /// 이번 주(월~일) 날짜별 값.
    var thisWeek: [(label: String, count: Int, isToday: Bool)] {
        let calendar = Self.mondayCalendar
        let today = calendar.startOfDay(for: Date())
        guard let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start else { return [] }
        let labels = ["월", "화", "수", "목", "금", "토", "일"]
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return (labels[offset], perDay[Self.formatter.string(from: day)] ?? 0, day == today)
        }
    }

    var weekTotal: Int { thisWeek.reduce(0) { $0 + $1.count } }

    /// 이번 주(월~오늘) 날짜 키.
    private var thisWeekDays: [String] {
        let calendar = Self.mondayCalendar
        guard let start = calendar.dateInterval(of: .weekOfYear, for: Date())?.start else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start).map(Self.formatter.string(from:)) }
    }

    var weekCleaned: Int { thisWeekDays.reduce(0) { $0 + (cleanedPerDay[$1] ?? 0) } }
    var weekUpgraded: Int { thisWeekDays.reduce(0) { $0 + (upgradedPerDay[$1] ?? 0) } }

    /// 지난주(월~일) 막은 수: 리포트에서 늘었는지·줄었는지.
    var lastWeekTotal: Int {
        let calendar = Self.mondayCalendar
        guard let start = calendar.dateInterval(of: .weekOfYear, for: Date())?.start,
              let previous = calendar.date(byAdding: .day, value: -7, to: start) else { return 0 }
        return (0..<7).reduce(0) { sum, offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: previous) else { return sum }
            return sum + (perDay[Self.formatter.string(from: day)] ?? 0)
        }
    }

    /// 이번 주 막은 추적 도메인 수(묶은 도메인 기준).
    var weekDomainCount: Int { domainsPerWeek[Self.thisWeekKey]?.count ?? 0 }

    /// 이번 주 가장 많이 막은 추적 도메인.
    func topDomains(_ limit: Int = 5) -> [(domain: String, count: Int)] {
        (domainsPerWeek[Self.thisWeekKey] ?? [:])
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit)
            .map { ($0.key, $0.value) }
    }

    func clearDomains() {
        domainsPerWeek = [:]
        UserDefaults.standard.removeObject(forKey: Self.domainsKey)
    }

    func reset() {
        perDay = [:]
        cleanedPerDay = [:]
        upgradedPerDay = [:]
        domainsPerWeek = [:]
        saveTask?.cancel()
        saveTask = nil
        for key in [Self.key, Self.cleanedKey, Self.upgradedKey, Self.domainsKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
