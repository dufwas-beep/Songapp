import SwiftData
import SwiftUI

/// Lägg till låtar i en låtlista (eller ett quiz): sök, kryssa i och tryck "Lägg till".
struct AddSongsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    /// Låtar som redan finns (visas gråa men går ändå att välja).
    let existing: [UUID]
    let onAdd: ([UUID]) -> Void
    /// Låtlistan (för att välja vilket set låtarna hamnar i), nil för quiz.
    private var setlist: Setlist?
    @Query private var songs: [Song]
    /// Setet låtarna läggs sist i (1 …). Från början det sista.
    @State private var targetSet = 1

    init(title: String, existing: [UUID], onAdd: @escaping ([UUID]) -> Void) {
        self.title = title
        self.existing = existing
        self.onAdd = onAdd
    }

    init(setlist: Setlist) {
        self.init(title: "Lägg till i \(setlist.name)", existing: setlist.songIDs) { _ in }
        self.setlist = setlist
    }

    /// Antal set i låtlistan (minst 1).
    private var setCount: Int {
        guard let setlist else { return 1 }
        var count = 1
        for (index, item) in setlist.items.enumerated() where item == .setBreak && index > 0 { count += 1 }
        return count
    }

    /// Lägger låtarna sist i det valda setet.
    private func add(_ ids: [UUID]) {
        guard let setlist else {
            onAdd(ids)
            return
        }
        var items = setlist.items
        // Platsen före setgränsen som avslutar det valda setet (eller sist i listan).
        var set = 1
        var insertAt = items.count
        for (index, item) in items.enumerated() where item == .setBreak && index > 0 {
            if set == targetSet {
                insertAt = index
                break
            }
            set += 1
        }
        items.insert(contentsOf: ids.map { SetlistItem.song($0) }, at: insertAt)
        setlist.items = items
        try? setlist.modelContext?.save()
    }

    @State private var query = ""
    @State private var selected: Set<UUID> = []

    private var visible: [Song] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let filtered = q.isEmpty ? songs : songs.filter { $0.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return filtered.sorted(by: Song.swedishOrder)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(visible) { song in
                    Button {
                        if selected.contains(song.id) {
                            selected.remove(song.id)
                        } else {
                            selected.insert(song.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected.contains(song.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(selected.contains(song.id) ? Color.accentColor : Color.secondary)
                            // Låtar som redan finns i listan är gråa men går ändå att välja.
                            let alreadyIn = existing.contains(song.id)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .lineLimit(1)
                                    .foregroundStyle(alreadyIn ? .secondary : .primary)
                                if alreadyIn {
                                    Text("Finns redan i listan")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            // Egen sökruta överst – den inbyggda syntes inte alltid i rutan.
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 8) {
                    // Har listan flera set: välj tydligt vilket set låtarna hamnar i.
                    if setCount > 1 {
                        HStack(spacing: 10) {
                            Text("Läggs sist i")
                                .font(.subheadline.weight(.semibold))
                            Picker("Set", selection: $targetSet) {
                                ForEach(1...setCount, id: \.self) { number in
                                    Text("Set \(number)").tag(number)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    SearchField(text: $query, prompt: "Sök låt", focusOnAppear: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .onAppear { targetSet = setCount }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(setCount > 1 ? "Lägg till \(selected.count) i Set \(targetSet)" : "Lägg till \(selected.count)") {
                        // I bokstavsordning, oavsett i vilken ordning de kryssades i.
                        add(songs.sorted(by: Song.swedishOrder).map(\.id).filter(selected.contains))
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Markera alla") {
                        selected.formUnion(visible.map(\.id))
                    }
                    Spacer()
                    Button("Avmarkera alla") {
                        selected.subtract(visible.map(\.id))
                    }
                }
            }
        }
    }
}
