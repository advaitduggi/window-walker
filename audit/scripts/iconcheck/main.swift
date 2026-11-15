// iconcheck: every AwarenessIcon must build (a tick placed past the 14x10 canvas once crashed the app). Build with Bubbles.swift + BubbleIcons.swift.
import Foundation
for i in AwarenessIcon.allCases { FileHandle.standardError.write((i.rawValue + "\n").data(using: .utf8)!); _ = Bubble.awareness(i) }
for t in ClaudeTool.allCases { for f in 0...1 { FileHandle.standardError.write((t.rawValue + String(f) + "\n").data(using: .utf8)!); precondition(Bubble.claudeTool(t, f) != nil) } }
enum BuildTool: String { case xcode, swift, npm, cargo, make, test, other }
enum BuildPhase: String { case workA, workB, pass, fail }
