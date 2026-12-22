// justsay-eval: scores Just Say's command understanding on the eval set (roadmap experiment E1).
//
//   justsay-eval                                   # fast path only, Evals/commands.jsonl
//   justsay-eval --planner apple                   # fast path, then Apple's on-device model
//   justsay-eval --planner http://127.0.0.1:8080   # fast path, then a local llama-server
//   justsay-eval --planner URL --planner-only      # the model on every case
//   justsay-eval path/to/cases.jsonl
//
// Exits with status 1 if anything took a wrong action: deferring is fine, doing the wrong
// thing is not.

import Foundation
import JustSayCore
import JustSayPlanner

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...(index + 1))
    return value
}
@MainActor func flag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("justsay-eval: \(message)\n".utf8))
    exit(2)
}

let plannerURL = option("--planner")
let plannerOnly = flag("--planner-only")
let path = arguments.first ?? "Evals/commands.jsonl"

guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fail("can’t read \(path)") }
let cases: [EvalCase]
do { cases = try Evaluator.load(jsonl: text) } catch { fail("\(path) isn’t valid: \(error)") }

var backend: (any PlannerBackend)?
if plannerURL == "apple" {
    guard #available(macOS 26.0, *), AppleIntelligenceBackend.isAvailable else {
        fail("Apple’s on-device model isn’t available on this Mac. Is Apple Intelligence on?")
    }
    backend = AppleIntelligenceBackend()
} else if let plannerURL {
    guard let url = URL(string: plannerURL) else { fail("\(plannerURL) isn’t a URL") }
    do { backend = try LlamaServerBackend(baseURL: url) } catch { fail(error.localizedDescription) }
}

/// The planner's answer for one case, in canonical form, resolved the way the app would.
/// Also reports whether the app's intent check would have asked before acting.
func plannerAction(_ testCase: EvalCase, backend: any PlannerBackend) async -> (String, Duration?, gated: Bool) {
    do {
        let result = try await PlannerRunner.plan(testCase.utterance, elements: testCase.elements,
                                                  menuItems: testCase.menuItems, appName: nil,
                                                  history: testCase.history ?? [], using: backend)
        switch result.outcome {
        case .none, .done, .invalid:
            return (EvalAction.none, result.latency, false)
        case .command(let command):
            let target = command.target.flatMap { target -> UIElementInfo? in
                if case .match(let element) = ElementMatcher.resolve(target, in: testCase.elements + testCase.menuItems) { return element }
                return nil
            }
            // As in the app: re-proposing a step already taken ends the request. Eval cases
            // don't record each step's screen, so any screen counts as the same.
            if let history = testCase.history,
               TaskSession.alreadyTaken(command, label: target?.label, screen: nil, in: history.map { ($0, 0) }) {
                return (EvalAction.none, result.latency, false)
            }
            if case .window(let action) = command { return ("window \(action.rawValue)", result.latency, false) }
            let gated = testCase.history?.isEmpty == false
                ? !IntentCheck.isAllowedLaterStep(command, by: testCase.utterance, target: target, previous: nil)
                : !IntentCheck.isImplied(command, by: testCase.utterance, target: target)
            if case .openApp(let name) = command, let apps = testCase.apps {
                guard let app = ElementMatcher.bestName(for: name, among: apps) else { return (EvalAction.none, result.latency, false) }
                return (EvalAction.canonical(.openApp(app)), result.latency, gated)
            }
            return (EvalAction.canonical(command), result.latency, gated)
        }
    } catch {
        fail("planner request failed: \(error.localizedDescription)")
    }
}

// Run every case once and keep the answers, so the overall and per-tag numbers agree.
var answers: [String: String] = [:]
var plannerLatencies: [Duration] = []
var gatedIDs: Set<String> = []
let clock = ContinuousClock()
let started = clock.now
for testCase in cases {
    let fast = Evaluator.fastPath(testCase)
    // Later steps of a multi-step request only ever go to the planner.
    var answer = plannerOnly || testCase.history != nil ? EvalAction.none : fast.answer
    if plannerOnly || fast.askPlanner || testCase.history != nil, let backend {
        let (planned, latency, gated) = await plannerAction(testCase, backend: backend)
        answer = planned
        if let latency { plannerLatencies.append(latency) }
        if gated { gatedIDs.insert(testCase.id) }
    }
    answers[testCase.id] = answer
}
let elapsed = clock.now - started
let predict: (EvalCase) -> String = { answers[$0.id] ?? EvalAction.none }

let title = backend.map { "\(plannerOnly ? "Planner only" : "Fast path + planner") (\($0.name))" } ?? "Fast path (grammar)"
let report = Evaluator.run(cases, predict: predict)
print(report.summary(title: "\(title) · \(path)"))

if backend != nil {
    let caught = report.wrong.filter { gatedIDs.contains($0.testCase.id) }.count
    let needless = cases.filter { gatedIDs.contains($0.id) && EvalAction.matches(answers[$0.id] ?? "", $0.expect) }.count
    print("  intent check: would have asked before \(caught) of \(report.wrong.count) wrong actions, and before \(needless) correct ones")
}

print("\n  by tag")
for tag in Set(cases.flatMap { $0.tags ?? [] }).sorted() {
    let tagReport = Evaluator.run(cases.filter { $0.tags?.contains(tag) == true }, predict: predict)
    let padded = tag.padding(toLength: 14, withPad: " ", startingAt: 0)
    print("    \(padded) \(tagReport.correct)/\(tagReport.total) correct, \(tagReport.deferred.count) deferred, \(tagReport.wrong.count) wrong")
}

func milliseconds(_ duration: Duration) -> Double { Double(duration / .microseconds(1)) / 1_000 }
if plannerLatencies.isEmpty {
    print(String(format: "\n  %.3f ms per command", milliseconds(elapsed) / Double(max(cases.count, 1))))
} else {
    let sorted = plannerLatencies.sorted()
    let p50 = sorted[sorted.count / 2], p90 = sorted[min(sorted.count - 1, sorted.count * 9 / 10)]
    print(String(format: "\n  planner: %d calls, p50 %.0f ms, p90 %.0f ms (request to answer)",
                 sorted.count, milliseconds(p50), milliseconds(p90)))
}

exit(report.wrong.isEmpty ? 0 : 1)
