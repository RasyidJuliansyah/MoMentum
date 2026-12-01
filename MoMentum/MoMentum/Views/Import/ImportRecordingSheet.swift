import SwiftUI

/// Layar 17 Impor rekaman: file sudah disalin ke MoMentum, tinggal mengisi konteks lalu memproses.
/// Pemutar di kartu file menyusul bersama pemutar audio (T2).
struct ImportRecordingSheet: View {
    let fileName: String
    let subtitle: String
    let initialDraft: MeetingContextDraft
    let onSave: (MeetingContextDraft, _ processNow: Bool) -> Void
    let onCancel: () -> Void

    @State private var draft = MeetingContextDraft()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                fileCard
                MeetingContextForm(draft: $draft)
                VStack(spacing: MSpace.sm) {
                    Button {
                        onSave(draft, true)
                    } label: {
                        Label("Simpan & proses", systemImage: "sparkles")
                    }
                    .buttonStyle(.primaryCapsule)
                    Button("Simpan saja, proses nanti") { onSave(draft, false) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MColor.brand700)
                        .frame(minHeight: 44)
                }
                .padding(.top, MSpace.xs)
            }
            .padding(MSpace.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .background(MColor.n0)
        .onAppear { draft = initialDraft }
        .presentationDetents([.large])
        .presentationCornerRadius(MRadius.xl)
        .interactiveDismissDisabled()
    }

    private var header: some View {
        HStack {
            Text("Impor rekaman")
                .font(.title2.weight(.semibold))
                .foregroundStyle(MColor.n900)
            Spacer()
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MColor.n900)
                    .frame(width: 36, height: 36)
                    .background(MColor.n100, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Batalkan impor")
        }
    }

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: MSpace.sm) {
            HStack(spacing: MSpace.sm) {
                Image(systemName: "waveform")
                    .font(.title3)
                    .foregroundStyle(MColor.brand700)
                    .frame(width: 52, height: 52)
                    .background(MColor.brand100, in: .rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 2) {
                    Text(fileName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MColor.n900)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(MColor.n600)
                }
                Spacer(minLength: 0)
            }
            Label("File siap diproses", systemImage: "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MColor.success)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(MColor.successBg, in: .capsule)
            Text("File disalin ke MoMentum. File asli di Files tidak diubah.")
                .font(.caption)
                .foregroundStyle(MColor.n600)
        }
        .padding(MSpace.sm)
        .background(MColor.n50, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(MColor.n200))
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        ImportRecordingSheet(
            fileName: "Weekly Sync 24 Nov.m4a",
            subtitle: "1j 58m • 112 MB",
            initialDraft: MeetingContextDraft(title: "Weekly Sync 24 Nov", terms: ["Skolla", "PRD", "OKR"]),
            onSave: { _, _ in },
            onCancel: {}
        )
    }
}
