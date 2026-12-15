// Per-language tables for the syntax lexer: keywords, comment markers, quotes and aliases.
import Foundation

/// A set of ASCII bytes with O(1) membership, built from a string of characters.
struct ByteSet: Sendable, ExpressibleByStringLiteral {
    private let table: [Bool]

    init(_ characters: String) {
        var table = [Bool](repeating: false, count: 256)
        for byte in characters.utf8 { table[Int(byte)] = true }
        self.table = table
    }

    init(stringLiteral value: String) { self.init(value) }

    subscript(byte: UInt8) -> Bool { table[Int(byte)] }
}

/// Everything the shared lexer needs to know about one language. The flags switch on the few
/// language quirks that matter for colouring; everything else is table data.
struct LanguageSpec: Sendable {
    enum Mode: Sendable { case code, diff }

    var mode = Mode.code
    var keywords: Set<String> = []
    var types: Set<String> = []
    var lineComments: [String] = []
    var blockComments = false
    var quotes: ByteSet = "\"'"
    /// Quotes whose strings may continue past a line break.
    var multilineQuotes: ByteSet = ""
    /// Quotes inside which a backslash is an ordinary byte.
    var rawQuotes: ByteSet = ""
    /// Quotes that also have a `"""` form running to the closing triple.
    var tripleQuotes: ByteSet = ""
    var operators: ByteSet = "+-*/%=<>!&|^~?:"
    var identStartExtra: ByteSet = ""
    var identExtra: ByteSet = ""
    /// Capitalised identifiers are type names.
    var capitalizedTypes = false
    /// Capitalised identifiers followed by `(` are method calls, not constructors.
    var pascalCalls = false
    var caseInsensitive = false
    /// An identifier followed by `(` is a function.
    var calls = true
    /// Rust-style `name!(…)` macro calls.
    var macros = false
    var negativeNumbers = false
    /// `#` starts a comment only after whitespace or a separator.
    var hashNeedsBoundary = false
    /// An apostrophe right after a letter or digit is prose, not a string.
    var strictApostrophe = false
    var shellVars = false
    var rustLifetimes = false
    var preprocessor = false
    var yamlKeys = false
}

struct LanguageDefinition: Sendable {
    let id: String
    let aliases: [String]
    let spec: LanguageSpec
}

enum SyntaxLanguages {
    /// Canonical ids in a stable order.
    static var ids: [String] { all.map(\.id) }

    /// The spec for a canonical id; `nil` (unknown language) gets the generic lexer.
    static func spec(forID id: String?) -> LanguageSpec {
        guard let id, let def = byID[id] else { return generic }
        return def.spec
    }

    /// Canonical id for an id or alias, already lowercased.
    static func canonicalID(forAlias alias: String) -> String? { byAlias[alias] }

    /// Line prefixes that make a whole diff line a header or hunk marker.
    static let diffHeaderPrefixes: [String] = [
        "+++ ", "--- ", "@@", "diff ", "index ", "new file mode", "deleted file mode",
        "old mode", "new mode", "rename ", "copy ", "similarity index",
    ]

    // MARK: Lookup tables

    private static let byID: [String: LanguageDefinition] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static let byAlias: [String: String] = {
        var table: [String: String] = [:]
        for def in all {
            table[def.id] = def.id
            for alias in def.aliases { table[alias] = def.id }
        }
        return table
    }()

    private static func words(_ list: String) -> Set<String> {
        Set(list.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    }

    private static func make(
        _ keywords: String, _ types: String = "", tweak: (inout LanguageSpec) -> Void = { _ in }
    ) -> LanguageSpec {
        var spec = LanguageSpec()
        spec.keywords = words(keywords)
        spec.types = words(types)
        tweak(&spec)
        return spec
    }

    private static func cLike(_ spec: inout LanguageSpec) {
        spec.lineComments = ["//"]
        spec.blockComments = true
        spec.capitalizedTypes = true
    }

    private static let generic: LanguageSpec = make("") {
        $0.lineComments = ["//", "#"]
        $0.blockComments = true
        $0.quotes = "\"'`"
        $0.multilineQuotes = "`"
        $0.operators = ""
        $0.calls = false
        $0.hashNeedsBoundary = true
        $0.strictApostrophe = true
    }

    private static let cKeywords = """
        auto break case char const continue default do double else enum extern float for goto if \
        inline int long register restrict return short signed sizeof static struct switch typedef \
        union unsigned void volatile while NULL true false _Bool
        """
    private static let cTypes = """
        size_t ssize_t ptrdiff_t intptr_t uintptr_t wchar_t bool FILE int8_t int16_t int32_t int64_t \
        uint8_t uint16_t uint32_t uint64_t
        """
    private static let jsKeywords = """
        async await break case catch class const continue debugger default delete do else export \
        extends false finally for from function if import in instanceof let new null of return \
        static super switch this throw true try typeof undefined var void while with yield get set
        """

    private static func jsLike(_ spec: inout LanguageSpec) {
        cLike(&spec)
        spec.quotes = "\"'`"
        spec.multilineQuotes = "`"
        spec.identStartExtra = "$"
    }

    // MARK: Definitions

    static let all: [LanguageDefinition] = [
        LanguageDefinition(id: "swift", aliases: [], spec: make("""
            associatedtype class deinit enum extension fileprivate func import init inout internal let \
            open operator private precedencegroup protocol public rethrows static struct subscript \
            typealias var break case catch continue default defer do else fallthrough for guard if in \
            repeat return throw switch where while as await async any some is nil super self Self \
            throws try true false actor nonisolated mutating override final lazy weak unowned \
            convenience required indirect get set willSet didSet macro
            """) {
            cLike(&$0)
            $0.quotes = "\""
            $0.tripleQuotes = "\""
            $0.preprocessor = true
        }),
        LanguageDefinition(id: "kotlin", aliases: ["kt", "kts"], spec: make("""
            as break class continue do else for fun if in interface is null object package return super \
            this throw true false try typealias typeof val var when while by catch constructor delegate \
            dynamic field file finally get import init param property receiver set setparam value where \
            abstract actual annotation companion const crossinline data enum expect external final \
            infix inline inner internal lateinit noinline open operator out override private protected \
            public reified sealed suspend tailrec vararg
            """) {
            cLike(&$0)
            $0.tripleQuotes = "\""
        }),
        LanguageDefinition(id: "rust", aliases: ["rs"], spec: make("""
            as async await break const continue crate dyn else enum extern false fn for if impl in let \
            loop match mod move mut pub ref return self Self static struct super trait true type unsafe \
            use where while union macro_rules
            """, "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str") {
            cLike(&$0)
            $0.rustLifetimes = true
            $0.macros = true
        }),
        LanguageDefinition(id: "python", aliases: ["py"], spec: make("""
            and as assert async await break class continue def del elif else except finally for from \
            global if import in is lambda nonlocal not or pass raise return try while with yield match \
            case True False None
            """, "int float str bool list dict set tuple bytes object type complex frozenset bytearray") {
            $0.lineComments = ["#"]
            $0.tripleQuotes = "\"'"
        }),
        LanguageDefinition(id: "javascript", aliases: ["js", "jsx", "mjs", "cjs"],
                           spec: make(jsKeywords) { jsLike(&$0) }),
        LanguageDefinition(id: "typescript", aliases: ["ts", "tsx"], spec: make(jsKeywords + """
             interface type enum implements namespace abstract declare readonly private public \
            protected as is keyof infer satisfies override module unknown never
            """, "string number boolean any void never unknown object symbol bigint") { jsLike(&$0) }),
        LanguageDefinition(id: "go", aliases: ["golang"], spec: make("""
            break case chan const continue default defer else fallthrough for func go goto if import \
            interface map package range return select struct switch type var true false nil iota
            """, """
            int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 \
            complex64 complex128 string bool byte rune error any
            """) {
            cLike(&$0)
            $0.quotes = "\"'`"
            $0.multilineQuotes = "`"
            $0.rawQuotes = "`"
            $0.pascalCalls = true
        }),
        LanguageDefinition(id: "java", aliases: [], spec: make("""
            abstract assert boolean break byte case catch char class const continue default do double \
            else enum extends final finally float for goto if implements import instanceof int \
            interface long native new package private protected public return short static strictfp \
            super switch synchronized this throw throws transient try void volatile while true false \
            null var record sealed permits yield
            """) {
            cLike(&$0)
            $0.tripleQuotes = "\""
        }),
        LanguageDefinition(id: "c", aliases: ["h"], spec: make(cKeywords, cTypes) {
            cLike(&$0)
            $0.preprocessor = true
        }),
        LanguageDefinition(id: "cpp", aliases: [
            "c++", "cc", "cxx", "hpp", "objc", "objective-c", "m", "mm",
        ], spec: make(cKeywords + """
             alignas alignof and asm catch class concept constexpr consteval constinit const_cast \
            decltype delete dynamic_cast explicit export friend mutable namespace new noexcept not \
            nullptr operator or private protected public reinterpret_cast requires static_assert \
            static_cast template this thread_local throw try typeid typename using virtual override \
            final self super nil YES NO
            """, cTypes + " string vector map set array optional variant unique_ptr shared_ptr id SEL") {
            cLike(&$0)
            $0.preprocessor = true
        }),
        LanguageDefinition(id: "csharp", aliases: ["cs", "c#"], spec: make("""
            abstract as base bool break byte case catch char checked class const continue decimal \
            default delegate do double else enum event explicit extern false finally fixed float for \
            foreach goto if implicit in int interface internal is lock long namespace new null object \
            operator out override params private protected public readonly ref return sbyte sealed \
            short sizeof stackalloc static string struct switch this throw true try typeof uint ulong \
            unchecked unsafe ushort using virtual void volatile while var async await record init get \
            set value yield when where partial
            """) {
            cLike(&$0)
            $0.pascalCalls = true
            $0.tripleQuotes = "\""
            $0.preprocessor = true
        }),
        LanguageDefinition(id: "ruby", aliases: ["rb"], spec: make("""
            alias and begin break case class def do else elsif end ensure false for if in module next \
            nil not or redo rescue retry return self super then true undef unless until when while yield
            """) {
            $0.lineComments = ["#"]
            $0.quotes = "\"'`"
            $0.capitalizedTypes = true
        }),
        LanguageDefinition(id: "shell", aliases: ["sh", "bash", "zsh", "console", "fish"], spec: make("""
            if then else elif fi for while until do done case esac function in export local return \
            select readonly declare unset shift break continue exit
            """) {
            $0.lineComments = ["#"]
            $0.hashNeedsBoundary = true
            $0.rawQuotes = "'"
            $0.operators = "|&<>=!"
            $0.identExtra = "-."
            $0.shellVars = true
        }),
        LanguageDefinition(id: "json", aliases: ["jsonc"], spec: make("true false null") {
            $0.lineComments = ["//"]
            $0.blockComments = true
            $0.quotes = "\""
            $0.operators = ""
            $0.calls = false
            $0.negativeNumbers = true
        }),
        LanguageDefinition(id: "yaml", aliases: ["yml"], spec: make("true false null yes no") {
            $0.lineComments = ["#"]
            $0.hashNeedsBoundary = true
            $0.operators = ""
            $0.calls = false
            $0.caseInsensitive = true
            $0.identExtra = "-."
            $0.strictApostrophe = true
            $0.yamlKeys = true
        }),
        LanguageDefinition(id: "sql", aliases: [], spec: make("""
            select from where insert into values update set delete create table alter drop index view \
            join inner left right outer full cross on as and or not null is in between like order by \
            group having limit offset union all distinct case when then else end primary key foreign \
            references default unique check constraint exists asc desc with begin commit rollback \
            transaction grant revoke truncate returning true false using cascade
            """, """
            int integer bigint smallint tinyint serial varchar char text boolean bool date time \
            timestamp datetime decimal numeric float double real json jsonb uuid blob
            """) {
            $0.lineComments = ["--"]
            $0.blockComments = true
            $0.quotes = "\"'`"
            $0.caseInsensitive = true
        }),
        LanguageDefinition(id: "diff", aliases: ["patch"], spec: make("") { $0.mode = .diff }),
    ]
}
