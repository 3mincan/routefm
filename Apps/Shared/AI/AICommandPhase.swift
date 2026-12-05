/// What an AI command bar shows under its text field.
enum AICommandPhase: Equatable {
    case idle
    case working(String)
    case message(String, isError: Bool)

    var isWorking: Bool {
        if case .working = self { true } else { false }
    }
}
