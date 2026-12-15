// The connectors the user switched on, ready for the tool registry, and the prompt line
// with the current date and time.
import Foundation

public enum Connectors {
    /// The connector tools `settings` switch on, in a stable order. `folder` finds the
    /// current chat's session folder (display_image); `confirm` asks the user (open_url).
    public static func tools(_ settings: ConnectorSettings, secrets: any SecretStore, client: WebClient = WebClient(),
                             folder: @escaping @Sendable () async throws -> URL,
                             confirm: @escaping @Sendable (URL, String?) async -> OpenURLChoice) -> [any ConnectorTool] {
        var tools: [any ConnectorTool] = []
        if settings.webSearch {
            tools.append(WebSearchTool(settings: { settings }, secrets: secrets, client: client))
        }
        if settings.webFetch { tools.append(WebFetchTool(client: client)) }
        if settings.images {
            tools.append(ImageSearchTool(client: client))
            tools.append(DisplayImageTool(client: client, folder: folder))
        }
        if settings.openURL { tools.append(OpenURLTool(confirm: confirm)) }
        return tools
    }

    /// "Current date and time: Tuesday, 15 December 2026, 14:05 (Europe/Moscow, UTC+03:00)."
    /// Minutes, not seconds: the line changes the prompt (and its cache) at most once a minute.
    public static func timeNote(_ date: Date, zone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        let offset = zone.secondsFromGMT(for: date)
        let sign = offset < 0 ? "-" : "+"
        let utc = String(format: "UTC%@%02d:%02d", sign, abs(offset) / 3600, abs(offset) % 3600 / 60)
        return "Current date and time: \(format.string(from: date)) (\(zone.identifier), \(utc))."
    }
}
