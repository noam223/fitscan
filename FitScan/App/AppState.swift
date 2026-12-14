import Foundation
import Observation

@Observable
@MainActor
final class AppState {
    let store: ProjectStore

    init(store: ProjectStore = ProjectStore()) {
        self.store = store
        self.store.load()
    }
}
