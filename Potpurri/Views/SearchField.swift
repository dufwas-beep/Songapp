import SwiftUI

/// Sökruta i sidospalten.
struct SearchField: View {
    @Binding var text: String
    let prompt: String
    /// Tangentbordet kommer upp direkt (t.ex. i "Lägg till låtar").
    var focusOnAppear = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Rensa sökningen")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        // Tryck var som helst i rutan för att skriva.
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .task {
            guard focusOnAppear else { return }
            try? await Task.sleep(for: .milliseconds(400))
            focused = true
        }
    }
}
