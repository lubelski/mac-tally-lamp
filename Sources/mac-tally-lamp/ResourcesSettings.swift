import AppKit
import MacTallyLampCore
import SwiftUI

/// Settings, Resources: the list as plain rows, each with an ellipsis menu holding Edit…,
/// Duplicate, and Remove, and a labelled Add Resource button above it. Nothing is edited in the
/// list itself. Every field is edited in the sheet behind Edit… and New Resource….
///
/// Every row is the same kind of item. The five defaults were written as ordinary rows on first
/// run, and the add menu offers any of them back.
struct ResourcesSettingsView: View {
    let controller: LampController
    @State private var selection: String?
    @State private var editing: ResourceEdit?

    private var resources: [Resource] { controller.service.claims.resources }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Resources").font(.headline)
                    Text("What agents and the person take turns with. An agent asks for one by its short name.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                addMenu
            }
            List(selection: $selection) {
                ForEach(resources) { resource in
                    ResourceRow(resource: resource, now: controller.service.now) { action in
                        perform(action, on: resource.key)
                    }
                    .tag(resource.key)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            .contextMenu(forSelectionType: String.self) { keys in
                if let key = keys.first {
                    ResourceRowMenuItems { perform($0, on: key) }
                }
            } primaryAction: { keys in
                if let key = keys.first { edit(key) }
            }
            .overlay {
                if resources.isEmpty {
                    Text("No resources. Add one with Add Resource.").foregroundStyle(.secondary)
                }
            }
            Text("While others wait, an agent keeps a resource for the time shown, and renews it by asking again. With nobody waiting, it keeps it until it lets go.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .sheet(item: $editing) { edit in
            ResourceEditSheet(edit: edit, list: resources) { saved in
                save(saved, replacing: edit.replacing)
                editing = nil
            } cancel: {
                editing = nil
            }
        }
    }

    private var addMenu: some View {
        Menu("Add Resource") {
            Button("New Resource…") {
                editing = ResourceEdit(
                    resource: Resource(key: "", name: "", covers: "", shows: .white, holdLimitMinutes: 10),
                    replacing: nil)
            }
            Section("Add back a default") {
                ForEach(Resource.defaults) { resource in
                    Button(resource.name) { add(resource) }
                        .disabled(resources.contains { $0.key == resource.key })
                }
            }
        }
        .fixedSize()
    }

    private func perform(_ action: ResourceRowAction, on key: String) {
        switch action {
        case .edit: edit(key)
        case .duplicate:
            guard let resource = resources.first(where: { $0.key == key }) else { return }
            editing = ResourceEdit(resource: resource.duplicate(in: resources), replacing: nil)
        case .remove: remove(key)
        }
    }

    private func edit(_ key: String) {
        guard let resource = resources.first(where: { $0.key == key }) else { return }
        editing = ResourceEdit(resource: resource, replacing: key)
    }

    private func add(_ resource: Resource) {
        var resource = resource
        resource.lastChange = nil
        controller.setResources(resources + [resource])
        selection = resource.key
    }

    /// Takes a resource off the list. Whoever holds it or waits for it hears so on their next
    /// call, as `ResourceClaims.setResources` has it.
    private func remove(_ key: String) {
        controller.setResources(resources.filter { $0.key != key })
        if selection == key { selection = nil }
    }

    /// Saves the sheet. A resource the person changed is theirs again, so the line saying which
    /// agent last changed it goes. A short name the person changed keeps its holders and line,
    /// which carry over to the new one.
    private func save(_ resource: Resource, replacing: String?) {
        var list = resources
        var resource = resource
        if let replacing, let index = list.firstIndex(where: { $0.key == replacing }) {
            if !resource.hasSameSettings(as: list[index]) { resource.lastChange = nil }
            list[index] = resource
        } else {
            resource.lastChange = nil
            list.append(resource)
        }
        let renamed = replacing.flatMap { $0 == resource.key ? nil : [$0: resource.key] } ?? [:]
        controller.setResources(list, renamed: renamed)
        selection = resource.key
    }
}

enum ResourceRowAction {
    case edit, duplicate, remove
}

/// Edit…, Duplicate, and Remove, for the row's ellipsis menu and its context menu.
struct ResourceRowMenuItems: View {
    let perform: (ResourceRowAction) -> Void

    var body: some View {
        Button("Edit…") { perform(.edit) }
        Button("Duplicate") { perform(.duplicate) }
        Divider()
        Button("Remove", role: .destructive) { perform(.remove) }
    }
}

/// One resource in the list: its colour, its name, a grey line with its short name and hold
/// limit, and, when an agent or a script made the last change, a grey line saying which and
/// when, then the ellipsis menu.
struct ResourceRow: View {
    let resource: Resource
    /// For the day in the line saying who last changed it.
    var now: Date = Date()
    let perform: (ResourceRowAction) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: MenuBarDot.swatch(resource.shows))
                .accessibilityLabel(resource.shows.title)
            VStack(alignment: .leading, spacing: 1) {
                Text(resource.name).lineLimit(1)
                Text(resource.settingsDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let change = resource.lastChange {
                    Text(PanelText.lastChange(change, now: now))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                ResourceRowMenuItems(perform: perform)
            } label: {
                Image(systemName: "ellipsis")
                    .accessibilityLabel("Actions for \(resource.name)")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// A resource being edited in the sheet, or a new one when `replacing` is nil.
struct ResourceEdit: Identifiable {
    var resource: Resource
    /// The short name of the row being edited.
    var replacing: String?
    var id: String { replacing ?? "new" }
}

/// The sheet behind Edit…, Duplicate, and New Resource…: every field of one resource. Nothing
/// changes until Save.
struct ResourceEditSheet: View {
    static let width: CGFloat = 480

    let list: [Resource]
    let replacing: String?
    let done: (Resource) -> Void
    let cancel: () -> Void
    @State private var draft: Resource
    /// For a new resource, the short name follows the name until the person types one.
    @State private var keyFollowsName: Bool

    init(edit: ResourceEdit, list: [Resource], done: @escaping (Resource) -> Void, cancel: @escaping () -> Void) {
        self.list = list
        replacing = edit.replacing
        self.done = done
        self.cancel = cancel
        let follows = edit.replacing == nil && edit.resource.key.isEmpty
        var draft = edit.resource
        if follows { draft.key = Resource.suggestedKey(for: draft.name) }
        _draft = State(initialValue: draft)
        _keyFollowsName = State(initialValue: follows)
    }

    private var problem: String? { draft.problem(in: list, replacing: replacing) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(replacing == nil ? "New Resource" : (draft.name.isEmpty ? "Resource" : draft.name))
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.top, 20)
            Form {
                TextField("Name", text: $draft.name)
                    .onChange(of: draft.name) { _, name in
                        if keyFollowsName { draft.key = Resource.suggestedKey(for: name) }
                    }
                LabeledContent("Short name agents pass") {
                    TextField("Short name agents pass", text: Binding(
                        get: { draft.key },
                        set: {
                            keyFollowsName = false
                            draft.key = $0
                        }))
                        .labelsHidden()
                        .font(.body.monospaced())
                }
                TextField("Tell agents", text: $draft.covers, prompt: Text("What holding it covers, in one line"), axis: .vertical)
                    .lineLimit(3...5)
                LookPicker(selection: $draft.shows)
                Picker("Menu bar badge", selection: $draft.symbol) {
                    ForEach(Resource.symbolChoices(keeping: draft.symbol), id: \.self) { symbol in
                        Label(symbol, systemImage: symbol).tag(symbol)
                    }
                }
                .fixedSize()
                SharingPicker(shared: $draft.shared, advised: $draft.advisedHolders)
                LabeledContent("An agent keeps it") {
                    HStack {
                        HoldLimitPicker(selection: $draft.holdLimitMinutes)
                            .labelsHidden()
                            .fixedSize()
                        Text("while others wait").foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.columns)
            .padding(20)
            Divider()
            HStack {
                // Room for the reason Save is off, in every state, so the buttons stay put.
                Text(problem ?? " ")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { done(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil)
            }
            .padding(20)
        }
        .frame(width: Self.width)
    }
}

/// One at a time, or shared with an optional advised number. The advised number's row is
/// always there, turned off for one at a time, so the sheet does not change height.
struct SharingPicker: View {
    @Binding var shared: Bool
    @Binding var advised: Int?

    var body: some View {
        Picker("Agents hold it", selection: $shared) {
            Text("One at a time").tag(false)
            Text("Shared").tag(true)
        }
        .pickerStyle(.radioGroup)
        .horizontalRadioGroupLayout()
        LabeledContent("Advised number") {
            HStack {
                Picker("Advised number", selection: $advised) {
                    ForEach(Resource.advisedHoldersChoices(keeping: advised), id: \.self) { number in
                        Text(number.map { "\($0) at once" } ?? "None").tag(number)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Text(shared ? "advice, not a limit" : "for shared ones only")
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(!shared)
    }
}

/// Red, orange, or white, each with its dot.
struct LookPicker: View {
    @Binding var selection: ResourceLook

    var body: some View {
        Picker("Shows as", selection: $selection) {
            ForEach(ResourceLook.allCases, id: \.self) { look in
                Label {
                    Text(look.title)
                } icon: {
                    Image(nsImage: MenuBarDot.swatch(look))
                }
                .tag(look)
            }
        }
    }
}

/// A number of minutes, or no limit. A value set some other way stays on offer.
struct HoldLimitPicker: View {
    @Binding var selection: Int?

    var body: some View {
        let choices = Resource.holdLimitChoices.contains(selection)
            ? Resource.holdLimitChoices
            : (Resource.holdLimitChoices.compactMap(\.self) + [selection].compactMap(\.self)).sorted().map(Optional.some) + [nil]
        Picker("An agent keeps it", selection: $selection) {
            ForEach(choices, id: \.self) { minutes in
                Text(PanelText.holdLimit(minutes)).tag(minutes)
            }
        }
    }
}
