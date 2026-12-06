import SwiftUI
import History

/// The app's models, made once at launch. A view's `init` runs again on every update of its parent,
/// and the main window's runs inside the app's `body`, where SwiftUI tracks every property it reads:
/// models made there were rebuilt dozens of times a second (each new one's preview, when done,
/// changed a property the app's body had read). So views only receive these, never make them.
@MainActor
final class Workspace {
    let settings: AppSettings
    let files: FileListModel
    let history: HistoryModel
    let renamer: RenamerModel
    let duplicates: DuplicatesModel

    init(settings: AppSettings) {
        self.settings = settings
        files = FileListModel()
        history = HistoryModel(store: HistoryStore(), files: files)
        renamer = RenamerModel(files: files, settings: settings, history: history)
        duplicates = DuplicatesModel(files: files, settings: settings, history: history,
                                     ignoredFile: DuplicatesModel.defaultIgnoredFile)
    }
}
