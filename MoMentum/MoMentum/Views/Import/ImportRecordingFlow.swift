import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Alur impor dari Beranda: pilih file (Files) → salin dan baca (dengan indikator) → sheet konteks → simpan.
/// Impor gagal tidak meninggalkan apa pun (lihat `AudioImporter`); Batal di sheet menghapus salinannya.
private struct ImportRecordingFlow: ViewModifier {
    @Binding var isPicking: Bool
    var onImported: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(MeetingProcessor.self) private var processor
    @State private var isImporting = false
    @State private var importedMeeting: Meeting?
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    Task { await importFile(url) }
                case .failure(let error):
                    errorMessage = AudioImportError.copyFailed(error.localizedDescription).userMessage
                }
            }
            .overlay {
                if isImporting {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        VStack(spacing: MSpace.sm) {
                            ProgressView()
                            Text("Menyalin rekaman…")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MColor.n900)
                        }
                        .padding(MSpace.lg)
                        .background(MColor.n0, in: .rect(cornerRadius: MRadius.lg))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .sheet(item: $importedMeeting) { meeting in
                ImportRecordingSheet(
                    fileName: meeting.title,
                    subtitle: ImportRecordingSummary.subtitle(
                        duration: meeting.durationSeconds,
                        bytes: ImportRecordingSummary.fileSize(of: meeting)
                    ),
                    initialDraft: MeetingContextDraft(title: meeting.title),
                    onSave: { draft, processNow in save(meeting, draft, processNow: processNow) },
                    onCancel: { cancel(meeting) }
                )
            }
            .alert("Rekaman tidak bisa diimpor", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("Mengerti", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func importFile(_ url: URL) async {
        isImporting = true
        defer { isImporting = false }
        do {
            importedMeeting = try await AudioImporter.importFile(at: url, into: modelContext)
        } catch let error as AudioImportError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = AudioImportError.copyFailed(error.localizedDescription).userMessage
        }
    }

    private func save(_ meeting: Meeting, _ draft: MeetingContextDraft, processNow: Bool) {
        meeting.title = draft.resolvedTitle()
        meeting.agenda = draft.trimmedAgenda
        meeting.glossaryTerms = draft.terms
        try? modelContext.save()
        if processNow {
            meeting.status = .queued
            processor.process(meeting)
        }
        importedMeeting = nil
        onImported()
    }

    private func cancel(_ meeting: Meeting) {
        MeetingDeleter.delete(meeting, in: modelContext)
        importedMeeting = nil
    }
}

extension View {
    /// Pasang alur impor rekaman; `isPicking` membuka pemilih file Files.
    func importsRecording(isPicking: Binding<Bool>, onImported: @escaping () -> Void) -> some View {
        modifier(ImportRecordingFlow(isPicking: isPicking, onImported: onImported))
    }
}
