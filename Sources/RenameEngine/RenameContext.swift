import Foundation
import FileCore

/// Everything outside the file itself that a rename depends on. Fixed values make previews and
/// tests deterministic: the same pipeline and context always give the same names.
public struct RenameContext: Sendable {
    public var now: Date
    public var timeZone: TimeZone
    /// Locale for date formatting. POSIX by default, so names don't change with the Mac's language.
    public var locale: Locale
    public var extensionPolicy: ExtensionPolicy
    /// Digits for `{counter}` without an explicit format.
    public var counterPadding: Int
    /// The format for date tokens without an explicit one (`{created}`, `{date}`, …). `{time}` keeps HH-mm-ss.
    public var defaultDateFormat: String
    public var imageMetadata: @Sendable (URL) -> ImageMetadata?
    /// Where random values (random case, numbers, GUIDs) come from: the same seed gives the same
    /// values for the same file and step. The app keeps one per session.
    public var seed: UInt64

    public init(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = Locale(identifier: "en_US_POSIX"),
                extensionPolicy: ExtensionPolicy = .lastWithCompound, counterPadding: Int = 3,
                defaultDateFormat: String = "yyyy-MM-dd", seed: UInt64 = 0,
                imageMetadata: @escaping @Sendable (URL) -> ImageMetadata? = { ImageMetadataReader.read($0) }) {
        self.seed = seed
        self.now = now
        self.timeZone = timeZone
        self.locale = locale
        self.extensionPolicy = extensionPolicy
        self.counterPadding = counterPadding
        self.defaultDateFormat = defaultDateFormat
        self.imageMetadata = imageMetadata
    }
}

/// What tokens can see for one item while a pipeline runs.
public struct TokenValues: Sendable {
    public var item: FileItem
    /// The name as earlier steps left it.
    public var stem: String
    /// 1-based position in the sort order (or per folder).
    public var counter: Int

    public init(item: FileItem, stem: String, counter: Int) {
        self.item = item
        self.stem = stem
        self.counter = counter
    }
}
