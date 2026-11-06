import AppIntents
import AppKit

/// WindowWalker in the Shortcuts app: show a bubble, show or hide the buddy, start or stop a Focus. They call the same code as the
/// `windowwalker://` URLs, so everything here also works through Shortcuts' "Open URL" action when the intents are not listed.
@available(macOS 13.0, *)
enum BubbleChoice: String, AppEnum {
    case heart, check, cross, bolt, exclaim, question, dots, note, spark, hourglass
    case headphones, drive, display, camera, hot, memory, battery = "lowPower"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Bubble"
    static var caseDisplayRepresentations: [BubbleChoice: DisplayRepresentation] = [
        .heart: "Heart", .check: "Check", .cross: "Cross", .bolt: "Lightning bolt", .exclaim: "Exclamation", .question: "Question",
        .dots: "Thinking dots", .note: "Music note", .spark: "Claude spark", .hourglass: "Hourglass", .headphones: "Headphones",
        .drive: "Drive", .display: "Display", .camera: "Camera", .hot: "Thermometer", .memory: "Memory chip", .battery: "Battery",
    ]
}

@available(macOS 13.0, *)
enum BubbleImportance: String, AppEnum {
    case quiet, normal, urgent
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Importance"
    static var caseDisplayRepresentations: [BubbleImportance: DisplayRepresentation] = [
        .quiet: "Quiet", .normal: "Normal", .urgent: "Urgent",
    ]
}

@available(macOS 13.0, *)
struct ShowBubbleIntent: AppIntent {
    static var title: LocalizedStringResource = "Show a Bubble"
    static var description = IntentDescription("Pops a speech bubble over your WindowWalker buddy for a moment.")

    @Parameter(title: "Bubble", default: .heart) var bubble: BubbleChoice
    @Parameter(title: "Text (up to 3 characters, replaces the bubble)") var text: String?
    @Parameter(title: "Importance", default: .normal) var importance: BubbleImportance
    @Parameter(title: "Seconds", default: 2) var seconds: Double

    static var parameterSummary: some ParameterSummary { Summary("Show \(\.$bubble) bubble") }

    @MainActor func perform() async throws -> some IntentResult {
        (NSApp.delegate as? AppDelegate)?.handleSay(icon: bubble.rawValue, text: text, tier: importance.rawValue, seconds: seconds)
        return .result()
    }
}

@available(macOS 13.0, *)
struct SetBuddyIntent: AppIntent {
    static var title: LocalizedStringResource = "Show or Hide the Buddy"
    static var description = IntentDescription("Sends your WindowWalker buddy out of, or back into, its pokéball.")

    @Parameter(title: "Show the buddy", default: true) var show: Bool

    static var parameterSummary: some ParameterSummary { Summary("Show buddy: \(\.$show)") }

    @MainActor func perform() async throws -> some IntentResult {
        (NSApp.delegate as? AppDelegate)?.setEnabled(show)
        return .result()
    }
}

@available(macOS 13.0, *)
struct FocusIntent: AppIntent {
    static var title: LocalizedStringResource = "Start or Stop Focus"
    static var description = IntentDescription("Starts WindowWalker's Focus timer (the buddy hurries and hourglasses), or stops it.")

    @Parameter(title: "Start", default: true) var start: Bool

    static var parameterSummary: some ParameterSummary { Summary("Focus timer on: \(\.$start)") }

    @MainActor func perform() async throws -> some IntentResult {
        guard let app = NSApp.delegate as? AppDelegate else { return .result() }
        if start, app.focusPhase == .idle { app.startFocus() } else if !start, app.focusPhase != .idle { app.stopFocus() }
        app.panel.reload()
        return .result()
    }
}

@available(macOS 13.0, *)
enum TrailAction: String, AppEnum {
    case start, progress, done, fail, end
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Trail action"
    static var caseDisplayRepresentations: [TrailAction: DisplayRepresentation] = [
        .start: "Start", .progress: "Set progress", .done: "Finish (success)", .fail: "Finish (failure)", .end: "Stop quietly",
    ]
}

@available(macOS 13.0, *)
struct TrailIntent: AppIntent {
    static var title: LocalizedStringResource = "Update the Progress Trail"
    static var description = IntentDescription("Starts, advances or finishes a line along the menu bar for something that takes a while.")

    @Parameter(title: "Action", default: .start) var action: TrailAction
    @Parameter(title: "Task name", default: "Task") var name: String
    @Parameter(title: "Progress (0 to 100)") var percent: Double?

    static var parameterSummary: some ParameterSummary { Summary("\(\.$action) trail for \(\.$name)") }

    @MainActor func perform() async throws -> some IntentResult {
        (NSApp.delegate as? AppDelegate)?.handleTask(action.rawValue, id: name, label: name, color: nil, progress: percent.map { $0 / 100 }, icon: nil)
        return .result()
    }
}
