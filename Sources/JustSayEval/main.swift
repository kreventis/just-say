// justsay-eval: scores a predictor against the command eval set (roadmap experiment E1).
//
//   justsay-eval                       # grammar baseline on Evals/commands.jsonl
//   justsay-eval path/to/cases.jsonl
//
// Exits with status 1 if the predictor took any wrong action: deferring to the planner is
// fine, doing the wrong thing is not. Planner backends will plug in here in Phase 2.

import Foundation
import JustSayCore

let path = CommandLine.arguments.dropFirst().first ?? "Evals/commands.jsonl"
guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
    FileHandle.standardError.write(Data("justsay-eval: can’t read \(path)\n".utf8))
    exit(2)
}

let cases: [EvalCase]
do {
    cases = try Evaluator.load(jsonl: text)
} catch {
    FileHandle.standardError.write(Data("justsay-eval: \(path) isn’t valid: \(error)\n".utf8))
    exit(2)
}

let clock = ContinuousClock()
var report = EvalReport()
let elapsed = clock.measure {
    report = Evaluator.run(cases, predict: Evaluator.grammarBaseline)
}
print(report.summary(title: "Grammar baseline · \(path)"))

let tags = Set(cases.flatMap { $0.tags ?? [] }).sorted()
print("\n  by tag")
for tag in tags {
    let subset = cases.filter { $0.tags?.contains(tag) == true }
    let tagReport = Evaluator.run(subset, predict: Evaluator.grammarBaseline)
    let padded = tag.padding(toLength: 14, withPad: " ", startingAt: 0)
    print("    \(padded) \(tagReport.correct)/\(tagReport.total) correct, \(tagReport.deferred.count) deferred, \(tagReport.wrong.count) wrong")
}
let microseconds = Double(elapsed / .nanoseconds(1)) / 1_000 / Double(max(cases.count, 1))
print(String(format: "\n  %.0f µs per command, grammar and matching only", microseconds))

exit(report.wrong.isEmpty ? 0 : 1)
