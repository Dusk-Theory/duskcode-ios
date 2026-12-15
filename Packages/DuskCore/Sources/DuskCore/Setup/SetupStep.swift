// The first-run setup: which pages it shows, in what order, and when one has nothing left
// for the user to do. Every page can be skipped and the app works after skipping them all
// (App Review 5.1.1): the built-in shell and Manual approve need no setup, and a chat
// without a provider offers Connect. The facts come from the app (`SetupFacts`); the
// pages draw them.

/// A page of the first-run setup, in the order shown.
public enum SetupStep: String, CaseIterable, Sendable, Identifiable {
    /// Greeting and the language.
    case hello
    /// Connect a model server: Check, then save.
    case provider
    /// The terminal tool and the access mode (Manual approve unless the user agrees to more).
    case access
    /// Ask for notifications about a turn that ends off screen.
    case notifications
    /// Ask for the camera, for photos in the composer. Optional.
    case camera
    /// Whether iOS lets a turn go on in the background. Status only: iOS asks nothing.
    case background
    /// Where commands run: the built-in shell, or a-Shell.
    case environment
    /// Install a-Shell, its Shortcut and bookmark, then a probe. Only when a-Shell is chosen (D24).
    case aShell

    public var id: String { rawValue }

    /// Bumped when a new release adds a page every user should see once.
    public static let version = 1

    /// Offer the setup on launch: it was never finished at this version and nothing is
    /// connected yet. A user who already has a provider is not sent through it again.
    public static func offered(completed: Int, connected: Bool) -> Bool {
        completed < version && !connected
    }

    /// The pages to show for `facts`, in order.
    public static func flow(_ facts: SetupFacts) -> [SetupStep] {
        allCases.filter { step in
            switch step {
            case .camera: facts.hasCamera
            case .aShell: facts.wantsAShell
            default: true
            }
        }
    }

    /// The page after this one for `facts`; nil after the last. A step that left the flow
    /// (a-Shell turned off while on its page) continues with the next one that is in it.
    public func next(_ facts: SetupFacts) -> SetupStep? {
        Self.flow(facts).first { $0.order > order }
    }

    /// The page before this one for `facts`; nil on the first.
    public func previous(_ facts: SetupFacts) -> SetupStep? {
        Self.flow(facts).last { $0.order < order }
    }

    /// Position in `allCases`.
    private var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// Nothing is left for the user to do on this page. Skipping a page does not make it done.
    public func isDone(_ facts: SetupFacts) -> Bool {
        switch self {
        case .hello, .environment: true
        case .provider: facts.connected
        case .access: facts.toolsEnabled
        case .notifications: facts.notifications != .notAsked
        case .camera: facts.camera != .notAsked
        case .background: facts.background == .allowed
        case .aShell: facts.aShell.ready
        }
    }
}
