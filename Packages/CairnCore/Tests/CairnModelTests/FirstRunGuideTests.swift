import XCTest
@testable import CairnModel

final class FirstRunGuideTests: XCTestCase {
    func testAFreshLibraryWalksFromLibraryReadyThroughFoldersToBothImports() {
        var guide = FirstRunGuide()
        var visited: [FirstRunStep] = []
        while let step = guide.step {
            visited.append(step)
            guide.complete()
        }

        XCTAssertEqual(visited, [.libraryReady, .clippingsFolder, .deepwellFolder, .goodreadsImport, .imdbImport])
        XCTAssertTrue(guide.isFinished)
    }

    func testEveryStepCanBeSkippedAndTheSkippedOnesPointToTheirSettingsSection() {
        var guide = FirstRunGuide()
        while guide.step != nil {
            guide.skip()
        }

        XCTAssertTrue(guide.isFinished)
        XCTAssertEqual(guide.skippedSteps, [.clippingsFolder, .deepwellFolder, .goodreadsImport, .imdbImport])
        XCTAssertEqual(
            guide.skippedSteps.map(\.settingsSection),
            ["Clippings Folder", "Deepwell Library Folder", "Imports & Ignored IDs", "Imports & Ignored IDs"]
        )
        XCTAssertNil(FirstRunStep.libraryReady.settingsSection)
    }

    func testCompletedStepsAreNotListedAsSkipped() {
        var guide = FirstRunGuide()
        guide.complete() // library ready
        guide.complete() // Clippings folder chosen
        guide.skip() // Deepwell skipped
        guide.complete() // Goodreads imported
        guide.skip() // IMDb skipped

        XCTAssertEqual(guide.skippedSteps, [.deepwellFolder, .imdbImport])
    }

    func testAFreshLibraryShowsTheGuide() throws {
        let fresh = try CairnConfigCodec.decode(CairnConfigCodec.encode(.default))
        XCTAssertTrue(FirstRunGuide.shouldShow(for: fresh))
    }

    func testDismissingPartWayFinishesTheGuideAndLeavesTheRestSkipped() {
        var guide = FirstRunGuide()
        guide.complete() // library ready
        guide.dismiss()

        XCTAssertTrue(guide.isFinished)
        XCTAssertEqual(guide.skippedSteps, [.clippingsFolder, .deepwellFolder, .goodreadsImport, .imdbImport])
    }

    func testOnceFinishedOrDismissedTheGuideDoesNotReappearAfterReopeningCairnYAML() throws {
        var finished = FirstRunGuide()
        while finished.step != nil { finished.complete() }
        var dismissed = FirstRunGuide()
        dismissed.dismiss()

        for guide in [finished, dismissed] {
            var config = CairnConfig.default
            guide.record(in: &config)
            let yaml = CairnConfigCodec.encode(config)

            XCTAssertTrue(yaml.contains("first_run_completed: true"), yaml)
            XCTAssertFalse(FirstRunGuide.shouldShow(for: try CairnConfigCodec.decode(yaml)))
        }
    }

    func testQuittingPartWayThroughShowsTheGuideAgainNextLaunch() throws {
        var guide = FirstRunGuide()
        guide.complete()
        guide.skip()

        var config = CairnConfig.default
        guide.record(in: &config)

        XCTAssertTrue(FirstRunGuide.shouldShow(for: try CairnConfigCodec.decode(CairnConfigCodec.encode(config))))
    }
}
