import Foundation

/// Personal fork: the one place the workbench ("工作台") server address is set.
/// Hub requests, redirect checks and Origin headers all read it from here, so
/// pointing the app at another server means editing this file only.
/// The public repository ships a placeholder address.
enum HubConfiguration {
    /// HTTPS origin of the hub: scheme and host only, no path.
    static let origin = URL(string: "https://hub.example.com")!

    /// Lowercase host of `origin`, as used by the redirect and diagnostic host checks.
    static let host = HubConfiguration.origin.host!.lowercased()
}
