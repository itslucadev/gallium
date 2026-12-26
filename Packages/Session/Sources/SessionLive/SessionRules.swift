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

    /// For a request that began before the end of the sentence, if nobody ever says that it has ended.
    var trialLasts = Duration.seconds(10)

    /// The answer waits this long for someone who speaks to somebody else.
    var voiceWaits = Duration.seconds(10)

    // How long a helper may take before the request goes on without it.
    /// Longer than the decision model's own limit, which gives the better fallback.
    var decisionLimit = Duration.seconds(2)
    var lookLimit = Duration.seconds(1)
    /// A look that takes less than this can be repeated while a request is judged, if the last one is that old.
    var quickLook = Duration.milliseconds(400)
    var oldLook = Duration.milliseconds(700)
    /// Before the second check of an action whose effect was not visible yet.
    var settleTime = Duration.milliseconds(300)

    // Speech that was not taken, see `SpeechFeedback`.
    /// Counted from the last word. Nothing keeps words longer than this.
    var wordsLast = Duration.seconds(20)
    /// Requests are short.
    var longestClaim = Duration.seconds(15)
    /// Between two cards, doubled for each one in a row that led to nothing. Being called by name is the better sign.
    var questionsApart = (named: Duration.seconds(20), repeated: Duration.seconds(120))
    var longestSilence = Duration.seconds(1800)
    /// This much ignored speech within the window means that people are talking, and they repeat themselves too.
    var conversationWindow = Duration.seconds(90)
    var conversationFrom = 5
    /// A request this soon after a card counts as its success.
    var cardHelpsWithin = Duration.seconds(60)
    var unreachableFrom = 2
    var unreachableApart = Duration.seconds(600)
    var unreachableIsShown = Duration.seconds(20)
    /// Teaching the voice is offered when this many of the last ones were unsure.
    var unsureVoicesFrom = 3
    var voicesCounted = 5
    /// Voice ID is often unsure about less, however good the voiceprint is.
    var shortForVoice = Duration.seconds(1)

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
