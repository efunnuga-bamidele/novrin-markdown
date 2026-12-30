import Foundation

/// Does something on a thread of its own. Two reasons:
/// `Task.detached` has only as many threads as the Mac has cores, so a few files on a server that does not answer would hold up everything else, also the safety copies;
/// and those threads have a small stack, too small for deeply nested texts.
public func apart<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, any Error>) in
        let t = Thread { c.resume(with: Result { try body() }) }
        t.stackSize = 16 << 20
        t.qualityOfService = .userInitiated
        t.start()
    }
}
public func apart<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { (c: CheckedContinuation<T, Never>) in
        let t = Thread { c.resume(returning: body()) }
        t.stackSize = 16 << 20
        t.qualityOfService = .userInitiated
        t.start()
    }
}
