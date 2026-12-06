import SwiftUI
import RenameEngine

/// The steps the Add Step menu offers, grouped as in the menu.
enum StepCatalog {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let make: (_ numberPadding: Int) -> RenameStep.Kind
    }

    struct Group: Identifiable {
        var id: String { title }
        let title: String
        let entries: [Entry]
    }

    @MainActor static let groups: [Group] = [
        Group(title: "Text", entries: [
            Entry(id: "replace", title: "Replace Text") { _ in .replace(find: "", with: "", occurrence: .all, caseSensitive: false) },
            Entry(id: "insert", title: "Insert Text") { _ in .insert(text: "", at: .end) },
            Entry(id: "removeText", title: "Remove Text") { _ in .removeText("", occurrence: .all, caseSensitive: false) },
            Entry(id: "removeRange", title: "Remove Characters") { _ in .removeRange(from: 0, count: 1) },
            Entry(id: "removeFirst", title: "Remove First Characters") { _ in .removeFirst(1) },
            Entry(id: "removeLast", title: "Remove Last Characters") { _ in .removeLast(1) },
            Entry(id: "trim", title: "Trim Spaces") { _ in .trim },
            Entry(id: "whitespace", title: "Collapse Repeated Spaces") { _ in .normalizeWhitespace },
            Entry(id: "spaces", title: "Replace Spaces") { _ in .replaceSpaces(with: "_") },
            Entry(id: "characters", title: "Replace Characters") { _ in .replaceCharacters(set: "", with: "") },
            Entry(id: "diacritics", title: "Remove Accents") { _ in .removeDiacritics },
            Entry(id: "unicode", title: "Normalize Unicode") { _ in .unicodeNormalize(.nfc) },
            Entry(id: "padNumbers", title: "Pad Numbers") { _ in .padNumbers(width: 2) },
            Entry(id: "removeKind", title: "Remove by Kind") { _ in .removeKind(.digits) },
            Entry(id: "truncate", title: "Shorten") { _ in .truncate(length: 40) },
            Entry(id: "changeExtension", title: "Change Extension") { _ in .changeExtension(to: "") },
        ]),
        Group(title: "Insert", entries: [
            Entry(id: "insertDate", title: "Insert Date") { _ in
                .insertValue(.date(.created, format: "yyyy-MM-dd"), at: .start, separator: " ")
            },
            Entry(id: "insertFolder", title: "Insert Folder Name") { _ in
                .insertValue(.folders(levels: 1, separator: " - "), at: .start, separator: " - ")
            },
            Entry(id: "insertRandom", title: "Insert Random Number") { _ in
                .insertValue(.random(.digits, length: 4), at: .end, separator: "_")
            },
            Entry(id: "insertGUID", title: "Insert GUID") { _ in
                .insertValue(.guid(short: true, uppercase: false), at: .end, separator: "_")
            },
            Entry(id: "insertInfo", title: "Insert File Info") { _ in
                .insertValue(.info(.dimensions), at: .end, separator: " ")
            },
        ]),
        Group(title: "Case", entries: [
            Entry(id: "case", title: "Change Case") { _ in .changeCase(.lower) },
        ]),
        Group(title: "Regex", entries: [
            Entry(id: "regex", title: "Regex Replace") { _ in .regex(RegexOptions(pattern: "")) },
            Entry(id: "regexExtract", title: "Regex Extract") { _ in .regexExtract(RegexOptions(pattern: "")) },
        ]),
        Group(title: "Numbering", entries: [
            Entry(id: "number", title: "Number") { padding in
                var options = NumberOptions()
                options.padding = padding
                return .number(options)
            },
        ]),
        Group(title: "Template", entries: [
            Entry(id: "template", title: "Template") { _ in .template("{name}") },
        ]),
    ]
}

/// Why a step can't run, shown under its fields while typing; nil when it is fine.
func stepProblem(_ step: RenameStep) -> String? {
    if step.isIncomplete { return nil }
    switch step.kind {
    case let .regex(options), let .regexExtract(options):
        return RegexStep.validate(options)?.message
    case let .template(text), let .insert(text, _):
        do throws(TemplateError) {
            _ = try Template(parsing: text)
            return nil
        } catch {
            return error.message
        }
    case let .insertValue(.date(_, format), _, _):
        return Template.dateFormatProblem(format)
    default:
        return nil
    }
}

/// The fields of one step. Each field writes a new `kind` back, so the preview updates as you type.
struct StepEditor: View {
    @Binding var step: RenameStep
    /// Rolls new random values for every random step.
    var newRandomValues: () -> Void = {}

    var body: some View {
        Form {
            if case .changeExtension = step.kind {
                Text("Changes the extension whatever the rest of the name is. Folders are left as they are.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Applies to", selection: $step.target) {
                    Text("Name").tag(StepTarget.name)
                    Text("Extension").tag(StepTarget.ext)
                    Text("Whole filename").tag(StepTarget.filename)
                }
                .help("Name: the part before the extension. Whole filename: name and extension together.")
            }
            fields
            if step.usesRandomness {
                Button("New Random Values", systemImage: "dice", action: newRandomValues)
                    .help("Random values stay the same while you edit, so the preview shows the names you'll get.")
            }
            if let problem = stepProblem(step) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityLabel("Problem: \(problem)")
            } else if step.isIncomplete {
                Label("Type a pattern to use this step. Until then it changes nothing.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var fields: some View {
        switch step.kind {
        case let .replace(find, with, occurrence, caseSensitive):
            TextField("Find", text: bind(find) { .replace(find: $0, with: with, occurrence: occurrence, caseSensitive: caseSensitive) },
                      prompt: Text("text to find"))
            TextField("Replace with", text: bind(with) {
                .replace(find: find, with: $0, occurrence: occurrence, caseSensitive: caseSensitive)
            }, prompt: Text("empty: remove it"))
            occurrencePicker(occurrence) { .replace(find: find, with: with, occurrence: $0, caseSensitive: caseSensitive) }
            Toggle("Match case", isOn: bind(caseSensitive) { .replace(find: find, with: with, occurrence: occurrence, caseSensitive: $0) })
        case let .insert(text, position):
            TextField("Text", text: bind(text) { .insert(text: $0, at: position) }, prompt: Text("e.g. _{counter} or {created}"))
            InsertPositionEditor(position: bind(position) { .insert(text: text, at: $0) })
        case let .removeText(text, occurrence, caseSensitive):
            TextField("Text", text: bind(text) { .removeText($0, occurrence: occurrence, caseSensitive: caseSensitive) },
                      prompt: Text("text to remove"))
            occurrencePicker(occurrence) { .removeText(text, occurrence: $0, caseSensitive: caseSensitive) }
            Toggle("Match case", isOn: bind(caseSensitive) { .removeText(text, occurrence: occurrence, caseSensitive: $0) })
        case let .removeRange(from, count):
            Stepper("From position \(from + 1)", value: bind(from) { .removeRange(from: $0, count: count) }, in: StepLimits.position)
            Stepper("Remove \(count) characters", value: bind(count) { .removeRange(from: from, count: $0) }, in: StepLimits.length)
        case let .removeFirst(count):
            Stepper("Remove first \(count) characters", value: bind(count) { .removeFirst($0) }, in: StepLimits.length)
        case let .removeLast(count):
            Stepper("Remove last \(count) characters", value: bind(count) { .removeLast($0) }, in: StepLimits.length)
        case let .changeCase(style):
            Picker("Case", selection: bind(style) { .changeCase($0) }) {
                ForEach(CaseStyle.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        case .trim, .normalizeWhitespace, .removeDiacritics:
            Text(step.title).foregroundStyle(.secondary)
        case let .replaceSpaces(with):
            TextField("Replace spaces with", text: bind(with) { .replaceSpaces(with: $0) }, prompt: Text("empty: remove spaces"))
        case let .replaceCharacters(set, with):
            TextField("Any of these characters", text: bind(set) { .replaceCharacters(set: $0, with: with) }, prompt: Text("e.g. #%&"))
            TextField("Replace with", text: bind(with) { .replaceCharacters(set: set, with: $0) }, prompt: Text("empty: remove them"))
        case let .unicodeNormalize(form):
            Picker("Form", selection: bind(form) { .unicodeNormalize($0) }) {
                Text("NFC (composed; Windows, Linux, the web)").tag(UnicodeForm.nfc)
                Text("NFD (decomposed)").tag(UnicodeForm.nfd)
            }
        case let .regex(options):
            RegexEditor(options: bind(options) { .regex($0) }, extract: false)
        case let .regexExtract(options):
            RegexEditor(options: bind(options) { .regexExtract($0) }, extract: true)
        case let .number(options):
            NumberEditor(options: bind(options) { .number($0) })
        case let .template(text):
            TextField("Template", text: bind(text) { .template($0) }, prompt: Text("{created:yyyy-MM-dd}_{name}"))
            TokenHelp()
        case let .insertValue(value, position, separator):
            InsertValueEditor(value: bind(value) { .insertValue($0, at: position, separator: separator) })
            InsertPositionEditor(position: bind(position) { .insertValue(value, at: $0, separator: separator) })
            TextField("Separator", text: bind(separator) { .insertValue(value, at: position, separator: $0) },
                      prompt: Text("none"))
                .help("Goes between the inserted value and the name.")
        case let .padNumbers(width):
            Stepper("Pad numbers to \(width) digits", value: bind(width) { .padNumbers(width: $0) }, in: StepLimits.padding)
            Text("“track 1” becomes “track \(String(repeating: "0", count: max(0, width - 1)))1”. Longer numbers stay as they are.")
                .foregroundStyle(.secondary)
        case let .removeKind(kind):
            Picker("Remove", selection: bind(kind) { .removeKind($0) }) {
                ForEach(CharacterKind.allCases, id: \.self) { Text($0.label.capitalisedFirst).tag($0) }
            }
        case let .changeExtension(ext):
            TextField("New extension", text: bind(ext) { .changeExtension(to: $0) }, prompt: Text("empty: remove the extension"))
        case let .truncate(length):
            Stepper("Keep the first \(length) characters", value: bind(length) { .truncate(length: $0) }, in: StepLimits.truncate)
        }
    }

    /// A binding to one associated value: reading gives the current value, writing rebuilds the kind.
    private func bind<Value>(_ value: Value, _ rebuild: @escaping (Value) -> RenameStep.Kind) -> Binding<Value> {
        Binding(get: { value }, set: { step.kind = rebuild($0) })
    }

    private func occurrencePicker(_ occurrence: Occurrence, _ rebuild: @escaping (Occurrence) -> RenameStep.Kind) -> some View {
        Picker("Occurrences", selection: bind(occurrence, rebuild)) {
            Text("All").tag(Occurrence.all)
            Text("First").tag(Occurrence.first)
            Text("Last").tag(Occurrence.last)
        }
    }
}

private extension RenameStep {
    var usesRandomness: Bool {
        switch kind {
        case .changeCase(.random), .insertValue(.random, _, _), .insertValue(.guid, _, _): true
        default: false
        }
    }
}

private extension String {
    var capitalisedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The fields of an Insert step's value.
private struct InsertValueEditor: View {
    @Binding var value: InsertValue

    static let dateFormats = ["yyyy-MM-dd", "yyyyMMdd", "yyyy-MM-dd HH.mm.ss", "yyyy-MM-dd_HH-mm", "dd.MM.yyyy",
                              "yyyy-MM", "MMMM yyyy", "yyyy"]

    var body: some View {
        switch value {
        case let .date(source, format):
            Picker("Date", selection: Binding(get: { source }, set: { value = .date($0, format: format) })) {
                ForEach(DateSource.allCases, id: \.self) { Text($0.label.capitalisedFirst).tag($0) }
            }
            Picker("Format", selection: Binding(get: { Self.dateFormats.contains(format) ? format : "" },
                                                set: { if !$0.isEmpty { value = .date(source, format: $0) } })) {
                ForEach(Self.dateFormats, id: \.self) { Text(Self.example($0)).tag($0) }
                // Only names a format typed below; there is nothing to choose.
                if !Self.dateFormats.contains(format) { Text("Custom (typed below)").tag("") }
            }
            TextField("Format", text: Binding(get: { format }, set: { value = .date(source, format: $0) }),
                      prompt: Text("yyyy-MM-dd"))
                .font(.body.monospaced())
                .help("Unicode date pattern: yyyy year, MM month, dd day, HH hour, mm minute, ss second.")
        case let .folders(levels, separator):
            Stepper(levels == 1 ? "The folder the file is in" : "The last \(levels) folders",
                    value: Binding(get: { levels }, set: { value = .folders(levels: $0, separator: separator) }),
                    in: StepLimits.folderLevels)
            if levels > 1 {
                TextField("Between folders", text: Binding(get: { separator }, set: { value = .folders(levels: levels, separator: $0) }),
                          prompt: Text("none"))
            }
        case let .random(characters, length):
            Picker("Characters", selection: Binding(get: { characters }, set: { value = .random($0, length: length) })) {
                ForEach(RandomCharacters.allCases, id: \.self) { Text($0.label.capitalisedFirst).tag($0) }
            }
            Stepper("Length \(length)", value: Binding(get: { length }, set: { value = .random(characters, length: $0) }),
                    in: StepLimits.randomLength)
        case let .guid(short, uppercase):
            Toggle("Short (8 characters)", isOn: Binding(get: { short }, set: { value = .guid(short: $0, uppercase: uppercase) }))
            Toggle("Upper case", isOn: Binding(get: { uppercase }, set: { value = .guid(short: short, uppercase: $0) }))
        case let .info(info):
            Picker("Detail", selection: Binding(get: { info }, set: { value = .info($0) })) {
                Text("Size (3.2 MB)").tag(FileInfo.size)
                Text("Image size (4032x3024)").tag(FileInfo.dimensions)
                Text("Camera model").tag(FileInfo.cameraModel)
                Text("Kind (Image, Video, …)").tag(FileInfo.kind)
            }
        }
    }

    /// The format with today's date, for the menu.
    private static func example(_ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return "\(formatter.string(from: Date()))  (\(format))"
    }
}

private struct InsertPositionEditor: View {
    @Binding var position: InsertPosition

    private enum Choice: Hashable { case start, end, index, after, before }

    private var choice: Choice {
        switch position {
        case .start: .start
        case .end: .end
        case .index: .index
        case .afterText: .after
        case .beforeText: .before
        }
    }

    var body: some View {
        Picker("Where", selection: Binding(get: { choice }, set: { change(to: $0) })) {
            Text("At the start").tag(Choice.start)
            Text("At the end").tag(Choice.end)
            Text("At a position").tag(Choice.index)
            Text("After text").tag(Choice.after)
            Text("Before text").tag(Choice.before)
        }
        switch position {
        case let .index(index):
            Stepper("Before character \(index + 1)", value: Binding(get: { index }, set: { position = .index($0) }),
                    in: StepLimits.position)
        case let .afterText(text):
            TextField("After", text: Binding(get: { text }, set: { position = .afterText($0) }))
        case let .beforeText(text):
            TextField("Before", text: Binding(get: { text }, set: { position = .beforeText($0) }))
        default:
            EmptyView()
        }
    }

    private func change(to choice: Choice) {
        switch choice {
        case .start: position = .start
        case .end: position = .end
        case .index: position = .index(0)
        case .after: position = .afterText("")
        case .before: position = .beforeText("")
        }
    }
}

private struct RegexEditor: View {
    @Binding var options: RegexOptions
    let extract: Bool

    var body: some View {
        TextField(text: $options.pattern, prompt: Text(#"e.g. ^(\d{4})(\d{2})(\d{2})"#)) { Text("Pattern").font(.body) }
            .font(.body.monospaced())
        if extract {
            TextField("Group to keep", text: Binding(get: { options.group ?? "" },
                                                     set: { options.group = $0.isEmpty ? nil : $0 }),
                      prompt: Text("empty: the whole match"))
        } else {
            TextField(text: $options.replacement, prompt: Text("$1, ${name}")) { Text("Replace with").font(.body) }
                .font(.body.monospaced())
            Picker("Occurrences", selection: $options.occurrence) {
                Text("All").tag(Occurrence.all)
                Text("First").tag(Occurrence.first)
                Text("Last").tag(Occurrence.last)
            }
        }
        Toggle("Ignore case", isOn: $options.caseInsensitive)
        Toggle("^ and $ match at line breaks", isOn: $options.multiline)
        Toggle(". matches line breaks", isOn: $options.dotMatchesNewlines)
    }
}

private struct NumberEditor: View {
    @Binding var options: NumberOptions

    var body: some View {
        Stepper("Start at \(options.start)", value: $options.start, in: StepLimits.start)
        Stepper("Step \(options.increment)", value: $options.increment, in: StepLimits.increment)
        Stepper("Digits: \(options.padding) (\(options.text(at: 0)))", value: $options.padding, in: StepLimits.padding)
        Picker("Position", selection: $options.position) {
            Text("After the name").tag(NumberPosition.suffix)
            Text("Before the name").tag(NumberPosition.prefix)
        }
        TextField("Separator", text: $options.separator, prompt: Text("none"))
        Toggle("Start again in each folder", isOn: $options.resetPerFolder)
    }
}

/// The tokens a template can use.
private struct TokenHelp: View {
    private let rows: [(String, String)] = [
        ("{name}", "the name so far"), ("{filename}", "the original filename"), ("{ext}", "the extension"),
        ("{parent}", "the folder's name"), ("{counter:000}", "a number, 3 digits"),
        ("{created:yyyy-MM-dd}", "creation date"), ("{modified}", "modification date"), ("{date}, {time}", "now"),
        ("{year} {month} {day}", "parts of the creation date"),
        ("{exif.date}", "date taken"), ("{exif.camera} {exif.model}", "camera"), ("{{ and }}", "literal braces"),
    ]

    var body: some View {
        DisclosureGroup("Tokens") {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(rows, id: \.0) { token, meaning in
                    GridRow {
                        Text(token).font(.callout.monospaced()).textSelection(.enabled)
                        Text(meaning).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
