import Foundation

/// The text for `key` from the core's string table, with `arguments` filled in.
///
/// The arguments fill `%@` placeholders, so callers format numbers and dates first.
func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let format = NSLocalizedString(key, bundle: .module, comment: "")
    // Without arguments the text is used as is, so a literal `%` stays intact.
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

/// The text for `number` with the `.one` or `.other` form of `key`, such as "1 artist" or "2 artists".
///
/// shortcut: `number == 1` is the CLDR "one" rule for whole numbers in English and European Portuguese only.
/// Move to `.stringsdict` when Foundation on Linux reads it, or when a language with other plural rules arrives.
func localized(count number: Int, _ key: String) -> String {
    localized("\(key).\(number == 1 ? "one" : "other")", number.formatted())
}
