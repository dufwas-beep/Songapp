import Foundation
import Security
import SwiftData

/// Webblistor: låtlistor och quiz som förberetts på hemsidan (jonnyduva.se/potpurri).
/// Appen skickar bibliotekets titlar och kategorier dit och hämtar färdiga listor när den
/// öppnas. Se docs/webblistor.md för hur appen och hemsidan pratar med varandra.
@MainActor
enum WebLists {
    static let defaultAddress = "https://jonnyduva.se/potpurri/api.php"
    private static let addressKey = "webListsAddress"
    private static let libraryHashKey = "webListsLibraryHash"
    private static let importedKey = "webListsImported"
    private static let lastSyncKey = "webListsLastSync"
    private static var isSyncing = false

    static var address: String {
        get { UserDefaults.standard.string(forKey: addressKey) ?? defaultAddress }
        set {
            let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value != address else { return }
            UserDefaults.standard.set(value, forKey: addressKey)
            // Ny server: biblioteket skickas på nytt.
            UserDefaults.standard.removeObject(forKey: libraryHashKey)
        }
    }

    /// Den hemliga nyckeln ligger i nyckelringen, inte bland vanliga inställningar.
    static var key: String {
        get { Keychain.read("webListsKey") ?? "" }
        set {
            let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value != key else { return }
            Keychain.write(value, for: "webListsKey")
            UserDefaults.standard.removeObject(forKey: libraryHashKey)
        }
    }

    static var isOn: Bool { !key.isEmpty && URL(string: address) != nil }

    static var lastSync: Date? {
        UserDefaults.standard.object(forKey: lastSyncKey) as? Date
    }

    /// Hemsidans sida med nyckeln i länken (efter #, så att den inte skickas till servern).
    static var pageURL: URL? {
        guard isOn, let api = URL(string: address) else { return nil }
        let folder = api.deletingLastPathComponent().absoluteString
        return URL(string: folder + "#key=" + (key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key))
    }

    struct Result {
        var lists: [String] = []
        var missingSongs = 0
    }

    enum SyncError: LocalizedError {
        case wrongKey
        case server(String)

        var errorDescription: String? {
            switch self {
            case .wrongKey: return "Fel nyckel. Kontrollera nyckeln under Webblistor."
            case .server(let message): return message
            }
        }
    }

    /// Skickar biblioteket (om det ändrats) och hämtar nya listor.
    /// `forceLibrary`: skicka biblioteket även om inget ändrats ("Synka nu").
    static func sync(context: ModelContext, colorNames: [String], colorCount: Int, forceLibrary: Bool = false) async throws -> Result {
        // En synk i taget, så att en lista aldrig läggs in två gånger.
        guard isOn, !isSyncing else { return Result() }
        isSyncing = true
        defer { isSyncing = false }
        if forceLibrary { UserDefaults.standard.removeObject(forKey: libraryHashKey) }
        try await uploadLibraryIfChanged(context: context, colorNames: colorNames, colorCount: colorCount)
        let result = try await fetchInbox(context: context)
        UserDefaults.standard.set(Date(), forKey: lastSyncKey)
        return result
    }

    // MARK: Biblioteket

    private struct LibraryPayload: Encodable {
        var version = 1
        var updated: String
        var categoryNames: [String]
        var songs: [LibrarySong]
    }

    private struct LibrarySong: Encodable {
        var id: UUID
        var title: String
        var kind: String
        var categories: [Int]
        var quiz: Bool
        var key: String?
    }

    private static func uploadLibraryIfChanged(context: ModelContext, colorNames: [String], colorCount: Int) async throws {
        let songs = try context.fetch(FetchDescriptor<Song>()).sorted(by: Song.swedishOrder)
        let names = Array(colorNames.prefix(colorCount))
        let entries = songs.map { song in
            LibrarySong(
                id: song.id,
                title: song.title,
                kind: song.kindRaw,
                categories: song.colorTags.filter { $0 < colorCount },
                quiz: LibraryView.isQuiz(song),
                key: song.displayKey
            )
        }
        // Bara när något ändrats – tiden räknas inte in i jämförelsen.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let fingerprint = try encoder.encode(LibraryPayload(updated: "", categoryNames: names, songs: entries))
        let stableHash = String(fingerprint.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) })
        guard UserDefaults.standard.string(forKey: libraryHashKey) != stableHash else { return }

        let payload = LibraryPayload(updated: ISO8601DateFormatter().string(from: Date()), categoryNames: names, songs: entries)
        _ = try await request("library", method: "POST", body: try JSONEncoder().encode(payload))
        UserDefaults.standard.set(stableHash, forKey: libraryHashKey)
        AppLog.info("Webblistor: biblioteket skickat (\(entries.count) låtar).")
    }

    // MARK: Inkorgen

    private struct Inbox: Decodable {
        var lists: [WebList]
    }

    private struct WebList: Decodable {
        var id: String
        var name: String
        var type: String
        var items: [Item]

        struct Item: Decodable {
            var song: UUID?
            var isBreak: Bool?

            enum CodingKeys: String, CodingKey {
                case song
                case isBreak = "break"
            }
        }
    }

    private static func fetchInbox(context: ModelContext) async throws -> Result {
        let data = try await request("inbox", method: "GET", body: nil)
        let inbox = try JSONDecoder().decode(Inbox.self, from: data)
        guard !inbox.lists.isEmpty else { return Result() }

        let existing = Set(try context.fetch(FetchDescriptor<Song>()).map(\.id))
        // Listor som redan lagts in (om kvittensen inte kom fram förra gången).
        // I den ordning de lades in, så att det är de äldsta som glöms först.
        var importedOrder = UserDefaults.standard.stringArray(forKey: importedKey) ?? []
        var imported = Set(importedOrder)
        var result = Result()
        for list in inbox.lists where !imported.contains(list.id) {
            let name = list.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Lista från hemsidan" : list.name
            var songIDs: [UUID] = []
            var breaks: [Int] = []
            for item in list.items {
                if item.isBreak == true {
                    if !songIDs.isEmpty, breaks.last != songIDs.count { breaks.append(songIDs.count) }
                } else if let id = item.song {
                    if existing.contains(id) { songIDs.append(id) } else { result.missingSongs += 1 }
                }
            }
            if list.type == "quiz" {
                // Ett quiz är en anteckning vars namn innehåller "Quiz" eller "HLS".
                let title = LibraryView.isQuizTitle(name) ? name : "Quiz \(name)"
                let quiz = Song(title: title, kind: .note, text: "")
                quiz.quizSongIDs = songIDs
                context.insert(quiz)
            } else {
                context.insert(Setlist(name: name, songIDs: songIDs, setBreaks: breaks))
            }
            imported.insert(list.id)
            importedOrder.append(list.id)
            result.lists.append(name)
        }
        try context.save()
        // Kom ihåg de senaste (så att inget läggs in två gånger) och kvittera.
        UserDefaults.standard.set(Array(importedOrder.suffix(200)), forKey: importedKey)
        let ids = inbox.lists.map(\.id)
        _ = try await request("ack", method: "POST", body: try JSONEncoder().encode(["ids": ids]))
        AppLog.info("Webblistor: hämtade \(result.lists.count) lista/listor: \(result.lists.joined(separator: ", "))" + (result.missingSongs > 0 ? " (\(result.missingSongs) låtar saknades i biblioteket)" : ""))
        return result
    }

    // MARK: Anrop

    private struct ServerError: Decodable {
        var fel: String?
    }

    private static func request(_ action: String, method: String, body: Data?) async throws -> Data {
        guard var components = URLComponents(string: address) else { throw SyncError.server("Adressen till hemsidan är fel.") }
        components.queryItems = [URLQueryItem(name: "action", value: action)]
        guard let url = components.url else { throw SyncError.server("Adressen till hemsidan är fel.") }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "X-Potpurri-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SyncError.wrongKey }
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(ServerError.self, from: data))?.fel
            throw SyncError.server("Hemsidan svarade \(status)" + (message.map { ": \($0)" } ?? "."))
        }
        return data
    }
}

/// Enkel lagring av hemligheter i iPadens nyckelring.
enum Keychain {
    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Potpurri",
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Potpurri",
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
