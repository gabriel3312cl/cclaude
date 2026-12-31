import AppKit

/// Modo vigilante (`CClaude --watch`, lanzado por launchd): proceso sin interfaz que detecta al momento
/// un clon abierto sin los datos de su perfil y lo reabre bien, en vez de esperar al próximo clic en el lanzador.
enum Watcher {
    private static let queue = DispatchQueue(label: "dev.cclaude.watcher")
    /// Reaperturas recientes por perfil, para no entrar en un ciclo si el clon insiste en abrir mal.
    private static var recent: [UUID: [Date]] = [:]

    /// Última versión pendiente avisada, para no repetir la alerta cada vez que se reabre un perfil.
    private static var alertedVersion: String?

    static func run() -> Never {
        Engine.log("vigilante: iniciado")
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let path = app.bundleURL?.resolvingSymlinksInPath().path else { return }
            let pid = app.processIdentifier
            queue.async {
                guard let profile = profiles().first(where: { $0.clone.resolvingSymlinksInPath().path == path }) else { return }
                let arguments = Engine.arguments(of: pid)
                Engine.log("vigilante: se abrió \(profile.appName) pid \(pid) \(arguments.map { $0.count > 1 ? "con argumentos" : "sin argumentos" } ?? "(ya no existe)")")
                // Recién lanzado (por ejemplo desde su ícono del Dock): se mata sin esperar un cierre ordenado,
                // para reabrirlo bien cuanto antes y en el mismo ícono.
                repair(profile, force: true)
            }
        }
        queue.async {
            for profile in profiles() {
                do { try Engine.installLauncher(profile) } catch { Engine.log("vigilante: lanzador de \(profile.appName): \(error.localizedDescription)") }
                if Engine.fm.fileExists(atPath: profile.clone.path) {
                    do { try Engine.setLocked(profile, true) } catch { Engine.log("vigilante: no pude bloquear \(profile.appName): \(error)") }
                }
                repair(profile)
            }
        }
        RunLoop.main.run()
        exit(0)
    }

    private static func profiles() -> [Profile] {
        (try? Engine.loadProfiles()) ?? []
    }

    private static func repair(_ profile: Profile, force: Bool = false) {
        guard Engine.closeStrays(profile, force: force) > 0 else { return }
        if let good = Engine.runningInstance(profile) {
            Engine.log("vigilante: \(profile.appName) ya está bien abierto (pid \(good.processIdentifier)); no reabro")
            return
        }
        Engine.log("vigilante: reabriendo \(profile.appName)")
        let now = Date()
        let attempts = (recent[profile.id] ?? []).filter { now.timeIntervalSince($0) < 60 }
        guard attempts.count < 3 else {
            Engine.log("vigilante: \(profile.appName) sigue abriendo sin datos del perfil; no insisto por ahora")
            return
        }
        recent[profile.id] = attempts + [now]
        do { try Engine.start(profile) } catch {
            Engine.log("vigilante: no pude reabrir \(profile.appName): \(error.localizedDescription)")
        }
        alertPendingUpdate(profile)
    }

    /// Un clon reabierto sin sus datos suele venir de un intento fallido de actualizarlo: si hay una versión
    /// pendiente, explica cómo instalarla.
    private static func alertPendingUpdate(_ profile: Profile) {
        guard let version = Engine.pendingUpdate(), version != alertedVersion else { return }
        alertedVersion = version
        Engine.log("vigilante: Claude \(version) pendiente en el original; avisando")
        // En otra cola: la alerta bloquea hasta que se cierra y el vigilante debe seguir atento.
        DispatchQueue.global().async {
            do { try Engine.showUpdateAlert(profile, version: version) } catch {
                Engine.log("vigilante: no pude mostrar el aviso de actualización: \(error.localizedDescription)")
            }
        }
    }
}
