import OSLog

/// Unified-logging categories. Recognized screen text is always logged with
/// `privacy: .private`, so it is redacted unless a developer explicitly opts
/// in on their own machine; nothing is persisted by Pandi itself.
enum PandiLog {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.pandi.inspector"

    static let perception = Logger(subsystem: subsystem, category: "perception")
    static let capture = Logger(subsystem: subsystem, category: "capture")
    static let learning = Logger(subsystem: subsystem, category: "learning")
}
