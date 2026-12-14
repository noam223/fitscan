import Foundation
import Observation

@Observable
@MainActor
final class AppState {
    let store: ProjectStore

    init() {
        let store = ProjectStore()
        self.store = store
        store.load()
    }

    init(store: ProjectStore) {
        self.store = store
        store.load()
    }
}
