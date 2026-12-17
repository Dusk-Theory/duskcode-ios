// A background job's name: what it does in a few words, as the user's list of jobs shows
// it (the original's check_job_name and job_name_from_command, protocol/src/thread/run/job.rs).
import Foundation

public enum JobName {
    /// Most characters a name may have.
    public static let maxCharacters = 60
    /// Most words a name may have.
    public static let maxWords = 8

    /// What the model reads when a background command comes without a name.
    public static let required = "name is required with background=true: say in 2-6 words what the job does"

    /// The name as given, checked: one short line of a few words, its spaces tidied.
    public static func check(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ToolFailure("name is empty: say in 2-6 words what the job does") }
        guard !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0 == "\"" }) else {
            throw ToolFailure("name must be one line without quotes")
        }
        let words = name.split(whereSeparator: \.isWhitespace)
        guard name.unicodeScalars.count <= maxCharacters, words.count <= maxWords else {
            throw ToolFailure("name is too long: at most \(maxWords) words and \(maxCharacters) characters")
        }
        return words.joined(separator: " ")
    }

    /// A name for a job started without one: the first words of its command's first line.
    public static func from(command: String) -> String {
        let line = command.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var name = ""
        for word in line.split(whereSeparator: \.isWhitespace).prefix(maxWords) {
            let cleaned = String(word.unicodeScalars.map { scalar in
                scalar.properties.generalCategory == .control || scalar == "\"" ? " " : Character(scalar)
            }).trimmingCharacters(in: .whitespaces)
            guard !cleaned.isEmpty else { continue }
            if !name.isEmpty { name += " " }
            name += cleaned
            if name.unicodeScalars.count > maxCharacters {
                let kept = String(String.UnicodeScalarView(name.unicodeScalars.prefix(maxCharacters - 3)))
                name = kept.trimmingCharacters(in: .whitespaces) + "..."
                break
            }
        }
        return name.isEmpty ? "Background command" : name
    }
}
