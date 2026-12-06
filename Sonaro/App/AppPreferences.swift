import Foundation
import Observation

/// User preferences. Contains no secrets and nothing about recordings, so UserDefaults is fine.
@MainActor
@Observable
final class AppPreferences {
    private enum Key {
        static let defaultMode = "recording.defaultMode"
        static let autoLock = "security.autoLock"
        static let removed = ["recording.showsTechnicalDetails"]
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Mode used by the record button, widgets, controls and shortcuts that do not name one.
    var defaultMode: RecordingMode {
        didSet { defaults.set(defaultMode.rawValue, forKey: Key.defaultMode) }
    }

    /// With Face ID on: how long Sonaro may stay in the background before it locks again.
    var autoLock: AutoLock {
        didSet { defaults.set(autoLock.rawValue, forKey: Key.autoLock) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultMode = defaults.string(forKey: Key.defaultMode).flatMap(RecordingMode.init(rawValue:)) ?? .maximumQuality
        autoLock = AutoLock(rawValue: defaults.integer(forKey: Key.autoLock)) ?? .immediately
        // Builds before 1.0 (4) stored a "show technical details" switch; the Advanced page is gone.
        for key in Key.removed { defaults.removeObject(forKey: key) }
    }
}

/// When Sonaro locks again after leaving it (Face ID on only). Locking the iPhone always locks it.
enum AutoLock: Int, CaseIterable, Identifiable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: LocalizedStringResource {
        switch self {
        case .immediately: "Immediately"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        }
    }
}

/// Navigation destinations inside the unlocked library.
enum Route: Hashable {
    /// Favorites, Recently Deleted and folders.
    case library
    case scope(LibraryScope)
    case recording(UUID)
}

/// Which part of the library a list shows.
enum LibraryScope: Hashable {
    case all
    case favorites
    case folder(UUID)
    case recentlyDeleted

    /// Stable name for UI tests.
    var testName: String {
        switch self {
        case .all: "all"
        case .favorites: "favorites"
        case .folder: "folder"
        case .recentlyDeleted: "deleted"
        }
    }
}
