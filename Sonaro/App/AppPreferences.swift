import Foundation
import Observation

/// User preferences. Contains no secrets and nothing about recordings, so UserDefaults is fine.
@MainActor
@Observable
final class AppPreferences {
    private enum Key {
        static let defaultMode = "recording.defaultMode"
        static let showsTechnicalDetails = "recording.showsTechnicalDetails"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Mode used by the record button, widgets, controls and shortcuts that do not name one.
    var defaultMode: RecordingMode {
        didSet { defaults.set(defaultMode.rawValue, forKey: Key.defaultMode) }
    }

    /// Shows format, input and level meters on the recording screen (advanced).
    var showsTechnicalDetails: Bool {
        didSet { defaults.set(showsTechnicalDetails, forKey: Key.showsTechnicalDetails) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultMode = defaults.string(forKey: Key.defaultMode).flatMap(RecordingMode.init(rawValue:)) ?? .maximumQuality
        showsTechnicalDetails = defaults.bool(forKey: Key.showsTechnicalDetails)
    }
}

/// Navigation destinations inside the unlocked library.
enum Route: Hashable {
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
