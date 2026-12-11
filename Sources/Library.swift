import SwiftUI

struct Snippet: Codable, Identifiable {
    var id = UUID()
    var name: String
    var text: String
}

enum StepKind: String, Codable, CaseIterable {
    case open = "Open URL or path"
    case copy = "Copy text"
}

struct Step: Codable, Identifiable {
    var id = UUID()
    var kind: StepKind = .open
    var value = ""
}

struct Workflow: Codable, Identifiable {
    var id = UUID()
    var name: String
    var steps: [Step]
}

enum LocalLibrary {
    static func decode<T: Decodable>(_ type: T.Type, from data: Data, fallback: T) -> T {
        (try? JSONDecoder().decode(type, from: data)) ?? fallback
    }

    static func openTarget(_ value: String) -> URL? {
        let expanded = (value as NSString).expandingTildeInPath
        if expanded.hasPrefix("/"), FileManager.default.fileExists(atPath: expanded) {
            return URL(fileURLWithPath: expanded)
        }
        guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }
}

struct WorkflowEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var workflow: Workflow
    let save: (Workflow) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit workflow").font(.title2.bold())
            TextField("Workflow name", text: $workflow.name)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($workflow.steps) { $step in
                        HStack {
                            Picker("Action", selection: $step.kind) {
                                ForEach(StepKind.allCases, id: \.self) { Text($0.rawValue) }
                            }.labelsHidden().frame(width: 145)
                            TextField(step.kind == .open ? "https://… or ~/Documents" : "Text to copy", text: $step.value)
                            Button {
                                let id = step.id
                                workflow.steps.removeAll { $0.id == id }
                            } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Remove step")
                        }
                    }
                }
            }.frame(maxHeight: 180)
            Button("Add step", systemImage: "plus") { workflow.steps.append(Step()) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(workflow); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(workflow.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              workflow.steps.isEmpty || workflow.steps.contains {
                        $0.value.isEmpty || ($0.kind == .open && LocalLibrary.openTarget($0.value) == nil)
                    })
            }
        }.padding(24).frame(width: 560, height: 340)
    }
}
