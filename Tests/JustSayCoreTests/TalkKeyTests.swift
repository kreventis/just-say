import Testing
@testable import JustSayCore

@Suite("Talk key")
struct TalkKeyTests {

    @Test("A tap throws the audio away and opens the command bar")
    func tap() {
        var key = TalkKey()
        #expect(key.handle(.keyDown(canCapture: true)) == [.startCapture(generation: 1)])
        #expect(key.handle(.keyUp(heldFor: .milliseconds(120))) == [.cancelCapture, .openCommandBar])
        #expect(key.phase == .idle)
        #expect(!key.isCapturing)
        // The arm timer firing late does nothing.
        #expect(key.handle(.armFired(generation: 1)) == [])
    }

    @Test("A hold listens, finishes on key-up and delivers once")
    func hold() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        #expect(key.handle(.armFired(generation: 1)) == [.showListening])
        #expect(key.phase == .listening)
        #expect(key.handle(.keyUp(heldFor: .seconds(2))) == [.finishCapture(generation: 1)])
        #expect(key.phase == .transcribing)
        #expect(key.handle(.result(generation: 1)) == [.hideListening, .deliver(generation: 1)])
        #expect(key.phase == .idle)
        #expect(key.handle(.result(generation: 1)) == [])
    }

    @Test("Key-up just past the threshold, before the timer, still counts as a hold")
    func holdBeatsTimer() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        #expect(key.handle(.keyUp(heldFor: .milliseconds(320))) == [.showListening, .finishCapture(generation: 1)])
        #expect(key.handle(.armFired(generation: 1)) == [])
    }

    @Test("Listening stops by itself if key-up never arrives")
    func maxDuration() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        _ = key.handle(.armFired(generation: 1))
        #expect(key.handle(.maxDurationReached(generation: 1)) == [.finishCapture(generation: 1)])
        #expect(!key.isCapturing)
        // The late key-up is ignored rather than finishing twice.
        #expect(key.handle(.keyUp(heldFor: .seconds(40))) == [])
    }

    @Test("A cap timer from an earlier press is ignored")
    func staleCap() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        _ = key.handle(.keyUp(heldFor: .milliseconds(50)))
        _ = key.handle(.keyDown(canCapture: true))
        _ = key.handle(.armFired(generation: 2))
        #expect(key.handle(.maxDurationReached(generation: 1)) == [])
        #expect(key.phase == .listening)
    }

    @Test("Panic while transcribing drops that result, and the next press works")
    func panicThenPressAgain() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        _ = key.handle(.armFired(generation: 1))
        _ = key.handle(.keyUp(heldFor: .seconds(1)))
        #expect(key.handle(.cancel) == [.hideListening])
        #expect(key.phase == .idle)

        #expect(key.handle(.keyDown(canCapture: true)) == [.startCapture(generation: 3)])
        // The cancelled press's result arrives late: it must not touch the new press.
        #expect(key.handle(.result(generation: 1)) == [])
        #expect(key.phase == .arming)
        #expect(key.isCapturing)
        #expect(key.handle(.keyUp(heldFor: .milliseconds(90))) == [.cancelCapture, .openCommandBar])
    }

    @Test("Panic while listening silences the microphone")
    func panicWhileListening() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        _ = key.handle(.armFired(generation: 1))
        #expect(key.handle(.cancel) == [.cancelCapture, .hideListening])
        #expect(key.handle(.keyUp(heldFor: .seconds(1))) == [])
    }

    @Test("Holding without permission explains instead of listening")
    func noCapture() {
        var key = TalkKey()
        #expect(key.handle(.keyDown(canCapture: false)) == [])
        #expect(key.handle(.armFired(generation: 1)) == [.explainNoCapture])
        #expect(key.handle(.keyUp(heldFor: .seconds(1))) == [])
        // Tapping still opens the command bar.
        _ = key.handle(.keyDown(canCapture: false))
        #expect(key.handle(.keyUp(heldFor: .milliseconds(100))) == [.openCommandBar])
    }

    @Test("A microphone that fails to start is explained on hold")
    func captureFailed() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        _ = key.handle(.captureFailed(generation: 1))
        #expect(key.handle(.armFired(generation: 1)) == [.explainNoCapture])
    }

    @Test("Presses during transcription are ignored")
    func busy() {
        var key = TalkKey()
        _ = key.handle(.keyDown(canCapture: true))
        _ = key.handle(.armFired(generation: 1))
        _ = key.handle(.keyUp(heldFor: .seconds(1)))
        #expect(key.handle(.keyDown(canCapture: true)) == [])
        #expect(key.handle(.keyUp(heldFor: .milliseconds(80))) == [])
        #expect(key.handle(.result(generation: 1)) == [.hideListening, .deliver(generation: 1)])
    }
}
