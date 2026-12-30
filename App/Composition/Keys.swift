import Foundation
import Models
import Store

/// Hands each service its own key. A key that cannot be read throws: taken for a missing one, it would silently change
/// what Gallium does.
struct Keys: Sendable {
    enum Unreadable: Error {
        /// Not stored together with its address, so nobody knows where it may be sent.
        case unbound
        /// It belongs to another address.
        case foreign
    }

    private static let openRouter = URL(string: "https://openrouter.ai")!

    let secrets: any SecretStore

    /// The key of `ModelProvider.openRouter` or `.custom`. Nil if there is none.
    func model(_ provider: ModelProvider) throws -> BoundKey? {
        let name = provider.id == ModelProvider.openRouter.id ? SecretName.openRouter : .customAPI
        guard let secret = try secrets.secret(name) else { return nil }
        guard let key = BoundKey(stored: secret.reveal()) else { throw Unreadable.unbound }
        return key
    }

    /// The decision model is reached through OpenRouter too.
    @Sendable func decision() throws -> String? {
        guard let key = try model(.openRouter) else { return nil }
        guard let origin = APIOrigin(Self.openRouter), let text = key.reveal(for: origin) else {
            throw Unreadable.foreign
        }
        return text
    }

    @Sendable func voice() throws -> String? { try secrets.secret(.elevenLabs)?.reveal() }
}
