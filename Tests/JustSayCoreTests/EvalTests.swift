import Foundation
import Testing
@testable import JustSayCore

@Suite("Eval set")
struct EvalTests {
    private static var evalSetURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Evals/commands.jsonl")
    }

    private static func cases() throws -> [EvalCase] {
        try Evaluator.load(jsonl: String(contentsOf: evalSetURL, encoding: .utf8))
    }

    @Test("The eval set parses and every id is unique")
    func parses() throws {
        let cases = try Self.cases()
        #expect(cases.count >= 50)
        #expect(Set(cases.map(\.id)).count == cases.count)
    }

    @Test("The fast path never takes a wrong action on the eval set")
    func grammarIsNeverWrong() throws {
        let report = Evaluator.run(try Self.cases(), predict: Evaluator.grammarBaseline)
        #expect(report.wrong.isEmpty, "\(report.summary(title: "Grammar baseline"))")
    }

    @Test("Everything tagged grammar is handled by the fast path")
    func grammarCoverage() throws {
        let cases = try Self.cases().filter { $0.tags?.contains("grammar") == true }
        let report = Evaluator.run(cases, predict: Evaluator.grammarBaseline)
        #expect(report.correct == report.total, "\(report.summary(title: "Grammar-tagged cases"))")
    }

    @Test("The intent check doesn't get in the way of correct planner answers")
    func intentCheckAllowsCorrectAnswers() throws {
        let clicks = try Self.cases().filter { $0.tags?.contains("planner") == true && $0.expect.hasPrefix("click ") }
        #expect(!clicks.isEmpty)
        for testCase in clicks {
            let id = Int(testCase.expect.dropFirst("click ".count))!
            let target = testCase.elements.first { $0.id == id }
            #expect(IntentCheck.isImplied(.click(.number(id)), by: testCase.utterance, target: target),
                    "\(testCase.id) would ask for confirmation")
        }
    }

    @Test("Canonical actions")
    func canonical() {
        #expect(EvalAction.canonical(.click(.label("Send")), resolvedTarget: 7) == "click 7")
        #expect(EvalAction.canonical(.press(KeyChord(modifiers: [.shift, .command], key: "t"))) == "press shift+cmd+t")
        #expect(EvalAction.matches("press shift+cmd+t", "press cmd+shift+t"))
        #expect(!EvalAction.matches("press cmd+t", "press cmd+shift+t"))
        #expect(EvalAction.matches("open Safari", "open safari"))
        #expect(!EvalAction.matches("type Hello", "type hello"))
        #expect(!EvalAction.matches("double-click 3", "click 3"))
    }

    @Test("JSON Lines skips comments and blank lines")
    func loads() throws {
        let cases = try Evaluator.load(jsonl: """
        // a comment

        {"id":"a","utterance":"click 1","screen":["OK"],"expect":"click 1"}
        """)
        #expect(cases.map(\.id) == ["a"])
        #expect(cases[0].elements.first?.label == "OK")
    }
}
