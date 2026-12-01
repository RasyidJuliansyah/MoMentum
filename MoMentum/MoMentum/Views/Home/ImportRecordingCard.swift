import SwiftUI

/// Kartu "Impor rekaman" di Beranda (layar 16): memilih file audio dari Files.
struct ImportRecordingCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: MSpace.sm) {
                Image(systemName: "square.and.arrow.down")
                    .font(.body.weight(.medium))
                    .foregroundStyle(MColor.brand700)
                    .frame(width: 44, height: 44)
                    .background(MColor.brand100, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Impor rekaman")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MColor.n900)
                    Text("Pilih file audio dari Files")
                        .font(.caption)
                        .foregroundStyle(MColor.n600)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(MColor.n400)
            }
            .padding(MSpace.sm)
            .background(MColor.n0.opacity(0.9), in: .rect(cornerRadius: MRadius.lg))
            .overlay(RoundedRectangle(cornerRadius: MRadius.lg).strokeBorder(MColor.n200))
            .contentShape(.rect(cornerRadius: MRadius.lg))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Membuka Files untuk memilih rekaman yang sudah ada")
    }
}

#Preview {
    ImportRecordingCard {}
        .padding()
        .screenBackground(MBackground.deep)
}
