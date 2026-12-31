import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: Model
    @State private var showingNew = false
    @State private var pendingDelete: Profile?

    var body: some View {
        VStack(spacing: 0) {
            if model.claudeVersion == nil {
                ContentUnavailableView("Claude no está instalado",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text("Instala Claude en /Applications para crear perfiles."))
            } else if model.profiles.isEmpty {
                ContentUnavailableView {
                    Label("Sin perfiles", systemImage: "person.2")
                } description: {
                    Text("Cada perfil es un Claude independiente, con su propia cuenta y su propio ícono.")
                } actions: {
                    Button("Crear perfil") { showingNew = true }
                        .disabled(model.storeUnreadable)
                }
            } else {
                if let version = model.pendingUpdate {
                    Label("Claude \(version) está disponible. Actualiza tu Claude original y después cierra y vuelve a abrir tus perfiles: ellos no pueden instalarla.",
                          systemImage: "arrow.down.circle")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    Divider()
                }
                List(model.profiles) { profile in
                    ProfileRow(profile: profile, onDelete: { pendingDelete = profile })
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if let version = model.claudeVersion {
                        Text("Claude \(version) · tu Claude original no se modifica")
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Corregir perfiles automáticamente",
                           isOn: Binding(get: { model.watcherOn }, set: { model.setWatcher($0) }))
                        .toggleStyle(.checkbox)
                        .help("Mantiene un proceso en segundo plano que reabre bien un perfil si macOS o el actualizador lo abren con la cuenta del Claude original.")
                }
                .font(.footnote)
                Spacer()
                Button {
                    showingNew = true
                } label: {
                    Label("Nuevo perfil", systemImage: "plus")
                }
                .disabled(model.claudeVersion == nil || model.storeUnreadable)
            }
            .padding(10)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshRunning()
        }
        .sheet(isPresented: $showingNew) { NewProfileSheet() }
        .confirmationDialog(
            "¿Eliminar \(pendingDelete?.appName ?? "")?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { profile in
            Button("Eliminar perfil", role: .destructive) { model.remove(profile) }
        } message: { _ in
            Text("Se cierra la sesión de ese perfil y sus datos locales van a la Papelera.")
        }
        .alert("Algo falló",
               isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct ProfileRow: View {
    @EnvironmentObject var model: Model
    let profile: Profile
    let onDelete: () -> Void

    var body: some View {
        let isRunning = model.running.contains(profile.id)
        let isBusy = model.busy.contains(profile.id)
        HStack(spacing: 12) {
            IconView(hue: profile.hue)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.appName).font(.headline)
                Text(isBusy ? "Preparando…" : isRunning ? "Abierto" : "Cerrado")
                    .font(.subheadline)
                    .foregroundStyle(isRunning && !isBusy ? Color.green : Color.secondary)
            }
            Spacer()
            if isBusy { ProgressView().controlSize(.small) }
            Button(isRunning ? "Mostrar" : "Abrir") { model.open(profile) }
                .disabled(isBusy)
            Menu {
                Button("Mostrar lanzador en Finder") { model.revealLauncher(profile) }
                Divider()
                Button("Eliminar perfil…", role: .destructive, action: onDelete)
                    .disabled(isRunning || isBusy)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 4)
    }
}

struct IconView: View {
    let hue: Double

    var body: some View {
        if let image = Engine.tintedIcon(hue: hue, size: 128) {
            Image(decorative: image, scale: 1).resizable().interpolation(.high)
        } else {
            Image(systemName: "app.dashed").resizable()
        }
    }
}

struct NewProfileSheet: View {
    @EnvironmentObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var hue = NewProfileSheet.hues[0]

    /// Rotaciones sobre el naranja original: azul, verde, violeta, rosa, turquesa, amarillo.
    static let hues: [Double] = [0.56, 0.30, 0.72, 0.86, 0.44, 0.10]

    var body: some View {
        let problem = name.isEmpty ? nil : model.validate(name: name)
        VStack(alignment: .leading, spacing: 16) {
            Text("Nuevo perfil").font(.title3.bold())
            VStack(alignment: .leading, spacing: 6) {
                TextField("Nombre, por ejemplo Trabajo", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(create)
                Text(problem ?? "La app se llamará Claude \(name.isEmpty ? "…" : name).")
                    .font(.footnote)
                    .foregroundStyle(problem == nil ? Color.secondary : Color.red)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Color del ícono").font(.subheadline)
                HStack(spacing: 10) {
                    ForEach(Self.hues, id: \.self) { option in
                        Button { hue = option } label: {
                            IconView(hue: option)
                                .frame(width: 46, height: 46)
                                .padding(4)
                                .background(RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.accentColor, lineWidth: hue == option ? 2.5 : 0))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Crear", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.validate(name: name) != nil)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func create() {
        guard model.validate(name: name) == nil else { return }
        model.create(name: name, hue: hue)
        dismiss()
    }
}
