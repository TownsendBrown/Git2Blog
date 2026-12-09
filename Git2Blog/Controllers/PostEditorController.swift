import Foundation
import Observation

/// Handles editor events; the view only binds fields and presents the result.
@MainActor @Observable
final class PostEditorController {
    var draft: Draft {
        didSet {
            guard draft != oldValue, !isFinished else { return }
            save()
        }
    }
    private(set) var saveFailed = false
    private(set) var isFinished = false
    var errorMessage: String?

    @ObservationIgnored private let library: LibraryController

    init(draft: Draft, library: LibraryController) {
        self.draft = draft
        self.library = library
    }

    var blogName: String { library.blog(for: draft)?.displayName ?? "Blog" }
    var isPublishing: Bool { library.isPublishing }
    var canPublish: Bool {
        draft.hasRequiredContent && library.canSaveLocally && !isPublishing
            && library.blog(for: draft)?.archived == false && draft.accountID == library.user?.id
    }

    @discardableResult
    func save() -> Bool {
        guard !isFinished else { return true }
        do {
            try library.saveDraft(draft)
            saveFailed = false
            errorMessage = nil
            return true
        } catch {
            saveFailed = true
            errorMessage = error.localizedDescription
            return false
        }
    }

    func publish() async -> Bool {
        guard !isFinished, save() else { return false }
        do {
            try await library.publish(draftID: draft.id)
            isFinished = true
            return true
        } catch {
            if !error.isCancelledRequest { errorMessage = error.localizedDescription }
            return false
        }
    }

    func deleteDraft() -> Bool {
        do {
            try library.deleteDraft(draft)
            isFinished = true
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
