/// Every waiting time and limit of the session.
struct SessionRules: Sendable {
    // Questions to the user.
    var confirmationWaits = Duration.seconds(30)
    /// The pilot decides how long a question makes sense, a login takes longest. This only ends forgotten ones.
    var questionWaits = Duration.seconds(900)
    /// Nobody reads and answers faster, so an earlier yes was meant for something else.
    var reactionTime = Duration.milliseconds(400)
    /// Speech that begins this soon after Gallium's own voice may be its echo.
    var echoTail = Duration.milliseconds(500)

    // How long a helper may take before the request goes on without it.
    /// Longer than the decision model's own limit, which gives the better fallback.
    var decisionLimit = Duration.seconds(2)
    var lookLimit = Duration.seconds(1)
    /// Before the second check of an action whose effect was not visible yet.
    var settleTime = Duration.milliseconds(300)

    var doneIsShown = Duration.seconds(4)
    /// After that, new speech is not a reply to the last answer any more.
    var conversationPause = Duration.seconds(120)

    // Context for the main model.
    var maxExchanges = 12
    var maxContextLength = 24_000
    var maxAnswerLength = 6_000
    var maxPlanStepLength = 120
    var maxActions = 30
    var maxTypedLength = 200
    /// Lines kept for the user.
    var maxEntries = 200
}
