// Progress of the running turn, told to the subscribers of `updates()`.
import Foundation

extension Engine {
    /// Streamed text is announced at most this often; everything else at once.
    private static let textInterval: Duration = .milliseconds(30)

    /// Tell subscribers where the turn stands.
    func announce() {
        guard let turn else { return }
        turn.flush?.cancel()
        self.turn?.flush = nil
        self.turn?.announced = .now
        broadcast(.progress(turn.progress))
    }

    /// The same for streamed text, which arrives in hundreds of small pieces: each update
    /// carries the whole text, so they are spaced out and the last one is always delivered.
    func announceText() {
        guard let turn, turn.flush == nil else { return }
        let wait = Self.textInterval - (ContinuousClock.now - turn.announced)
        guard wait > .zero else { return announce() }
        let serial = turn.serial
        self.turn?.flush = Task { [weak self] in
            guard (try? await Task.sleep(for: wait)) != nil else { return }
            await self?.flush(turn: serial)
        }
    }

    private func flush(turn serial: UInt64) {
        guard turn?.serial == serial else { return }
        turn?.flush = nil
        announce()
    }
}
