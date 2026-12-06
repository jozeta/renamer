import XCTest
@testable import DuplicateEngine
@testable import Renamer

final class SearchProgressTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func hashing(_ stage: HashProgress.Stage, _ done: Int, of total: Int) -> HashProgress {
        HashProgress(stage: stage, done: done, total: total, bytes: 0)
    }

    func testTheStagesFollowTheOptions() {
        var options = DuplicateScanOptions()
        XCTAssertEqual(SearchProgress(options: options).stages, [.collecting, .hashing, .images, .names, .grouping])
        options.findSimilarImages = false
        options.findSimilarNames = false
        XCTAssertEqual(SearchProgress(options: options).stages, [.collecting, .hashing, .grouping])
    }

    func testOneBarAcrossAllStages() {
        var progress = SearchProgress(options: DuplicateScanOptions())
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertEqual(progress.label, "1 of 5: Collecting files")
        progress.collected(1_200)
        XCTAssertEqual(progress.detail, "1,200 files found")

        progress.stage(.hashing)
        XCTAssertEqual(progress.fraction, 0.05, accuracy: 0.001)
        XCTAssertEqual(progress.label, "2 of 5: Comparing contents")
        progress.update(hashing(.partial, 50, of: 100))
        XCTAssertEqual(progress.fraction, 0.05 + 0.6 * 0.3 * 0.5, accuracy: 0.001)
        progress.update(hashing(.full, 10, of: 10))
        XCTAssertEqual(progress.fraction, 0.65, accuracy: 0.001)
        XCTAssertEqual(progress.detail, "Full check: 10 of 10 files")

        progress.stage(.comparingImages)
        progress.update(hashing(.images, 1, of: 2))
        XCTAssertEqual(progress.fraction, 0.75, accuracy: 0.001)
        progress.stage(.comparingNames)
        progress.stage(.grouping)
        XCTAssertEqual(progress.fraction, 0.95, accuracy: 0.001)
        XCTAssertEqual(progress.label, "5 of 5: Grouping")
    }

    func testWeightsAreSpreadOverTheStagesThatRun() {
        var options = DuplicateScanOptions()
        options.findSimilarImages = false
        options.findSimilarNames = false
        var progress = SearchProgress(options: options)
        progress.stage(.grouping)
        XCTAssertEqual(progress.fraction, (0.05 + 0.6) / 0.7, accuracy: 0.001)
        XCTAssertEqual(progress.label, "3 of 3: Grouping")
    }

    func testTheBarNeverGoesBack() {
        var progress = SearchProgress(options: DuplicateScanOptions())
        progress.stage(.hashing)
        progress.update(hashing(.full, 9, of: 10))
        let before = progress.fraction
        progress.update(hashing(.partial, 1, of: 10)) // a late event from the quick check
        XCTAssertEqual(progress.fraction, before)
        progress.update(hashing(.full, 12, of: 10))
        XCTAssertLessThanOrEqual(progress.fraction, 1)
    }

    /// Listing folders has no count to go by, so the estimate starts from the first measured stage.
    func testTimeLeftIgnoresTheTimeSpentListing() {
        var progress = SearchProgress(options: DuplicateScanOptions())
        progress.stage(.hashing, now: start.addingTimeInterval(60))
        progress.update(hashing(.partial, 50, of: 100))
        // 9 % more in 10 s, 86 % to go: about 95 s.
        XCTAssertEqual(progress.timeLeft(now: start.addingTimeInterval(70)), "About 2 minutes left")
    }

    func testTimeLeftOnceItCanBeEstimated() {
        var progress = SearchProgress(options: DuplicateScanOptions())
        progress.stage(.hashing, now: start)
        progress.update(hashing(.partial, 1, of: 100))
        XCTAssertNil(progress.timeLeft(now: start.addingTimeInterval(1)), "too early to tell")
        progress.update(hashing(.full, 30, of: 100))
        // 31 % more in the 60 s since contents started, 64 % to go: about 126 s.
        XCTAssertEqual(progress.timeLeft(now: start.addingTimeInterval(60)), "About 2 minutes left")
        XCTAssertEqual(SearchProgress.describe(seconds: 20), "Less than a minute left")
        XCTAssertEqual(SearchProgress.describe(seconds: 7_300), "About 2 hours left")
    }
}
