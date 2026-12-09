import Foundation
import SwiftData

/// Det som hör till en låt (notes, markeringar, streck, hopplinjer och ackord) är kopplat
/// till låten med dess id. Tas låten bort följer allt det med.
@MainActor
enum SongCleanup {
    /// Tar bort allt som hör till låtarna och tar bort dem ur quizen.
    static func deleteAttachments(of ids: Set<UUID>, in context: ModelContext) {
        guard !ids.isEmpty else { return }
        purge(SongNote.self, in: context) { ids.contains($0.songID) }
        purge(Highlight.self, in: context) { ids.contains($0.songID) }
        purge(InkStroke.self, in: context) { ids.contains($0.songID) }
        purge(JumpMarker.self, in: context) { ids.contains($0.songID) }
        purge(ChordStamp.self, in: context) { ids.contains($0.songID) }
        for quiz in (try? context.fetch(FetchDescriptor<Song>())) ?? [] where quiz.quizSongIDs.contains(where: ids.contains) {
            quiz.quizSongIDs.removeAll(where: ids.contains)
        }
    }

    /// Körs vid start. Tar en gång bort sådant som blivit kvar efter låtar som tagits bort
    /// förut, och (en gång, på begäran december 2026) alla markeringar, streck och notes
    /// så att man kan börja om.
    static func runOnce(in context: ModelContext) {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "cleanup.orphans.v1") {
            let existing = Set(((try? context.fetch(FetchDescriptor<Song>())) ?? []).map(\.id))
            purge(SongNote.self, in: context) { !existing.contains($0.songID) }
            purge(Highlight.self, in: context) { !existing.contains($0.songID) }
            purge(InkStroke.self, in: context) { !existing.contains($0.songID) }
            purge(JumpMarker.self, in: context) { !existing.contains($0.songID) }
            purge(ChordStamp.self, in: context) { !existing.contains($0.songID) }
            defaults.set(true, forKey: "cleanup.orphans.v1")
        }
        if !defaults.bool(forKey: "cleanup.wipeAnnotations.2026-12") {
            purge(Highlight.self, in: context) { _ in true }
            purge(InkStroke.self, in: context) { _ in true }
            purge(SongNote.self, in: context) { _ in true }
            defaults.set(true, forKey: "cleanup.wipeAnnotations.2026-12")
            AppLog.info("Alla markeringar, streck och notes togs bort (engångsrensning).")
        }
        try? context.save()
    }

    private static func purge<T: PersistentModel>(_ type: T.Type, in context: ModelContext, where matches: (T) -> Bool) {
        for item in (try? context.fetch(FetchDescriptor<T>())) ?? [] where matches(item) {
            context.delete(item)
        }
    }
}
