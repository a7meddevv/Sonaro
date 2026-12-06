import Foundation
import Testing
@testable import Sonaro

/// The ten bundled languages. `Scripts/check-localizations.py` checks the catalogs before the build;
/// these tests check what the built app actually contains.
@Suite("Localization")
struct LocalizationTests {
    @Test func appShipsEveryLanguage() {
        let shipped = Set(Bundle.main.localizations)
        for code in AppLanguage.supported {
            #expect(shipped.contains(code), "\(code) is missing from the app bundle")
        }
    }

    /// Every language's compiled table has the same keys as English, so nothing falls back silently.
    @Test(arguments: AppLanguage.supported)
    func everyLanguageHasEveryKey(code: String) throws {
        let english = try table(for: "en")
        let other = try table(for: code)
        let missing = Set(english.keys).subtracting(other.keys)
        #expect(missing.isEmpty, "\(code) misses \(missing.sorted().prefix(10))")
    }

    @Test(arguments: AppLanguage.supported.filter { $0 != "en" })
    func commonStringsAreTranslated(code: String) throws {
        let bundle = try #require(lproj(code))
        for key in ["Recordings", "Settings", "Share", "Language", "Closes the player"] {
            let value = bundle.localizedString(forKey: key, value: "<missing>", table: nil)
            #expect(value != "<missing>" && value != key, "\(key) is not translated in \(code)")
        }
    }

    @Test func pluralsFollowTheLanguage() throws {
        let ar = try #require(lproj("ar"))
        let format = ar.localizedString(forKey: "Delete %lld recordings?", value: nil, table: nil)
        let two = String.localizedStringWithFormat(format, 2)
        let three = String.localizedStringWithFormat(format, 3)
        #expect(two != three, "Arabic needs distinct dual and plural forms")
        let en = try #require(lproj("en"))
        let enFormat = en.localizedString(forKey: "Delete %lld recordings?", value: nil, table: nil)
        #expect(String.localizedStringWithFormat(enFormat, 1) == "Delete 1 recording?")
        #expect(String.localizedStringWithFormat(enFormat, 4) == "Delete 4 recordings?")
    }

    @Test func languageNamesAreWrittenInTheirOwnLanguage() {
        #expect(AppLanguage.name(of: "ar") == "العربية")
        #expect(AppLanguage.name(of: "es") == "Español")
        #expect(AppLanguage.name(of: "fr") == "Français")
        for code in AppLanguage.supported {
            #expect(!AppLanguage.name(of: code).isEmpty)
        }
    }

    private func lproj(_ code: String) -> Bundle? {
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    private func table(for code: String) throws -> [String: Any] {
        let bundle = try #require(lproj(code), "no \(code).lproj")
        let url = try #require(bundle.url(forResource: "Localizable", withExtension: "strings"),
                               "no compiled Localizable.strings for \(code)")
        var dict = (NSDictionary(contentsOf: url) as? [String: Any]) ?? [:]
        // Plural keys live in the stringsdict.
        if let plurals = bundle.url(forResource: "Localizable", withExtension: "stringsdict"),
           let extra = NSDictionary(contentsOf: plurals) as? [String: Any] {
            dict.merge(extra) { a, _ in a }
        }
        return dict
    }
}
