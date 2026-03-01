import Foundation

public enum StorageExpiration: Sendable {
    case never
    case seconds(TimeInterval)
    case days(Int)
    case date(Date)
    case expired

    var estimatedExpirationSinceNow: Date {
        estimatedExpiration(since: Date())
    }

    func estimatedExpiration(since date: Date) -> Date {
        switch self {
        case .never:
            return .distantFuture
        case .seconds(let seconds):
            return date.addingTimeInterval(seconds)
        case .days(let days):
            return date.addingTimeInterval(TimeInterval(days) * 86_400)
        case .date(let ref):
            return ref
        case .expired:
            return .distantPast
        }
    }

    var isExpired: Bool {
        switch self {
        case .never:
            return false
        case .seconds(let seconds):
            return seconds <= 0
        case .days(let days):
            return days <= 0
        case .date(let ref):
            return ref.timeIntervalSinceNow <= 0
        case .expired:
            return true
        }
    }
}

public enum ExpirationExtending: Sendable {
    case none
    case cacheTime
    case expirationTime(_ expiration: StorageExpiration)
}

public enum CacheType: Sendable {
    case none
    case memory
    case disk

    public var cached: Bool {
        switch self {
        case .memory, .disk: return true
        case .none: return false
        }
    }
}
