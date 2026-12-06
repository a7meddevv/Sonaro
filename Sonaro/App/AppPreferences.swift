import Foundation
import Observation

/// User preferences. Contains no secrets and nothing about recordings, so UserDefaults is fine.
@MainActor
@Observable
final class AppPreferences {
    private enum Key {
        static let defaultMode = "recording.defaultMode"
        /// Settings of removed features: "show technical details" (before 1.0 (4)), the Face ID
        /// auto-lock delay and the share notice flag (before 1.0 (9)).
        static let removed = ["recording.showsTechnicalDetails", "security.autoLock", "share.unprotectedNoticeShown"]
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Mode used by the record button, widgets, controls and shortcuts that do not name one.
    var defaultMode: RecordingMode {
        didSet { defaults.set(defaultMode.rawValue, forKey: Key.defaultMode) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultMode = defaults.string(forKey: Key.defaultMode).flatMap(RecordingMode.init(rawValue:)) ?? .maximumQuality
        // Preferences of removed features are deleted (the Advanced page, the Face ID lock).
        for key in Key.removed { defaults.removeObject(forKey: key) }
    }
}

/// Navigation destinations inside the library.
enum Route: Hashable {
    /// Favorites, Recently Deleted and folders.
    case library
    case scope(LibraryScope)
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
