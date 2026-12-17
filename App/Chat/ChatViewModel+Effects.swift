// What a request touches beside its answer: whether it starts a turn, changes the estimate
// of the draft, or calls for the model's window to be looked up.
import DuskCore

extension ChatViewModel {
    func needsDiscovery(_ request: Request, _ previous: Snapshot?, _ next: Snapshot) -> Bool {
        switch request {
        case .open, .saveProvider, .selectProvider:
            return true
        case let .configure(_, _, key):
            return key != nil || previous?.remote != next.remote || previous?.settings.endpoint != next.settings.endpoint
                || previous?.settings.remoteModel != next.settings.remoteModel
        default:
            return false
        }
    }

    static func startsTurn(_ request: Request) -> Bool {
        switch request {
        case .send, .sendAttached, .sendNow, .resend, .runSchedule, .runDue, .ask: true
        default: false
        }
    }

    func changesEstimate(_ request: Request) -> Bool {
        switch request {
        case .context, .pin, .saveProject, .attach, .forgetProject, .configure, .saveProvider, .selectProvider,
             .forgetProvider: true
        default: false
        }
    }
}
