import AppKit
import MacTallyLampCore
import SwiftUI

/// Settings, Resources: the list as a table, each row's name, colour, and hold limit editable in
/// place, with add, remove, and Edit… under it.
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
            VStack(alignment: .leading, spacing: 3) {
                Text("Resources").font(.headline)
                Text("What agents and the person take turns with. An agent asks for one by its short name.")
                    .foregroundStyle(.secondary)
            }
            Table(resources, selection: $selection) {
                TableColumn("Name") { resource in
                    TextField("Name", text: field(resource.key, \.name))
                        .textFieldStyle(.plain)
                        .labelsHidden()
                }
                TableColumn("Shows as") { resource in
                    LookPicker(selection: field(resource.key, \.shows))
                        .labelsHidden()
                }
                .width(min: 100, ideal: 110, max: 130)
                TableColumn("An agent keeps it") { resource in
                    HoldLimitPicker(selection: field(resource.key, \.holdLimitMinutes))
                        .labelsHidden()
                }
                .width(min: 120, ideal: 130, max: 150)
            }
            .contextMenu(forSelectionType: String.self) { _ in
            } primaryAction: { keys in
                if let key = keys.first { edit(key) }
            }
            .frame(height: 220)
            HStack(spacing: 8) {
                ControlGroup {
                    Menu {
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
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    Button {
                        remove()
                    } label: {
                        Label("Remove", systemImage: "minus")
                    }
                    .disabled(selection == nil)
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                Button("Edit…") { if let selection { edit(selection) } }
                    .disabled(selection == nil)
                Spacer()
            }
            Text("While others wait, an agent keeps a resource for the time shown, and renews it by asking again. With nobody waiting, it keeps it until it lets go.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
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

    /// One field of one row, written back through the controller, which keeps the list.
    private func field<Value>(_ key: String, _ path: WritableKeyPath<Resource, Value>) -> Binding<Value> {
        Binding(
            get: {
                let resource = resources.first { $0.key == key } ?? Resource.defaults[0]
                return resource[keyPath: path]
            },
            set: { value in
                var list = resources
                guard let index = list.firstIndex(where: { $0.key == key }) else { return }
                list[index][keyPath: path] = value
                controller.setResources(list)
            })
    }

    private func edit(_ key: String) {
        guard let resource = resources.first(where: { $0.key == key }) else { return }
        editing = ResourceEdit(resource: resource, replacing: key)
    }

    private func add(_ resource: Resource) {
        controller.setResources(resources + [resource])
        selection = resource.key
    }

    private func remove() {
        guard let selection else { return }
        controller.setResources(resources.filter { $0.key != selection })
        self.selection = nil
    }

    private func save(_ resource: Resource, replacing: String?) {
        var list = resources
        if let replacing, let index = list.firstIndex(where: { $0.key == replacing }) {
            list[index] = resource
        } else {
            list.append(resource)
        }
        controller.setResources(list)
        selection = resource.key
    }
}

/// A resource being edited in the sheet, or a new one when `replacing` is nil.
struct ResourceEdit: Identifiable {
    var resource: Resource
    /// The short name of the row being edited.
    var replacing: String?
    var id: String { replacing ?? "new" }
}

/// The sheet behind Edit… and New Resource…: every field of one resource.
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
                LabeledContent("Agents call it") {
                    TextField("Agents call it", text: Binding(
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
                // Room for the reason Done is off, in every state, so the buttons stay put.
                Text(problem ?? " ")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Done") { done(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil)
            }
            .padding(20)
        }
        .frame(width: Self.width)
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
