import XCTest
@testable import AgeSignal

@MainActor
final class FakeService: AgeSignalService {
    var required: Result<Bool, Error> = .success(true)
    var answer: Result<AgeAnswer, Error> = .success(.shared(lower: 18, upper: nil))
    var hangs = false
    var asked = 0

    func isRequired() async throws -> Bool {
        if hangs { try await Task.sleep(nanoseconds: 60_000_000_000) }
        return try required.get()
    }
    func ask() async throws -> AgeAnswer {
        asked += 1
        return try answer.get()
    }
}

struct Boom: Error {}

@MainActor
final class AgeSignalTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private let service = FakeService()
    private var today = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        suite = "age-signal-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// A new launch of the app: a new object over the same storage.
    private func launch(timeout: TimeInterval = 1) -> AgeSignal {
        AgeSignal(service: service, defaults: defaults, checkTimeout: timeout, now: { [unowned self] in today })
    }

    func testBrackets() {
        XCTAssertEqual(AgeBracket(lower: nil, upper: 12), .under13)
        XCTAssertEqual(AgeBracket(lower: 0, upper: 13), .under13)
        XCTAssertEqual(AgeBracket(lower: 13, upper: 15), .from13to15)
        XCTAssertEqual(AgeBracket(lower: 16, upper: 17), .from16to17)
        XCTAssertEqual(AgeBracket(lower: 18, upper: nil), .adult)
        XCTAssertEqual(AgeBracket(lower: nil, upper: 17), .unknown)
        XCTAssertEqual(AgeBracket(lower: nil, upper: nil), .unknown)
    }

    func testNotRequiredAsksAndStoresNothing() async {
        service.required = .success(false)
        let bracket = await launch().resolve()
        XCTAssertEqual(bracket, .unknown)
        XCTAssertEqual(service.asked, 0)
        XCTAssertTrue((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
    }

    func testBecomesRequiredLater() async {
        service.required = .success(false)
        await launch().resolve()
        service.required = .success(true)
        await launch().resolve()
        XCTAssertEqual(service.asked, 1)
    }

    func testOnlyUnder13IsAChild() async {
        service.answer = .success(.shared(lower: nil, upper: 12))
        let child = launch()
        await child.resolve()
        XCTAssertTrue(child.isChild)
        XCTAssertEqual(AgeSignal.storedBracket(in: defaults), .under13)

        defaults.removePersistentDomain(forName: suite)
        service.answer = .success(.shared(lower: 13, upper: 15))
        let teen = launch()
        await teen.resolve()
        XCTAssertFalse(teen.isChild)
    }

    func testUpdatedCopyWithOldDataIsAskedOnce() async {
        defaults.set(true, forKey: "hasLaunchedBefore")
        await launch().resolve()
        await launch().resolve()
        XCTAssertEqual(service.asked, 1)
    }

    func testTwoCallersInOneLaunchAskOnce() async {
        let signal = launch()
        async let a = signal.resolve()
        async let b = signal.resolve()
        _ = await (a, b)
        XCTAssertEqual(service.asked, 1)
    }

    func testDeclinedIsUnknownForAYear() async {
        service.answer = .success(.declined)
        let bracket = await launch().resolve()
        XCTAssertEqual(bracket, .unknown)
        today += 364 * 86_400
        await launch().resolve()
        XCTAssertEqual(service.asked, 1)
    }

    func testYearlyRefreshKeepsTheOldAnswerMeanwhileAndTakesTheNewOne() async throws {
        service.answer = .success(.shared(lower: nil, upper: 12))
        await launch().resolve()
        today += 366 * 86_400
        service.answer = .success(.shared(lower: 13, upper: 15))
        let signal = launch()
        let atLaunch = await signal.resolve()
        XCTAssertEqual(atLaunch, .under13)
        for _ in 0..<100 where signal.isChild { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(signal.bracket, .from13to15)
    }

    func testRefusalAYearLaterDoesNotEraseAChild() async throws {
        service.answer = .success(.shared(lower: nil, upper: 12))
        await launch().resolve()
        today += 366 * 86_400
        service.answer = .success(.declined)
        let signal = launch()
        await signal.resolve()
        for _ in 0..<100 where service.asked < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(service.asked, 2)
        XCTAssertTrue(signal.isChild)
    }

    func testErrorIsRetriedNextLaunchThenWeekly() async {
        service.answer = .failure(Boom())
        await launch().resolve()
        await launch().resolve()
        XCTAssertEqual(service.asked, 2)
        await launch().resolve()
        XCTAssertEqual(service.asked, 2)
        today += 8 * 86_400
        service.answer = .success(.shared(lower: 18, upper: nil))
        let bracket = await launch().resolve()
        XCTAssertEqual(service.asked, 3)
        XCTAssertEqual(bracket, .adult)
    }

    func testAHangingCheckDoesNotHoldTheApp() async {
        service.hangs = true
        let start = Date()
        let bracket = await launch(timeout: 0.2).resolve()
        XCTAssertEqual(bracket, .unknown)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertEqual(service.asked, 0)
    }
}
