// AgeSignal.swift
// https://github.com/vlondon/age-signal, MIT license
//
// Asks the system for the person's age bracket, for laws that make apps ask, such as California's AB 1043.
// Asks ONLY where the system says the request is required for this person. Everywhere else nothing is shown,
// nothing is stored and the app behaves as before.
// The bracket stays on the device: do not send it to a server, an analytics SDK or a purchase SDK.

import Foundation
#if os(iOS)
import UIKit
#if canImport(DeclaredAgeRange)
@preconcurrency import DeclaredAgeRange
#endif
#endif

public nonisolated enum AgeBracket: String, Sendable {
    case under13, from13to15, from16to17, adult, unknown

    /// The system's answer as one of the legal brackets. Anything that does not fit is `unknown`, never a guess.
    public init(lower: Int?, upper: Int?) {
        if let lower, lower >= 18 {
            self = .adult
        } else if let lower, lower >= 16 {
            self = .from16to17
        } else if let lower, lower >= 13 {
            self = .from13to15
        } else if let upper, upper <= 13 {
            self = .under13
        } else {
            self = .unknown
        }
    }
}

public nonisolated enum AgeAnswer: Equatable, Sendable {
    case shared(lower: Int?, upper: Int?)
    case declined
}

/// The system's side, replaceable in tests.
@MainActor
public protocol AgeSignalService {
    /// Does a law require this app to ask this person? False on systems that cannot tell.
    func isRequired() async throws -> Bool
    /// Asks. May show a system sheet, so it waits for a screen first.
    func ask() async throws -> AgeAnswer
}

@MainActor
public final class AgeSignal {
    public static let shared = AgeSignal()

    /// True only for "under 13". For 13 to 17 look at `bracket`; what each one means for your app is your decision.
    public var isChild: Bool { bracket == .under13 }
    /// The last answer stored on this device.
    public var bracket: AgeBracket { Self.storedBracket(in: defaults) }

    /// For code that runs before the first screen or off the main thread.
    public nonisolated static func storedBracket(in defaults: UserDefaults = .standard) -> AgeBracket {
        AgeBracket(rawValue: defaults.string(forKey: Key.bracket) ?? "") ?? .unknown
    }

    private enum Key {
        nonisolated static let bracket = "ageSignal.bracket"
        nonisolated static let askedAt = "ageSignal.askedAt"
        nonisolated static let failures = "ageSignal.failures"
        nonisolated static let failedAt = "ageSignal.failedAt"
    }

    private let service: AgeSignalService
    private let defaults: UserDefaults
    private let now: () -> Date
    private let checkTimeout: TimeInterval
    private var running: Task<AgeBracket, Never>?

    private static let askAgainAfter: TimeInterval = 365 * 86_400
    private static let retryAfterFailures: TimeInterval = 7 * 86_400

    public init(service: AgeSignalService? = nil, defaults: UserDefaults = .standard,
         checkTimeout: TimeInterval = 3, now: @escaping () -> Date = Date.init) {
        self.service = service ?? SystemAgeSignalService()
        self.defaults = defaults
        self.checkTimeout = checkTimeout
        self.now = now
    }

    /// Call at every launch and start third-party analytics only after it returns, and only if `isChild` is false:
    ///
    ///     Task { @MainActor in
    ///         await AgeSignal.shared.resolve()
    ///         if !AgeSignal.shared.isChild { startAnalytics() }
    ///     }
    ///
    /// Returns at once when an answer is stored. The only test for asking is "no stored answer", so a copy that was
    /// installed long ago is asked at its first launch after the update. "Is it required?" is limited by
    /// `checkTimeout`; once it is required, this waits for the person's answer, and so do the analytics.
    @discardableResult
    public func resolve() async -> AgeBracket {
        if let running { return await running.value }
        let task = Task { await self.run() }
        running = task
        return await task.value
    }

    private func run() async -> AgeBracket {
        guard isDue else { return bracket }
        // A stored answer that is a year old still counts: refresh it without holding the app.
        if defaults.object(forKey: Key.askedAt) != nil {
            Task { await self.askIfRequired() }
            return bracket
        }
        await askIfRequired()
        return bracket
    }

    private var isDue: Bool {
        if let asked = defaults.object(forKey: Key.askedAt) as? Date,
           now().timeIntervalSince(asked) < Self.askAgainAfter { return false }
        // The first failure is retried at the next launch, later ones once a week.
        if defaults.integer(forKey: Key.failures) >= 2, let failed = defaults.object(forKey: Key.failedAt) as? Date,
           now().timeIntervalSince(failed) < Self.retryAfterFailures { return false }
        return true
    }

    private func askIfRequired() async {
        do {
            guard try await requiredInTime() else { return }
            switch try await service.ask() {
            case let .shared(lower, upper): store(AgeBracket(lower: lower, upper: upper))
            // A refusal does not erase an age the device already knows.
            case .declined: store(bracket)
            }
        } catch {
            defaults.set(defaults.integer(forKey: Key.failures) + 1, forKey: Key.failures)
            defaults.set(now(), forKey: Key.failedAt)
        }
    }

    private func store(_ bracket: AgeBracket) {
        defaults.set(bracket.rawValue, forKey: Key.bracket)
        defaults.set(now(), forKey: Key.askedAt)
        defaults.removeObject(forKey: Key.failures)
        defaults.removeObject(forKey: Key.failedAt)
    }

    private struct TimedOut: Error {}

    /// The first of: the system's answer, the timeout. Does not wait for a check that ignores cancellation.
    private func requiredInTime() async throws -> Bool {
        let service = self.service
        let timeout = checkTimeout
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            Task { @MainActor in
                do { once.finish(.success(try await service.isRequired())) } catch { once.finish(.failure(error)) }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                once.finish(.failure(TimedOut()))
            }
        }
    }

    @MainActor
    private final class Once {
        private var continuation: CheckedContinuation<Bool, Error>?
        init(_ continuation: CheckedContinuation<Bool, Error>) { self.continuation = continuation }
        func finish(_ result: Result<Bool, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}

@MainActor
struct SystemAgeSignalService: AgeSignalService {
    nonisolated init() {}

    #if DEBUG
    /// Debug builds only: AGE_SIGNAL=under13|from13to15|from16to17|adult|declined plays the system's answer.
    private var fake: String? { ProcessInfo.processInfo.environment["AGE_SIGNAL"] }
    #endif

    func isRequired() async throws -> Bool {
        #if DEBUG
        if fake != nil { return true }
        #endif
        #if os(iOS) && canImport(DeclaredAgeRange)
        if #available(iOS 26.4, *) {
            return try await Self.requiredBySystem()
        }
        #endif
        return false
    }

    func ask() async throws -> AgeAnswer {
        #if DEBUG
        switch fake {
        case "under13": return .shared(lower: nil, upper: 12)
        case "from13to15": return .shared(lower: 13, upper: 15)
        case "from16to17": return .shared(lower: 16, upper: 17)
        case "adult": return .shared(lower: 18, upper: nil)
        case "declined": return .declined
        default: break
        }
        #endif
        #if os(iOS) && canImport(DeclaredAgeRange)
        if #available(iOS 26.4, *) {
            return try await Self.askSystem(in: Self.visibleController())
        }
        #endif
        return .declined
    }

    #if os(iOS) && canImport(DeclaredAgeRange)
    @available(iOS 26.4, *)
    private nonisolated static func requiredBySystem() async throws -> Bool {
        try await AgeRangeService.shared.requiredRegulatoryFeatures.contains(.declaredAgeRangeRequired)
    }

    @available(iOS 26.4, *)
    private nonisolated static func askSystem(in screen: UIViewController) async throws -> AgeAnswer {
        switch try await AgeRangeService.shared.requestAgeRange(ageGates: 13, 16, 18, in: screen) {
        case let .sharing(range): return .shared(lower: range.lowerBound, upper: range.upperBound)
        case .declinedSharing: return .declined
        @unknown default: return .declined
        }
    }
    #endif

    #if os(iOS)
    /// The front-most screen, waiting until the app is active: a background launch must not ask.
    private static func visibleController() async throws -> UIViewController {
        while true {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            if let window = scene?.windows.first(where: \.isKeyWindow), var top = window.rootViewController {
                while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
                return top
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }
    #endif
}
