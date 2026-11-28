import AppKit
import SwiftUI

@main
struct OCleanerApp: App {
    @StateObject private var model: AppModel
    @StateObject private var suggestions: SuggestionsModel
    @StateObject private var preferences: Preferences

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        let suggestions = SuggestionsModel(safety: model.safety, log: model.log)
        suggestions.onTrashed = { [weak model] in model?.scan() }
        _suggestions = StateObject(wrappedValue: suggestions)
        let preferences = Preferences()
        preferences.startScheduling { [weak model] in await model?.backgroundScan() }
        _preferences = StateObject(wrappedValue: preferences)
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(model)
                .environmentObject(suggestions)
                .environmentObject(preferences)
        } label: {
            MenuBarIcon(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarIcon: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Image(systemName: model.needsAttention ? "sparkles.rectangle.stack.fill" : "sparkles")
    }
}
