import Foundation

/// Compile-time constants for direct screenshot recognition: with a stored API key the app
/// talks to DeepSeek itself instead of the hub, mirroring the hub's provider request budget.
/// These values are public knowledge; the API key itself only ever lives in the Keychain.
enum RecognitionConfiguration {
    /// DeepSeek chat-completions endpoint the hub also forwards to.
    static let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!

    /// Lowercase host of `endpoint`, used by the direct-mode redirect guard.
    static let host = "api.deepseek.com"

    /// Vision model identifier; validation rejects answers claiming any other model.
    static let model = "deepseek-flash"

    /// Provider timeout in seconds, same budget as the hub's 15 s provider call.
    static let timeout: TimeInterval = 15

    /// Completion token cap sent with every request.
    static let maxTokens = 512

    /// Hard cap on the provider response body, same as the hub's 64 KB reader cap.
    static let maximumResponseBytes = 64 * 1024

    /// Cap on the model's JSON content string before parsing, same as the hub.
    static let maximumContentLength = 16_384
}
