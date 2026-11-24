import XCTest
import CairnModel
@testable import CairnMetadata

final class OpenGraphParserTests: XCTestCase {
    func testExtractsOpenGraphTitleImageDescriptionSiteNameAndDecodesEntities() {
        let html = """
        <!doctype html>
        <html>
          <head>
            <meta charset="utf-8">
            <title>Fallback Page Title</title>
            <meta property="og:title" content="Algorithms &amp; Data Structures &#39;Part 1&#39;" />
            <meta content="/assets/course-cover.png" property="og:image">
            <meta property='og:description' content="Learn &quot;core&quot; algorithms step by step.">
            <meta property="og:site_name" content="Coursera" />
          </head>
          <body><h1>Hello</h1></body>
        </html>
        """
        let baseURL = URL(string: "https://example.com/learn/algorithms")!

        let parsed = OpenGraphParser.parse(html: html, baseURL: baseURL)

        XCTAssertEqual(parsed.title, "Algorithms & Data Structures 'Part 1'")
        XCTAssertEqual(parsed.imageURL, URL(string: "https://example.com/assets/course-cover.png"))
        XCTAssertEqual(parsed.description, "Learn \"core\" algorithms step by step.")
        XCTAssertEqual(parsed.siteName, "Coursera")
    }

    func testFallsBackToHTMLTitleAndNumericEntitiesWhenOGTitleMissing() {
        let html = """
        <html>
          <head>
            <meta property="og:title" content="   " />
            <meta property="og:image:secure_url" content="https://cdn.example.com/course.jpg" />
            <meta name="description" content="Hands-on systems course." />
            <title>
              Crafting   Interpreters &#8212;
              Complete&#x20;Course
            </title>
          </head>
        </html>
        """

        let parsed = OpenGraphParser.parse(html: html)

        XCTAssertEqual(parsed.title, "Crafting Interpreters — Complete Course")
        XCTAssertEqual(parsed.imageURL, URL(string: "https://cdn.example.com/course.jpg"))
        XCTAssertEqual(parsed.description, "Hands-on systems course.")
        XCTAssertNil(parsed.siteName)
    }

    func testCourseCreationFromOpenGraphPayloadWithHandEnteredLessonCount() {
        let courseURL = URL(string: "https://cs50.harvard.edu/x/")!
        let coverURL = URL(string: "https://cs50.harvard.edu/x/og.png")!
        let og = OpenGraphMetadata(
            title: "CS50x",
            imageURL: coverURL,
            description: "Introduction to Computer Science"
        )

        let candidateWithLessons = og.makeCourseCandidate(
            url: courseURL,
            titleOverride: "  CS50x 2026  ",
            lessonsCount: 12
        )
        XCTAssertNotNil(candidateWithLessons)
        let itemWithLessons = candidateWithLessons!.makeItem(
            added: CalendarDate(year: 2026, month: 11, day: 24),
            queued: true
        )
        XCTAssertEqual(itemWithLessons.type, .course)
        XCTAssertEqual(itemWithLessons.title, "CS50x 2026")
        XCTAssertEqual(itemWithLessons.link, courseURL)
        XCTAssertEqual(itemWithLessons.ids, ["cover_url": coverURL.absoluteString])
        XCTAssertEqual(itemWithLessons.length, ItemLength(value: 12, unit: .lessons))
        XCTAssertNil(itemWithLessons.refreshed)
        XCTAssertTrue(itemWithLessons.queued)

        let candidateNoLessons = og.makeCourseCandidate(url: courseURL)
        let itemNoLessons = candidateNoLessons!.makeItem(added: CalendarDate(year: 2026, month: 11, day: 24))
        XCTAssertEqual(itemNoLessons.title, "CS50x")
        XCTAssertNil(itemNoLessons.length)
        XCTAssertEqual(itemNoLessons.ids, ["cover_url": coverURL.absoluteString])
    }
}
