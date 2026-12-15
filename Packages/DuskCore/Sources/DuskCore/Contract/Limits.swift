/// Size caps shared by the core and the app, so a field and the check behind it agree.
public enum Limits {
    /// A chat note or project instructions, in characters (`String.count`). Checked when a
    /// note is stored; a longer note stored before this rule still loads.
    public static let noteCharacters = 12_000
    /// A terminal command: characters when the user types or runs one in the app, UTF-8
    /// bytes when a model asks for one.
    public static let command = 8_192
}
