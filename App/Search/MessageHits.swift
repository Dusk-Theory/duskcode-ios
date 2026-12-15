// "In messages": the chat list's search also looks inside saved chats (`Engine.search`) and
// lists the messages it finds, newest first, each with its chat and the line around the
// match. A tap opens the chat at that message, which flashes.
import DuskCore
import SwiftUI

struct MessageHits: View {
    let query: String
    let hits: [SearchHit]
    let open: (SearchHit) -> Void

    var body: some View {
        if !hits.isEmpty {
            Section {
                ForEach(hits) { hit in
                    Button { open(hit) } label: { row(hit) }
                        .buttonStyle(.pressable(.row))
                        .duskHover()
                        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            } header: {
                Text(uiString("in_messages", table: .search))
                    .font(Dusk.text(13, .medium))
                    .foregroundStyle(Dusk.muted)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .padding(.leading, 8)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    /// The hits for `query` after 250 ms of quiet; nil when the caller's task was cancelled
    /// meanwhile (the query changed again). Too short a query finds nothing.
    static func load(_ query: String, search: (String) async -> [SearchHit]) async -> [SearchHit]? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= SearchHit.minQuery else { return [] }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return nil }
        let found = await search(query)
        return Task.isCancelled ? nil : found
    }

    private func row(_ hit: SearchHit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hit.title.isBlank ? uiString("new_chat", table: .chat) : hit.title)
                .font(Dusk.text(14, .semibold))
                .foregroundStyle(Dusk.ink)
                .lineLimit(1)
            Text(highlighted(hit.snippet))
                .font(Dusk.text(14))
                .foregroundStyle(Dusk.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(hit.role == "user" ? uiString("hit_yours", table: .search) : uiString("hit_answer", table: .search))
    }

    /// The snippet with every match in the accent colour.
    private func highlighted(_ snippet: String) -> AttributedString {
        var text = AttributedString(snippet)
        for range in TextFold.ranges(of: query.trimmingCharacters(in: .whitespacesAndNewlines), in: snippet) {
            guard let lower = AttributedString.Index(range.lowerBound, within: text),
                  let upper = AttributedString.Index(range.upperBound, within: text) else { continue }
            text[lower..<upper].foregroundColor = Dusk.amber
            text[lower..<upper].font = Dusk.text(14, .semibold)
        }
        return text
    }
}
