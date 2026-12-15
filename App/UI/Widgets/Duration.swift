/// "12.3 s" under a minute, "2 min 05 s" above (strings `seconds` and `minutes`).
func duration(_ ms: Int64) -> String {
    ms < 60000 ? uiString("seconds", table: .chat, Int(ms / 1000), Int(ms / 100 % 10)) : uiString("minutes", table: .chat, Int(ms / 60000), Int(ms / 1000 % 60))
}
