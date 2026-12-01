import XCTest
@testable import DashCardsCore

/// The modules and content packs in the repo must open in the app.
final class ContentTests: XCTestCase {
    private var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testRepoModulesOpen() throws {
        var files = [URL]()
        for dir in ["modules/official", "modules/community", "content/logic-chapter-4"] {
            let url = repo.appendingPathComponent(dir)
            for f in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" { files.append(f) }
        }
        XCTAssertGreaterThanOrEqual(files.count, 5)
        for f in files {
            let m = try DashModule.decode(Data(contentsOf: f))
            for q in m.parsedQuizzes() { XCTAssertTrue(q.problems.isEmpty, "\(f.lastPathComponent) \(q.name): \(q.problems)") }
            var lib = Library.sample()
            let added = lib.addModule(m, to: lib.courses[0].id)
            XCTAssertEqual(added.count, m.quizzes.count + (m.tests?.count ?? 0), f.lastPathComponent)
            for t in m.tests ?? [] {
                for item in t.items where item.kind.isBubbled { XCTAssertNotNil(item.correct, "\(t.name): \(item.prompt)") }
            }
        }
    }
}
