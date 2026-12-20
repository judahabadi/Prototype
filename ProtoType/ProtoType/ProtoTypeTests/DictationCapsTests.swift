import Testing
@testable import ProtoType

/// Dictation capitalization workaround (iOS lowercases the first dictated word
/// when a custom keyboard is active).
struct DictationCapsTests {

    @Test func capitalizesDictationInEmptyField() {
        let r = DictationCaps.fix(before: "", after: "hello world")
        #expect(r?.deleteCount == 11)
        #expect(r?.insert == "Hello world")
    }

    @Test func capitalizesWhenIOSLowercasesOnFinish() {
        // Dictation shows "Hello world", then lowercases it when accepted.
        let r = DictationCaps.fix(before: "Hello world", after: "hello world")
        #expect(r?.insert == "Hello world")
    }

    @Test func capitalizesAfterSentenceEnd() {
        let r = DictationCaps.fix(before: "Hi there. ", after: "Hi there. how are you")
        #expect(r?.deleteCount == 11)
        #expect(r?.insert == "How are you")
    }

    @Test func leavesMidSentenceDictationAlone() {
        #expect(DictationCaps.fix(before: "I think ", after: "I think it works") == nil)
    }

    @Test func leavesAlreadyCapitalizedAlone() {
        #expect(DictationCaps.fix(before: "", after: "Hello world") == nil)
    }

    @Test func leavesSingleTypedLetterAlone() {
        #expect(DictationCaps.fix(before: "", after: "h") == nil)
    }

    @Test func ignoresCursorMovingBack() {
        #expect(DictationCaps.fix(before: "hello world", after: "hello") == nil)
    }
}
