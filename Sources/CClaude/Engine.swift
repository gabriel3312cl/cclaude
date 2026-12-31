import AppKit
import CoreImage

struct Profile: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    /// Rotación de tono del ícono original, 0...1 (fracción de vuelta completa).
    var hue: Double

    var appName: String { "Claude \(name)" }
    var dir: URL { Paths.support.appendingPathComponent("Profiles/\(id.uuidString)") }
    /// Clon de Claude.app que realmente se ejecuta. Su Info.plist y ejecutable quedan intactos
    /// (macOS mata el proceso si se modifican); solo cambian nombre del bundle e ícono.
    var clone: URL { dir.appendingPathComponent("\(appName).app") }
    var data: URL { dir.appendingPathComponent("data") }
    var codeConfig: URL { dir.appendingPathComponent("claude-code") }
    var icon: URL { dir.appendingPathComponent("icon.icns") }
    /// Lanzador visible para el usuario (Spotlight, Launchpad, Dock).
    var launcher: URL { Paths.launchers.appendingPathComponent("\(appName).app") }
}

enum Paths {
    static let original = URL(fileURLWithPath: "/Applications/Claude.app")
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CClaude")
    static let store = support.appendingPathComponent("profiles.json")
    static let launchers = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    /// Binario instalado al que delegan los lanzadores y el vigilante.
    static let installedBinary = URL(fileURLWithPath: "/Applications/CClaude.app/Contents/MacOS/CClaude")
    /// Donde el actualizador de Claude (ShipIt) deja las versiones descargadas, en carpetas "update.*".
    /// Es la misma para el original y los clones, porque comparten bundle ID.
    static let updateCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.anthropic.claudefordesktop.ShipIt")
    static let watcherPlist = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(Engine.watcherLabel).plist")
}

struct CClaudeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Engine {
    static let fm = FileManager.default
    static let profileKey = "CClaudeProfileID"
    static let watcherLabel = "dev.cclaude.watcher"

    /// Registro simple en ~/Library/Application Support/CClaude/cclaude.log
    static func log(_ text: String) {
        try? fm.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        let url = Paths.support.appendingPathComponent("cclaude.log")
        let line = "\(Date()) \(text)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    // MARK: Almacén

    /// Sin archivo no hay perfiles; un archivo ilegible es un error (tratarlo como lista vacía
    /// haría que el próximo guardado lo sobrescribiera y dejara perfiles huérfanos).
    static func loadProfiles() throws -> [Profile] {
        guard fm.fileExists(atPath: Paths.store.path) else { return [] }
        do {
            return try JSONDecoder().decode([Profile].self, from: Data(contentsOf: Paths.store))
        } catch {
            log("profiles.json ilegible: \(error)")
            throw CClaudeError("No pude leer la lista de perfiles (\(Paths.store.path)). No se modificó nada.")
        }
    }

    static func saveProfiles(_ profiles: [Profile]) throws {
        try fm.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        try encoder.encode(profiles).write(to: Paths.store, options: .atomic)
    }

    // MARK: Ícono

    static func bundleVersion(_ app: URL) -> String? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plist) else { return nil }
        return dict["CFBundleVersion"] as? String
    }

    /// Ícono original de Claude con el tono rotado.
    static func tintedIcon(hue: Double, size: Int = 1024) -> CGImage? {
        let icon = NSWorkspace.shared.icon(forFile: Paths.original.path)
        var rect = CGRect(x: 0, y: 0, width: size, height: size)
        guard let base = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let filter = CIFilter(name: "CIHueAdjust")!
        filter.setValue(CIImage(cgImage: base), forKey: kCIInputImageKey)
        filter.setValue(hue * 2 * Double.pi, forKey: kCIInputAngleKey)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    static func writeIcon(for profile: Profile) throws {
        guard let image = tintedIcon(hue: profile.hue) else { throw CClaudeError("No se pudo generar el ícono.") }
        let iconset = profile.dir.appendingPathComponent("icon.iconset")
        try? fm.removeItem(at: iconset)
        try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = base * scale
                guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: px, height: px))
                guard let scaled = ctx.makeImage(),
                      let png = NSBitmapImageRep(cgImage: scaled).representation(using: .png, properties: [:]) else { continue }
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try png.write(to: iconset.appendingPathComponent(name))
            }
        }
        try run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", profile.icon.path])
        try? fm.removeItem(at: iconset)
    }

    // MARK: Clon

    /// Re-clona Claude.app si no existe, si Claude se actualizó, o si el clon perdió su ícono
    /// (por ejemplo porque se auto-actualizó). En APFS la copia es un clon: no ocupa espacio extra.
    /// El contenido del clon no se toca: Gatekeeper lo rechaza como "dañado" si cambia algo por dentro.
    /// El ícono va como ícono personalizado de Finder (archivo Icon en la raíz del bundle), que la firma tolera.
    static func syncClone(_ profile: Profile) throws {
        guard let originalVersion = bundleVersion(Paths.original) else {
            throw CClaudeError("No encontré Claude en /Applications/Claude.app.")
        }
        let customIcon = profile.clone.appendingPathComponent("Icon\r")
        if bundleVersion(profile.clone) == originalVersion && fm.fileExists(atPath: customIcon.path) {
            try setLocked(profile, true)
            return
        }
        log("sync \(profile.appName): clonando Claude \(originalVersion)")

        try fm.createDirectory(at: profile.dir, withIntermediateDirectories: true)
        try setLocked(profile, false)
        if !fm.fileExists(atPath: profile.icon.path) { try writeIcon(for: profile) }
        if fm.fileExists(atPath: profile.clone.path) { try fm.removeItem(at: profile.clone) }
        try fm.copyItem(at: Paths.original, to: profile.clone)
        guard let image = NSImage(contentsOf: profile.icon),
              NSWorkspace.shared.setIcon(image, forFile: profile.clone.path, options: []) else {
            throw CClaudeError("No se pudo asignar el ícono al perfil.")
        }
        try setLocked(profile, true)
    }

    /// El clon comparte bundle ID con Claude, así que su actualizador (ShipIt) lo reemplaza y lo relanza
    /// sin --user-data-dir, abriendo la cuenta del Claude original. Para impedirlo se bloquea (uchg) la carpeta
    /// del perfil: con ella bloqueada no se puede mover, borrar ni reemplazar el clon que contiene. El clon
    /// mismo no se puede bloquear: macOS (App Management) no deja que CClaude modifique una app de otro
    /// desarrollador una vez que se abrió. El clon se actualiza re-clonando el original cuando cambia de versión.
    static func setLocked(_ profile: Profile, _ locked: Bool) throws {
        try fm.setAttributes([.immutable: locked], ofItemAtPath: profile.dir.path)
    }

    // MARK: Actualización pendiente

    /// Versión de Claude ya descargada y más nueva que la del original; nil si no hay. Un perfil no puede
    /// instalarla (ver setLocked): hay que actualizar el original.
    static func pendingUpdate() -> String? {
        guard let current = bundleVersion(Paths.original),
              let entries = try? fm.contentsOfDirectory(at: Paths.updateCache, includingPropertiesForKeys: nil) else { return nil }
        return entries
            .filter { $0.lastPathComponent.hasPrefix("update.") }
            .compactMap { bundleVersion($0.appendingPathComponent("Claude.app")) }
            .filter { $0.compare(current, options: .numeric) == .orderedDescending }
            .max { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    /// Alerta de que el perfil no puede instalar esa versión. Usa osascript porque el vigilante no tiene interfaz.
    /// Bloquea hasta que se cierra.
    static func showUpdateAlert(_ profile: Profile, version: String) throws {
        try run("/usr/bin/osascript", [
            "-e", "on run argv",
            "-e", "activate",
            "-e", "display alert (item 1 of argv) message (item 2 of argv)",
            "-e", "end run",
            "\(profile.appName) no puede actualizarse solo",
            "Claude \(version) se instala desde tu Claude original. Actualízalo ahí y después cierra \(profile.appName) y vuelve a abrirlo.",
        ])
    }

    // MARK: Lanzador

    /// Ejecutable del lanzador: un script que delega en el CClaude instalado. Como no contiene lógica,
    /// no queda desactualizado cuando CClaude cambia.
    static func launcherScript(_ profile: Profile) -> String {
        """
        #!/bin/sh
        APP="\(Paths.installedBinary.path)"
        if [ -x "$APP" ]; then exec "$APP" --launch \(profile.id.uuidString); fi
        exec /usr/bin/osascript -e 'display alert "CClaude no está instalado" message "Instala CClaude en /Applications para abrir este perfil."'

        """
    }

    static func launcherIsCurrent(_ profile: Profile) -> Bool {
        let contents = profile.launcher.appendingPathComponent("Contents")
        let script = try? String(contentsOf: contents.appendingPathComponent("MacOS/launcher"), encoding: .utf8)
        return script == launcherScript(profile)
            && fm.fileExists(atPath: contents.appendingPathComponent("Info.plist").path)
            && fm.fileExists(atPath: contents.appendingPathComponent("Resources/icon.icns").path)
    }

    /// Crea en ~/Applications el lanzador del perfil, si falta o no es el actual.
    static func installLauncher(_ profile: Profile) throws {
        if launcherIsCurrent(profile) { return }
        log("instalando lanzador de \(profile.appName)")
        if !fm.fileExists(atPath: profile.icon.path) {
            try fm.createDirectory(at: profile.dir, withIntermediateDirectories: true)
            try setLocked(profile, false)   // se vuelve a bloquear al abrir el perfil
            try writeIcon(for: profile)
        }
        let contents = profile.launcher.appendingPathComponent("Contents")
        if fm.fileExists(atPath: profile.launcher.path) { try fm.removeItem(at: profile.launcher) }
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let script = contents.appendingPathComponent("MacOS/launcher")
        try Data(launcherScript(profile).utf8).write(to: script)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try fm.copyItem(at: profile.icon, to: contents.appendingPathComponent("Resources/icon.icns"))
        let info: [String: Any] = [
            "CFBundleExecutable": "launcher",
            "CFBundleIdentifier": "dev.cclaude.launcher.\(profile.id.uuidString.lowercased())",
            "CFBundleName": profile.appName,
            "CFBundleDisplayName": profile.appName,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundleIconFile": "icon",
            "LSUIElement": true,
            profileKey: profile.id.uuidString,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try run("/usr/bin/codesign", ["--force", "--sign", "-", profile.launcher.path])
    }

    // MARK: Ejecución

    static func dataArgument(_ profile: Profile) -> String { "--user-data-dir=\(profile.data.path)" }

    /// Todos los procesos del clon de este perfil, estén bien o mal abiertos.
    static func instances(_ profile: Profile) -> [NSRunningApplication] {
        let target = profile.clone.resolvingSymlinksInPath().path
        // Un proceso recién muerto puede seguir un momento en la lista de macOS: se descarta comprobando
        // que el pid exista, o se confundiría con una instancia abierta.
        return NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == target
                && (kill($0.processIdentifier, 0) == 0 || errno != ESRCH)
        }
    }

    /// Falso solo si se pudo comprobar que el proceso corre sin los datos del perfil.
    static func usesProfileData(_ app: NSRunningApplication, _ profile: Profile) -> Bool {
        guard let arguments = arguments(of: app.processIdentifier) else { return true }
        return arguments.contains(dataArgument(profile))
    }

    static func runningInstance(_ profile: Profile) -> NSRunningApplication? {
        instances(profile).first { usesProfileData($0, profile) }
    }

    /// Cierra los clones abiertos sin los datos del perfil (relanzados por el actualizador, por macOS al
    /// iniciar sesión o desde el Dock): están usando la cuenta del Claude original. Devuelve cuántos cerró.
    /// Espera a que terminen: mientras un clon mal abierto siga vivo ocupa el ícono del perfil en el Dock,
    /// y el que se abra después aparecería en un ícono aparte.
    /// `force` los mata sin pedirles que cierren: para un clon recién lanzado, que todavía no cargó nada.
    @discardableResult
    static func closeStrays(_ profile: Profile, force: Bool = false) -> Int {
        let strays = instances(profile).filter { !usesProfileData($0, profile) }
        if strays.isEmpty { return 0 }
        for app in strays {
            log("\(profile.appName) pid \(app.processIdentifier) corre sin datos del perfil: cerrando")
            if force { app.forceTerminate() } else { app.terminate() }
        }
        func alive(_ app: NSRunningApplication) -> Bool {
            !app.isTerminated && (kill(app.processIdentifier, 0) == 0 || errno != ESRCH)
        }
        func wait(_ seconds: Double) {
            var waited = 0.0
            while strays.contains(where: { alive($0) }) && waited < seconds {
                Thread.sleep(forTimeInterval: 0.05); waited += 0.05
            }
        }
        wait(force ? 3 : 10)
        if strays.contains(where: { alive($0) }) {
            strays.filter { alive($0) }.forEach { kill($0.processIdentifier, SIGKILL) }
            wait(3)
        }
        return strays.count
    }

    /// Abre el perfil (o lo trae al frente si ya está abierto). Bloquea hasta que macOS responde.
    /// Requiere NSApplication: lo usan el lanzador y la ventana de perfiles, no el vigilante.
    static func launch(_ profile: Profile) throws {
        closeStrays(profile)
        if let running = runningInstance(profile) {
            // El clon comparte bundle ID con el Claude original y desde macOS 14 la activación es cooperativa:
            // hay que ceder el foco explícitamente a este proceso (por pid) o macOS puede traer al frente el otro.
            let ok = DispatchQueue.main.sync {
                NSApp.yieldActivation(to: running)
                return running.activate(from: .current, options: [.activateAllWindows])
            }
            log("activate \(profile.appName) pid \(running.processIdentifier): \(ok ? "ok" : "rechazado")")
            return
        }
        try start(profile)
    }

    /// Arranca el clon con los datos del perfil. No comprueba si ya hay uno abierto.
    static func start(_ profile: Profile) throws {
        // Las carpetas de datos se crean antes de syncClone, que deja bloqueada la carpeta del perfil.
        if !fm.fileExists(atPath: profile.data.path) || !fm.fileExists(atPath: profile.codeConfig.path) {
            try fm.createDirectory(at: profile.dir, withIntermediateDirectories: true)
            try setLocked(profile, false)
            try fm.createDirectory(at: profile.data, withIntermediateDirectories: true)
            try fm.createDirectory(at: profile.codeConfig, withIntermediateDirectories: true)
        }
        try syncClone(profile)

        let config = NSWorkspace.OpenConfiguration()
        // Mismo bundle ID que el Claude original: sin esto macOS solo activaría el que ya está abierto.
        config.createsNewApplicationInstance = true
        config.arguments = [dataArgument(profile)]
        config.environment = ["CLAUDE_CONFIG_DIR": profile.codeConfig.path]

        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        NSWorkspace.shared.openApplication(at: profile.clone, configuration: config) { _, error in
            failure = error
            done.signal()
        }
        done.wait()
        log("launch \(profile.appName): \(failure.map { "error \($0)" } ?? "ok")")
        if let failure { throw failure }
    }

    /// Argumentos con que se lanzó un proceso del usuario (sysctl KERN_PROCARGS2); nil si no se pueden leer.
    static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        // Formato: argc (Int32), ruta del ejecutable, relleno de ceros, luego argv separados por \0.
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = 4
        while index < size && buffer[index] != 0 { index += 1 }
        while index < size && buffer[index] == 0 { index += 1 }
        var result: [String] = []
        while result.count < argc && index < size {
            let start = index
            while index < size && buffer[index] != 0 { index += 1 }
            result.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return result
    }

    /// Manda el perfil completo (clon, sesión, datos) a la Papelera y borra su lanzador.
    static func delete(_ profile: Profile) throws {
        if !instances(profile).isEmpty {
            throw CClaudeError("Cierra \(profile.appName) antes de eliminarlo.")
        }
        if fm.fileExists(atPath: profile.launcher.path) { try fm.removeItem(at: profile.launcher) }
        if fm.fileExists(atPath: profile.dir.path) { try setLocked(profile, false) }
        if fm.fileExists(atPath: profile.dir.path) { try fm.trashItem(at: profile.dir, resultingItemURL: nil) }
    }

    // MARK: Vigilante

    static var watcherEnabled: Bool { fm.fileExists(atPath: Paths.watcherPlist.path) }

    /// Activa o desactiva el vigilante: un agente de launchd (arranca con la sesión) que ejecuta
    /// el CClaude instalado con --watch.
    static func setWatcher(_ enabled: Bool) throws {
        let domain = "gui/\(getuid())"
        try? run("/bin/launchctl", ["bootout", "\(domain)/\(watcherLabel)"])
        guard enabled else {
            if watcherEnabled { try fm.removeItem(at: Paths.watcherPlist) }
            log("vigilante: desactivado")
            return
        }
        guard fm.isExecutableFile(atPath: Paths.installedBinary.path) else {
            throw CClaudeError("Instala CClaude en /Applications para activar la corrección automática.")
        }
        let plist: [String: Any] = [
            "Label": watcherLabel,
            "ProgramArguments": [Paths.installedBinary.path, "--watch"],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Background",
        ]
        try fm.createDirectory(at: Paths.watcherPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: Paths.watcherPlist, options: .atomic)
        // Justo después de un bootout, launchd puede rechazar el bootstrap un momento.
        for attempt in 1...5 {
            do { try run("/bin/launchctl", ["bootstrap", domain, Paths.watcherPlist.path]); break }
            catch { if attempt == 5 { throw error }; Thread.sleep(forTimeInterval: 0.5) }
        }
        log("vigilante: activado")
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw CClaudeError("\(URL(fileURLWithPath: tool).lastPathComponent) falló (código \(process.terminationStatus)).")
        }
    }
}
