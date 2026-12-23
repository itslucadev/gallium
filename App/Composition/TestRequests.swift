#if DEBUG
    import Foundation
    import UI

    /// Requests from a UI test, in place of speech. Listens in a test run only: any program can send them.
    @MainActor
    final class TestRequests {
        static let name = Notification.Name("app.getgallium.Gallium.tests.request")
        private var observer: (any NSObjectProtocol)?

        init(session: SessionModel) {
            observer = DistributedNotificationCenter.default().addObserver(
                forName: Self.name, object: nil, queue: .main
            ) { [weak session] notification in
                guard let text = notification.object as? String else { return }
                MainActor.assumeIsolated { session?.send(.submit(text)) }
            }
        }

        isolated deinit { observer.map(DistributedNotificationCenter.default().removeObserver) }
    }
#endif
