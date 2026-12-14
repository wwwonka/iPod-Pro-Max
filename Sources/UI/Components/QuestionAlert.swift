import AppLogic
import SwiftCrossUI

extension PresentAlertAction {
    /// Asks in this window; nil when the user cancels.
    @MainActor func callAsFunction(_ question: Question) async -> Question.Answer? {
        var answer: Question.Answer?
        await self([question.title, question.detail].filter { !$0.isEmpty }.joined(separator: "\n\n")) {
            Button(question.action) { answer = .action }
            if let alternative = question.alternative { Button(alternative) { answer = .alternative } }
            Button(question.cancel) {}
        }
        return answer
    }
}
