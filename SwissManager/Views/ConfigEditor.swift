import SwiftUI

/// Form editor for a Swiss .ini file driven by a ConfigSpec schema.
/// Unknown keys are preserved and shown under "Other".
struct ConfigEditor: View {
    let spec: ConfigSpec
    @Binding var document: SwissINI

    var body: some View {
        Form {
            ForEach(spec.groups) { group in
                Section {
                    ForEach(group.options) { opt in
                        OptionRow(option: opt, overridesOnly: spec.storesOverridesOnly, value: binding(for: opt))
                    }
                } header: {
                    Label(group.title, systemImage: group.symbol)
                }
            }
            let known = Set(spec.groups.flatMap(\.options).map(\.key))
            let structural: Set<String> = ["ID", "Name", "Comment", "Status"]
            let other = document.keys.filter { !known.contains($0) && !spec.hiddenKeys.contains($0) && !structural.contains($0) }
            if !other.isEmpty {
                Section("Other") {
                    ForEach(other, id: \.self) { key in
                        TextField(key, text: Binding(get: { document[key] ?? "" }, set: { document[key] = $0 }))
                    }
                }
            }
            if spec.storesOverridesOnly {
                Section("Notes") {
                    TextField("Comment", text: Binding(get: { document["Comment"] ?? "" }, set: { document["Comment"] = String($0.prefix(128)) }))
                    TextField("Status", text: Binding(get: { document["Status"] ?? "" }, set: { document["Status"] = String($0.prefix(32)) }))
                }
            }
        }
        .formStyle(.grouped)
    }

    private func binding(for opt: SwissOption) -> Binding<String?> {
        Binding(get: { document[opt.key] }, set: { document[opt.key] = $0 })
    }
}

private struct OptionRow: View {
    let option: SwissOption
    let overridesOnly: Bool
    @Binding var value: String?

    var body: some View {
        HStack {
            if overridesOnly {
                Toggle(isOn: Binding(get: { value != nil }, set: { value = $0 ? (value ?? option.defaultValue) : nil })) {
                    Text(option.label).foregroundStyle(value == nil ? .secondary : .primary)
                }
                .toggleStyle(.checkbox)
                Spacer()
                if value != nil { control } else {
                    Text("Global default").foregroundStyle(.tertiary).font(.callout)
                }
            } else {
                Text(option.label)
                Spacer()
                control
            }
        }
    }

    @ViewBuilder private var control: some View {
        let current = value ?? option.defaultValue
        switch option.kind {
        case .choice(let choices):
            Picker(option.label, selection: Binding(get: { current }, set: { value = $0 })) {
                ForEach(choices + (choices.contains(current) ? [] : [current]), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(maxWidth: 200)
        case .bool:
            Toggle(option.label, isOn: Binding(get: { current == "Yes" }, set: { value = $0 ? "Yes" : "No" }))
                .labelsHidden()
                .toggleStyle(.switch)
        case .number(let range, let signed):
            let n = Int(current.replacingOccurrences(of: "+", with: "")) ?? 0
            HStack(spacing: 4) {
                Text(signed && n >= 0 ? "+\(n)" : "\(n)").monospacedDigit().frame(minWidth: 40, alignment: .trailing)
                Stepper(option.label, value: Binding(get: { n }, set: { v in value = signed && v >= 0 ? "+\(v)" : "\(v)" }), in: range)
                    .labelsHidden()
            }
        case .text:
            TextField(option.label, text: Binding(get: { current }, set: { value = $0 }))
                .labelsHidden()
                .frame(maxWidth: 220)
        }
    }
}

/// Sheet that loads, edits and saves a config file.
struct ConfigEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let subtitle: String
    let url: URL
    let spec: ConfigSpec
    let configID: String
    let gameName: String
    @State private var document = SwissINI()
    @State private var original = SwissINI()
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            ConfigEditor(spec: spec, document: $document)
            if let error {
                Text(error).foregroundStyle(.red).font(.callout).padding(.horizontal)
            }
            HStack {
                Text(url.path).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") { save() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(document == original)
            }
            .padding(16)
        }
        .frame(width: 620, height: 640)
        .onAppear(perform: load)
    }

    private func load() {
        if let doc = try? SwissINI(contentsOf: url) {
            document = doc
        } else {
            document = spec.makeNew(configID, gameName)
        }
        original = document
    }

    private func save() {
        do {
            try document.write(to: url)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
