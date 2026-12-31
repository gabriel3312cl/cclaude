import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        // Un solo binario con varios modos: los lanzadores lo llaman con --launch y launchd con --watch.
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--launch"), index + 1 < arguments.count {
            runLauncher(profileID: arguments[index + 1])
        } else if arguments.contains("--watch") {
            Watcher.run()
        } else if let index = arguments.firstIndex(of: "--watcher"), index + 1 < arguments.count {
            // Activa o desactiva el vigilante desde la terminal: CClaude --watcher on|off
            do { try Engine.setWatcher(arguments[index + 1] == "on"); exit(0) } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
        } else {
            CClaudeApp.main()
        }
    }

    static func runLauncher(profileID: String) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.global().async {
            var message: String?
            do {
                if let profile = try Engine.loadProfiles().first(where: { $0.id.uuidString == profileID }) {
                    try Engine.launch(profile)
                } else {
                    message = "Este perfil ya no existe. Puedes borrar este lanzador."
                }
            } catch { message = error.localizedDescription }
            DispatchQueue.main.async {
                if let message {
                    Engine.log("lanzador \(profileID): \(message)")
                    app.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.messageText = "No se pudo abrir el perfil"
                    alert.informativeText = message
                    alert.runModal()
                }
                exit(message == nil ? 0 : 1)
            }
        }
        app.run()
        exit(0)
    }
}

struct CClaudeApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        Window("Perfiles de Claude", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 460, minHeight: 320)
        }
        .defaultSize(width: 520, height: 400)
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var profiles: [Profile] = []
    /// La lista de perfiles no se pudo leer: no se crea ni se guarda nada para no sobrescribirla.
    @Published var storeUnreadable = false
    @Published var watcherOn = Engine.watcherEnabled
    @Published var running: Set<UUID> = []
    @Published var busy: Set<UUID> = []
    @Published var errorMessage: String?
    private var observers: [NSObjectProtocol] = []

    init() {
        do { profiles = try Engine.loadProfiles() } catch {
            storeUnreadable = true
            errorMessage = error.localizedDescription
        }
        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshRunning() }
            })
        }
        // Repone los lanzadores que falten o sean de una versión anterior.
        let current = profiles
        Task.detached {
            for profile in current {
                do { try Engine.installLauncher(profile) } catch {
                    Engine.log("lanzador de \(profile.appName): \(error.localizedDescription)")
                    await MainActor.run { self.errorMessage = "No se pudo instalar el lanzador de \(profile.appName): \(error.localizedDescription)" }
                }
            }
        }
    }

    var claudeVersion: String? { Engine.bundleVersion(Paths.original) }
    var pendingUpdate: String? { Engine.pendingUpdate() }

    func refreshRunning() {
        running = Set(profiles.filter { !Engine.instances($0).isEmpty }.map(\.id))
    }

    func validate(name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "Escribe un nombre." }
        if trimmed.contains("/") || trimmed.contains(":") || trimmed.hasPrefix(".") { return "El nombre no puede tener / ni : ni empezar con punto." }
        if profiles.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) { return "Ya existe un perfil con ese nombre." }
        return nil
    }

    func create(name: String, hue: Double) {
        let profile = Profile(id: UUID(), name: name.trimmingCharacters(in: .whitespaces), hue: hue)
        profiles.append(profile)
        busy.insert(profile.id)
        let snapshot = profiles
        Task.detached {
            var failure: String?
            do {
                try Engine.saveProfiles(snapshot)
                try Engine.syncClone(profile)
                try Engine.installLauncher(profile)
            } catch { failure = error.localizedDescription }
            await MainActor.run {
                self.busy.remove(profile.id)
                if let failure {
                    self.errorMessage = failure
                    self.profiles.removeAll { $0.id == profile.id }
                    try? Engine.saveProfiles(self.profiles)
                    try? Engine.delete(profile)
                }
            }
        }
    }

    func open(_ profile: Profile) {
        busy.insert(profile.id)
        Task.detached {
            var failure: String?
            do { try Engine.launch(profile) } catch { failure = error.localizedDescription }
            await MainActor.run {
                self.busy.remove(profile.id)
                self.errorMessage = failure
                self.refreshRunning()
            }
        }
    }

    func remove(_ profile: Profile) {
        do {
            try Engine.delete(profile)
            profiles.removeAll { $0.id == profile.id }
            try Engine.saveProfiles(profiles)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setWatcher(_ enabled: Bool) {
        watcherOn = enabled
        Task.detached {
            var failure: String?
            do { try Engine.setWatcher(enabled) } catch { failure = error.localizedDescription }
            await MainActor.run {
                self.watcherOn = Engine.watcherEnabled
                if let failure { self.errorMessage = failure }
            }
        }
    }

    func revealLauncher(_ profile: Profile) {
        NSWorkspace.shared.activateFileViewerSelecting([profile.launcher])
    }
}
