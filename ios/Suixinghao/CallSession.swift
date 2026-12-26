import Foundation

/// One system call at a time; UUID guards all asynchronous work after cancellation.
struct CallSession {
    struct Call {
        let uuid: UUID
        var remoteID: String?
        let number: String?
        var waitingForAudio = false
        var mediaStarted = false
        var connectedReported = false
        var isOutgoing: Bool { number != nil }
    }
    private(set) var call: Call?

    mutating func outgoing(number: String) -> UUID? {
        guard call == nil else { return nil }
        let uuid = UUID()
        call = Call(uuid: uuid, remoteID: nil, number: number)
        return uuid
    }
    mutating func incoming(id: String) -> UUID? {
        if let call { return call.remoteID == id ? call.uuid : nil }
        let uuid = UUID()
        call = Call(uuid: uuid, remoteID: id, number: nil)
        return uuid
    }
    func contains(_ uuid: UUID) -> Bool { call?.uuid == uuid }
    mutating func waitForAudio(_ uuid: UUID) -> Bool {
        guard contains(uuid), call?.mediaStarted == false, call?.waitingForAudio == false else { return false }
        call?.waitingForAudio = true
        return true
    }
    mutating func takeAudioWork() -> Call? {
        guard call?.waitingForAudio == true else { return nil }
        call?.waitingForAudio = false
        call?.mediaStarted = true
        return call
    }
    mutating func bind(_ id: String, to uuid: UUID) -> Bool {
        guard contains(uuid) else { return false }
        call?.remoteID = id
        return true
    }
    mutating func connected(_ id: String) -> UUID? {
        guard call?.isOutgoing == true, call?.remoteID == id,
              call?.connectedReported == false else { return nil }
        call?.connectedReported = true
        return call?.uuid
    }
    @discardableResult mutating func clear(_ uuid: UUID) -> Call? {
        guard contains(uuid) else { return nil }
        defer { call = nil }
        return call
    }
}

/// What the phone service says about a pushed call. Getting no answer from the
/// service is `unknown`; only the service itself can say that the call ended.
enum IncomingLookup: Equatable {
    case present(caller: String?) // nil: the caller hides the number
    case ended
    case unknown
}

extension CallStatus {
    func incoming(_ id: String) -> IncomingLookup {
        guard available else { return .unknown } // The module is silent; state and call_id may be stale.
        guard state != "idle", call_id == id else { return .ended }
        return .present(caller: caller.flatMap { $0.isEmpty ? nil : $0 })
    }
}

/// Keeps asking while the call rings instead of giving up on the first failure.
@MainActor
enum IncomingIdentification {
    enum Result: Equatable { case caller(String?), ended, unreachable, cancelled }

    static func run(limit: TimeInterval, interval: UInt64 = 1_000_000_000,
                    isCurrent: () -> Bool, lookup: () async -> IncomingLookup) async -> Result {
        let deadline = Date().addingTimeInterval(limit)
        while isCurrent() {
            let answer = await lookup()
            guard isCurrent() else { return .cancelled }
            switch answer {
            case .present(let caller): return .caller(caller)
            case .ended: return .ended
            case .unknown: break
            }
            if Date() >= deadline { return .unreachable }
            do { try await Task.sleep(nanoseconds: interval) } catch { return .cancelled }
        }
        return .cancelled
    }
}
