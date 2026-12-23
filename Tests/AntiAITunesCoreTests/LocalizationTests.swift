import Foundation
import Testing

@testable import AntiAITunesCore

struct LocalizationTests {
    /// The core's table for `language`, read by path, so the result does not depend on the system's languages.
    static func table(_ language: String) throws -> [String: String] {
        let url = try #require(
            Bundle.module.url(
                forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
        let table = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try #require(table as? [String: String])
    }

    /// The format placeholders in `text`, sorted, so positional ones may change order.
    static func placeholders(_ text: String) -> [String] {
        text.matches(of: /%(\d+\$)?[@a-zA-Z]/).map { String($0.output.0) }.sorted()
    }

    @Test func translatesEveryKeyWithTheSamePlaceholders() throws {
        let english = try Self.table("en-GB")
        let portuguese = try Self.table("pt-PT")
        #expect(english.count > 50)
        #expect(Set(portuguese.keys) == Set(english.keys))
        for (key, text) in english {
            #expect(Self.placeholders(portuguese[key] ?? "") == Self.placeholders(text), "\(key)")
        }
    }

    @Test func choosesThePluralFormAndFillsInTheNumber() {
        #expect(localized(count: 1, "count.lists") == "1 list")
        #expect(localized(count: 0, "count.lists") == "0 lists")
        #expect(localized(count: 2, "count.artists") == "2 artists")
    }

    @Test func leavesTextWithoutArgumentsAsItIs() {
        #expect(localized("form.list.path") == "Enter the path to the artist names, such as $.artists[*].name.")
    }
}
