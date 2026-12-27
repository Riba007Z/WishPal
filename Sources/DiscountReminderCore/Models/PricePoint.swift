import Foundation

public struct PricePoint: Identifiable, Codable, Hashable, Sendable {
    public var id: Int64
    public var itemId: Int64
    /// Stored as "yyyy-MM-dd" for SQLite compatibility with the Windows app.
    public var recordedDate: String
    public var priceCents: Int
    public var originalPriceCents: Int?
    public var recordedUtc: Date

    public init(
        id: Int64 = 0,
        itemId: Int64,
        recordedDate: String,
        priceCents: Int,
        originalPriceCents: Int? = nil,
        recordedUtc: Date = Date()
    ) {
        self.id = id
        self.itemId = itemId
        self.recordedDate = recordedDate
        self.priceCents = priceCents
        self.originalPriceCents = originalPriceCents
        self.recordedUtc = recordedUtc
    }

    public var date: Date {
        DateFormatting.dateOnly(from: recordedDate) ?? recordedUtc
    }
}

public enum DateFormatting {
    private static let lock = NSLock()
    private static var cachedDateOnly: [String: Date] = [:]
    private static var cachedTimeZoneId: String = TimeZone.current.identifier

    private static let dateOnlyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = TimeZone.current
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasicFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let dotNetFormatters: [DateFormatter] = [
        "yyyy-MM-dd'T'HH:mm:ss.SSSSSSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ssXXXXX"
    ].map { fmt in
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = fmt
        return df
    }

    public static func dateOnlyString(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func dateOnly(from string: String) -> Date? {
        guard !string.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }

        let tz = TimeZone.current
        if tz.identifier != cachedTimeZoneId {
            cachedTimeZoneId = tz.identifier
            dateOnlyFormatter.timeZone = tz
            cachedDateOnly.removeAll(keepingCapacity: true)
        }
        if let hit = cachedDateOnly[string] {
            return hit
        }
        guard let parsed = dateOnlyFormatter.date(from: string) else {
            return nil
        }
        if cachedDateOnly.count >= 4096 {
            cachedDateOnly.removeAll(keepingCapacity: true)
        }
        cachedDateOnly[string] = parsed
        return parsed
    }

    public static func iso8601String(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return isoFractionalFormatter.string(from: date)
    }

    public static func date(fromISO8601 string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }

        if let d = isoFractionalFormatter.date(from: string) { return d }
        if let d = isoBasicFormatter.date(from: string) { return d }

        // Handle .NET DateTimeOffset strings with extra fractional digits
        for df in dotNetFormatters {
            if let d = df.date(from: string) { return d }
        }
        return nil
    }
}
