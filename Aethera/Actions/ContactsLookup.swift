import Contacts
import Foundation

/// "Email Lola", "напиши маме": the spoken name → one contact's email or phone, from the Mac's Contacts (asks for
/// Contacts permission once). Several matches are never guessed between — the turn asks which one.
enum ContactsLookup {
    enum Handle: Sendable { case email, phone }

    enum Resolution: Equatable, Sendable {
        case found(name: String, handle: String)
        case ambiguous([String])
        case none
        case denied
    }

    /// An address said outright ("send it to lola@example.com", "+998 90 123 45 67") needs no lookup.
    nonisolated static func literal(_ spoken: String, _ want: Handle) -> String? {
        let t = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        switch want {
        case .email:
            return t.range(of: #"^[^@\s]+@[^@\s]+\.[a-z]{2,}$"#, options: [.regularExpression, .caseInsensitive]) != nil ? t : nil
        case .phone:
            let digits = t.filter { $0.isNumber || $0 == "+" }
            return digits.filter(\.isNumber).count >= 7 && t.allSatisfy({ $0.isNumber || " +-()".contains($0) })
                ? digits : nil
        }
    }

    /// Name forms to search: the word as said and, for Russian case endings ("маме", "Лоле", "Саше"), the base
    /// form ("мама", "Лола", "Саша").
    nonisolated static func nameVariants(_ spoken: String) -> [String] {
        let t = spoken.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !t.isEmpty else { return [] }
        var out = [t]
        let lower = t.lowercased()
        for ending in ["ой", "е", "у", "ы", "и", "ю"] where lower.hasSuffix(ending) && lower.count > ending.count + 2 {
            let stem = String(t.dropLast(ending.count))
            out.append(stem + "а")
            out.append(stem + "я")
            break
        }
        return out
    }

    /// One contact with that kind of handle, or why not.
    nonisolated static func resolve(_ spoken: String, want: Handle) async -> Resolution {
        if let literal = literal(spoken, want) { return .found(name: literal, handle: literal) }
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard (try? await store.requestAccess(for: .contacts)) == true else { return .denied }
        } else if status != .authorized {
            return .denied
        }
        let keys: [CNKeyDescriptor] = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey,
                                       CNContactEmailAddressesKey, CNContactPhoneNumbersKey].map { $0 as CNKeyDescriptor }
        var seen: [String: (String, String)] = [:]  // contact id → (name, handle)
        for form in nameVariants(spoken) {
            let matches = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: form),
                                                      keysToFetch: keys)) ?? []
            for c in matches {
                let handle = want == .email ? c.emailAddresses.first.map { String($0.value) }
                    : c.phoneNumbers.first?.value.stringValue
                guard let handle else { continue }
                let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                seen[c.identifier] = (name.isEmpty ? c.nickname : name, handle)
            }
            if !seen.isEmpty { break }  // the word as said wins over a guessed base form
        }
        return pick(Array(seen.values))
    }

    nonisolated static func pick(_ matches: [(String, String)]) -> Resolution {
        switch matches.count {
        case 0: return .none
        case 1: return .found(name: matches[0].0, handle: matches[0].1)
        default: return .ambiguous(matches.map(\.0).sorted())
        }
    }
}
