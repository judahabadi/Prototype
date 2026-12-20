import SwiftUI

struct TryItView: View {
    @State private var text = ""
    @FocusState private var isFocused: Bool
    /// Example the user picked to type (shown as the placeholder).
    @State private var prompt: String?

    private static let examples = [
        "Hello, how are you?",
        "Where is the train station?",
        "I would like a coffee, please",
        "See you tomorrow"
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Info strip
            HStack(spacing: 10) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.accentColor)
                Text("Switch to ProtoType with the 🌐 key, then type below")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color(.separator)).frame(height: 0.5)
            }

            // Full-bleed typing area
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt.map { "Type: \($0)" } ?? "Enter text")
                        .foregroundStyle(.tertiary)
                        .font(.body)
                        .padding(.horizontal, 16)
                        .padding(.top, 18)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $text)
                    .font(.body)
                    .textInputAutocapitalization(.sentences)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .scrollContentBackground(.hidden)
                    .focused($isFocused)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Example sentences to try (hidden once the user starts typing).
            if text.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Try typing one of these")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.examples, id: \.self) { example in
                                Button(example) {
                                    prompt = example
                                    isFocused = true
                                }
                                .font(.subheadline)
                                .buttonStyle(.glass)
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .background(BrandColor.pageWash.ignoresSafeArea())
        .onTapGesture { isFocused = true }
    }
}
