import SwiftData
import SwiftUI

/// Liggande: låtlistor/bibliotek till vänster och låten till höger.
/// Stående: låten i helskärm och sidospalten som en meny man drar fram.
struct ContentView: View {
    @Query private var songs: [Song]
    @Query private var setlists: [Setlist]
    @Environment(\.modelContext) private var context
    @State private var selection: Song?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var player = Player()
    @State private var colorCodes = ColorCodes()
    @State private var webListsMessage: String?
    @State private var sounds = SoundEngine()
    @State private var spotify = SpotifyController()
    @State private var renameDraft = ""
    @State private var doveStart: Date?
    @AppStorage("migratedSongNotes") private var migratedSongNotes = false
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("stageMode") private var stageMode = false
    @AppStorage("hasSeenGuide") private var hasSeenGuide = false
    /// Sidospaltens bredd – dras i handtaget mellan spalten och låten.
    @AppStorage("sidebarWidth") private var sidebarWidth: Double = 380
    @State private var sidebarDrag: CGFloat?
    @State private var windowSize: CGSize = .zero
    /// Svar när delade låtar (t.ex. via AirDrop) har tagits emot.
    @State private var receivedMessage: String?
    @State private var order = LibraryOrder()
    /// Ökas när en låt byter namn, så att bokstavsordningen räknas om.
    @State private var titleVersion = 0

    /// Låtarna i bokstavsordning och uppslag på id. Räknas bara om när låtar läggs till,
    /// tas bort eller byter namn – inte vid varje låtbyte.
    final class LibraryOrder {
        var key: Int?
        var ids: [UUID] = []
        var byID: [UUID: Song] = [:]
    }

    private var currentOrder: LibraryOrder {
        var hasher = Hasher()
        hasher.combine(titleVersion)
        for song in songs { hasher.combine(ObjectIdentifier(song)) }
        let key = hasher.finalize()
        if order.key != key {
            let sorted = songs.sorted(by: Song.swedishOrder)
            order.ids = sorted.map(\.id)
            order.byID = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            order.key = key
        }
        return order
    }
    @Environment(\.scenePhase) private var scenePhase

    private func song(_ id: UUID?) -> Song? {
        guard let id else { return nil }
        return currentOrder.byID[id]
    }

    /// Nästa (+1) eller förra (−1) låt: i listan låten valdes ur, annars i biblioteket.
    private func neighbor(_ step: Int) -> Song? {
        guard var id = selection?.id else { return nil }
        if player.playingSuggestionID == id {
            // Ett förslag spelas: Nästa fortsätter i listan efter låten man spelade innan,
            // Förra går tillbaka till den.
            guard let back = player.suggestionReturnID else { return nil }
            if step < 0 { return song(back) }
            id = back
        }
        let order = player.queue.contains(id) ? player.queue : currentOrder.ids
        guard let index = order.firstIndex(of: id), order.indices.contains(index + step) else { return nil }
        return song(order[index + step])
    }

    // Delad i flera delar – som en enda lång kedja blev den för stor för kompilatorn.
    var body: some View {
        withEnvironment(withSelectionEvents(withEvents(withPresentations(layout))))
    }

    /// Listorna och låten, med startanimationen, guiden och duvan ovanpå.
    private var layout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(selection: $selection)
                .themedBackground()
                .navigationSplitViewColumnWidth(CGFloat(sidebarWidth))
        } detail: {
            SongDetailView(
                song: selection,
                previous: neighbor(-1),
                next: neighbor(1),
                preview: song(player.previewID),
                onSelect: { song in
                    player.startSwitchTimer()
                    player.playingSuggestionID = nil
                    selection = song
                },
                onPlayPreview: { song in
                    // Låtlistan ändras inte när ett förslag spelas.
                    player.startSwitchTimer()
                    player.previewID = nil
                    // Kom ihåg var man var i listan (inte om man redan spelar ett förslag).
                    if let current = selection?.id, current != player.playingSuggestionID {
                        player.suggestionReturnID = current
                    }
                    player.playingSuggestionID = song.id
                    selection = song
                },
                sidebarHidden: columnVisibility == .detailOnly,
                onToggleSidebar: {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                    }
                }
            )
            .themedBackground()
            .overlay(alignment: .bottomLeading) {
                SwitchTimerLabel().padding(24)
            }
            // Rec: kamerabilden i en liten ruta medan det spelar in.
            .overlay(alignment: .bottomTrailing) {
                RecordingWindow()
                    .padding(.trailing, 24)
                    .padding(.bottom, 96)
            }
            .overlay(alignment: .leading) {
                // Liggande: dra i handtaget vid kanten för att göra listorna bredare/smalare.
                if columnVisibility != .detailOnly && windowSize.width > windowSize.height {
                    SidebarResizeHandle(width: $sidebarWidth, drag: $sidebarDrag)
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            windowSize = size
        }
        .overlay {
            LaunchAnimation()
        }
        .overlay {
            if let pages = player.guidePages {
                GuideTour(pages: pages) { player.guidePages = nil }
                    .transition(.opacity)
            }
        }
        .overlay {
            if let doveStart {
                DoveFlight(start: doveStart)
                    .id(doveStart)
            }
        }
        .onChange(of: player.doveFlights) {
            let start = Date()
            doveStart = start
            Task {
                try? await Task.sleep(for: .seconds(DoveFlight.duration))
                if doveStart == start { doveStart = nil }
            }
        }
        // Låttexten i PDF:er och bilder läses ut i bakgrunden så att sökningen hittar den.
        .task(id: songs.count) {
            // Alla PDF:er ritas en gång till färdiga sidor, så att varje låt öppnas direkt.
            PDFPageRenderer.shared.prepare(songs.filter { $0.kind == .pdf }.map(\.fileURL))
            await SearchIndexer.run(songs: songs, progress: player.indexing)
        }
    }

    /// Rutor, ark och meddelanden.
    private func withPresentations<Content: View>(_ content: Content) -> some View {
        content
        .alert("Byt namn på låten", isPresented: Binding(get: { player.renamingSongID != nil }, set: { if !$0 { player.renamingSongID = nil } })) {
            TextField("Namn", text: $renameDraft)
            Button("Avbryt", role: .cancel) {}
            Button("Spara") {
                let name = renameDraft.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, let found = song(player.renamingSongID) { found.title = name }
                player.renamingSongID = nil
            }
        }
        .onChange(of: player.renamingSongID) { _, id in
            if id == nil { titleVersion += 1 }
            renameDraft = song(id)?.title ?? ""
        }
        .sheet(isPresented: Binding(get: { player.editingTextSongID != nil }, set: { if !$0 { player.editingTextSongID = nil } })) {
            if let found = song(player.editingTextSongID) {
                SongTextEditor(song: found)
            }
        }
        .sheet(isPresented: Binding(get: { player.ideasOpen }, set: { player.ideasOpen = $0 })) {
            IdeaBoxView()
        }
        .sheet(isPresented: Binding(get: { player.guideChooserOpen }, set: { player.guideChooserOpen = $0 })) {
            GuideChooser { pages in
                player.guideChooserOpen = false
                // Rundturen börjar när valet har stängts.
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    player.guidePages = pages
                }
            }
            .themedBackground()
        }
        // Låtar som delats från någon annans Potpurri (AirDrop, Filer, Mail).
        .onOpenURL { url in
            guard url.pathExtension.lowercased() == "potpurri" else { return }
            Task { receivedMessage = await SharedSongsReceiver.receive(url, context: context) }
        }
        .alert("Delade låtar", isPresented: Binding(get: { receivedMessage != nil }, set: { if !$0 { receivedMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(receivedMessage ?? "")
        }
        // Lägg till låtar i ett quiz (rutan öppnas här, utanför låtvyn).
        .sheet(isPresented: Binding(get: { player.addingToQuizID != nil }, set: { if !$0 { player.addingToQuizID = nil } })) {
            if let quiz = song(player.addingToQuizID) {
                AddSongsSheet(title: "Låtar till \(quiz.title)", existing: quiz.quizSongIDs) { ids in
                    quiz.quizSongIDs.append(contentsOf: ids)
                    try? context.save()
                }
            }
        }
        // Nya listor från hemsidan: en diskret rad överst som försvinner av sig själv –
        // ingen ruta som måste tryckas bort mitt i en låt.
        .overlay(alignment: .top) {
            if let webListsMessage {
                Label(webListsMessage, systemImage: "globe")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.accentColor, lineWidth: 1.5))
                    .padding(.top, 8)
                    .padding(.horizontal, 40)
                    .onTapGesture { self.webListsMessage = nil }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: webListsMessage) {
                        try? await Task.sleep(for: .seconds(6))
                        withAnimation { self.webListsMessage = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.3), value: webListsMessage)
    }

    /// Utseendet och det alla vyer delar på.
    private func withEnvironment<Content: View>(_ content: Content) -> some View {
        content
            // Scenläget är alltid mörkt.
            .preferredColorScheme(stageMode ? .dark : appearance.colorScheme)
            .environment(player)
            .environment(colorCodes)
            .environment(sounds)
            .environment(spotify)
    }

    /// Det som händer när något ändras.
    private func withEvents<Content: View>(_ content: Content) -> some View {
        content
        // Nästa dag (efter kl. 06) börjar en ny spelning av sig själv.
        // Allt man ritat, flyttat och ändrat sparas när man slutar rita, stänger hopplinjerna
        // eller ackorden, och när appen läggs undan.
        .onChange(of: player.pen) { _, pen in if pen == .off { try? context.save() } }
        .onChange(of: player.editingMarkers) { _, on in if !on { try? context.save() } }
        .onChange(of: player.chordsOn) { _, on in if !on { try? context.save() } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { try? context.save() }
            if phase == .active {
                player.startNewGigIfStale()
                runAutoBackup()
                syncWebLists()
            }
        }
        .onChange(of: player.songsToDelete) { _, ids in
            guard !ids.isEmpty else { return }
            if ids.count == 1 {
                deleteSongs(ids)
            } else {
                Task {
                    // Testlåtarna: vänta tills inställningarna har stängts.
                    try? await Task.sleep(for: .milliseconds(400))
                    deleteSongs(ids)
                }
            }
        }
        .onChange(of: player.requestedSongID) { _, id in
            guard let id else { return }
            selection = song(id)
            player.requestedSongID = nil
        }
    }

    /// Låtbyten, hemknappen och starten.
    private func withSelectionEvents<Content: View>(_ content: Content) -> some View {
        content
        // Hemknappen: ingen låt vald = välkomstsidan med lyckohjulet.
        .onChange(of: player.homeRequests) {
            player.playingSuggestionID = nil
            selection = nil
        }
        .onChange(of: selection) { _, song in
            if let song {
                let length = song.text?.utf16.count ?? 0
                AppLog.info("Öppnar \"\(song.title)\" (\(song.kindRaw), \(length) tecken text)")
            }
            player.markSwitchSelected()
            // Har appen stått öppen över natten börjar en ny spelning vid första låten.
            player.startNewGigIfStale()
            player.selectedSongID = song?.id
            player.updateColors(for: song)
            if player.previewID == song?.id { player.previewID = nil }
        }
        .onAppear {
            // Skärmen släcks aldrig medan Potpurri är öppen.
            UIApplication.shared.isIdleTimerDisabled = true
            fixSongsImportedAsNotes()
            SongCleanup.runOnce(in: context)
            VideoCapture.shared.saveWaitingRecordings()
            player.startNewGigIfStale()
            runAutoBackup()
            syncWebLists()
            // Guiden visas första gången, efter startanimationen.
            if !hasSeenGuide {
                hasSeenGuide = true
                Task {
                    try? await Task.sleep(for: .seconds(2.5))
                    player.guideChooserOpen = true
                }
            }
        }
    }

    /// Webblistor: listor som förberetts på hemsidan hämtas, och biblioteket skickas dit.
    private func syncWebLists() {
        guard WebLists.isOn else { return }
        Task {
            do {
                let result = try await WebLists.sync(context: context, colorNames: colorCodes.names, colorCount: colorCodes.count)
                guard !result.lists.isEmpty else { return }
                var text = "Från hemsidan: " + result.lists.joined(separator: ", ") + "."
                if result.missingSongs > 0 {
                    text += " \(result.missingSongs) låtar fanns inte i biblioteket och hoppades över."
                }
                webListsMessage = text
            } catch {
                AppLog.problem("Webblistor: \(error.localizedDescription)")
            }
        }
    }

    /// Veckans automatiska säkerhetskopia – en stund efter start så att appen hinner igång.
    private func runAutoBackup() {
        guard AutoBackup.isOn else { return }
        Task {
            try? await Task.sleep(for: .seconds(20))
            try? await AutoBackup.runIfDue(context: context, colorNames: colorCodes.names)
        }
    }

    /// Tar bort låtar ur biblioteket, låtlistorna och allt som visas just nu.
    private func deleteSongs(_ ids: Set<UUID>) {
        if let id = selection?.id, ids.contains(id) { selection = nil }
        if let id = player.previewID, ids.contains(id) { player.previewID = nil }
        if let id = player.playingSuggestionID, ids.contains(id) { player.playingSuggestionID = nil }
        if let id = player.drawerSongID, ids.contains(id) { player.drawerSongID = nil }
        player.queue.removeAll(where: ids.contains)
        player.pinned.removeAll(where: ids.contains)
        for list in setlists where list.songIDs.contains(where: ids.contains) {
            for id in list.songIDs where ids.contains(id) { list.removeSong(id) }
        }
        for song in songs where ids.contains(song.id) {
            SongFileStore.delete(song.fileName)
            context.delete(song)
        }
        // Notes, markeringar, streck, hopplinjer och ackord följer med låten.
        SongCleanup.deleteAttachments(of: ids, in: context)
        try? context.save()
        player.songsToDelete = []
    }

    /// Tidigare blev OnSong-låtar utan ackord felaktigt anteckningar. Bara quizmanus
    /// ska vara anteckningar; övriga görs om till låtar (en gång).
    private func fixSongsImportedAsNotes() {
        guard !migratedSongNotes else { return }
        for song in songs where song.kind == .note && !NoteText.looksLikeQuiz(song.text ?? "") {
            song.kindRaw = SongKind.text.rawValue
        }
        migratedSongNotes = true
    }
}

/// Handtaget mellan sidospalten och låten. En rosa linje visar den nya kanten medan
/// man drar; bredden ändras när man släpper (så att listorna inte ritas om hela tiden).
private struct SidebarResizeHandle: View {
    @Binding var width: Double
    @Binding var drag: CGFloat?
    static let range: ClosedRange<Double> = 300...640

    var body: some View {
        ZStack(alignment: .leading) {
            if let drag {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 3)
                    .frame(maxHeight: .infinity)
                    .offset(x: drag)
                    .allowsHitTesting(false)
            }
            Capsule()
                .fill(drag == nil ? Color.secondary.opacity(0.4) : Color.accentColor)
                .frame(width: 5, height: 48)
                .padding(.leading, 5)
                .frame(width: 26, height: 120, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { value in
                            let target = min(max(width + value.translation.width, Self.range.lowerBound), Self.range.upperBound)
                            drag = CGFloat(target - width)
                        }
                        .onEnded { _ in
                            if let drag { width += Double(drag) }
                            drag = nil
                        }
                )
                .accessibilityLabel("Ändra bredden på listorna")
        }
    }
}

/// Liten klocka (TT:MM) när sidospalten är dold.
struct ClockLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.everyMinute) { context in
                Text(context.date, format: Date.FormatStyle(locale: Locale(identifier: "sv_SE")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
            }
            SetTimerButton()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
    }
}

/// Tidtagaren (slås på under kugghjulet): hur lång tid det senaste låtbytet tog.
private struct SwitchTimerLabel: View {
    @Environment(Player.self) private var player
    @AppStorage("showsSwitchTimer") private var showsSwitchTimer = false

    var body: some View {
        if showsSwitchTimer, let report = player.lastSwitchReport {
            Text(report)
                .font(.footnote.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .allowsHitTesting(false)
        }
    }
}
