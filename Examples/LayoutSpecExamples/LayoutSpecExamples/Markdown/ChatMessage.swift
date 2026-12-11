/// One message of the chat screen. Immutable and Sendable: cell factories capture it off the main actor.
struct ChatMessage: Sendable, Hashable, Identifiable {
    let id: Int
    let isFromUser: Bool
    let markdown: String
}
