import HDJanitorCore
import SwiftUI

/// What to scan: the scope, the chosen folders, and the unused period.
struct ScanControls: View {
    @Environment(ScanModel.self) private var model
    @State private var isChoosingFolders = false

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Group {
                    Picker("Scope", selection: $model.scope) {
                        ForEach(ScopeChoice.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()

                    HStack {
                        Text("Unused for at least")
                        TextField("Days unused", value: $model.unusedAfterDays, format: .number)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 56)
                        Text("days")
                    }
                }
                .disabled(model.isScanning)

                Spacer()

                // Outside the disabled group, so Cancel works while a scan runs.
                ScanButton()
                    .labelStyle(.titleAndIcon)
            }

            HStack {
                Text(model.scope.explanation)
                    .foregroundStyle(.secondary)
                if model.scope == .folders {
                    Text(folderList)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folderList)
                    Button("Choose…", action: chooseFolders)
                        .disabled(model.isScanning)
                }
                Spacer()
            }

            ScanProgressView()
        }
        .padding(12)
        .fileImporter(isPresented: $isChoosingFolders, allowedContentTypes: [.folder], allowsMultipleSelection: true, onCompletion: didChoose)
    }

    private var folderList: String {
        model.folders.isEmpty ? "No folder chosen." : model.folders.map { displayPath($0) }.formatted(.list(type: .and))
    }

    private func chooseFolders() {
        isChoosingFolders = true
    }

    private func didChoose(_ result: Result<[URL], any Error>) {
        if case .success(let urls) = result, !urls.isEmpty { model.folders = urls }
    }
}
