import DataLabCore
import SwiftUI

/// Shows every old and new file name before anything is renamed.
struct NumberSheet: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        let names = model.songs.map(\.name)
        VStack(alignment: .leading, spacing: 14) {
            Text("Number Files").font(.head(24, .heavy))
            Text("Renames the files on your Mac to match this order.").foregroundStyle(Color.dim)
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(Array(model.songs.enumerated()), id: \.element.id) { index, song in
                        let new = model.numbered(index)
                        HStack(spacing: 12) {
                            Text(song.name).foregroundStyle(Color.dim).lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.right").foregroundStyle(Color.faint).accessibilityLabel("becomes")
                            Text(new).fontWeight(.semibold).foregroundStyle(new == song.name ? Color.dim : .ink)
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            Group {
                                if let found = leadingNumber(song.name, among: names) {
                                    Toggle("Replace old number", isOn: Binding(
                                        get: { song.replaceNumber ?? found.isPlace },
                                        set: { model.setReplaceNumber(song.id, $0) }))
                                        .font(.system(size: 12)).foregroundStyle(Color.dim)
                                }
                            }
                            .frame(width: 150, alignment: .leading)
                        }
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(Color.row, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .frame(height: min(400, Double(model.songs.count) * 39))
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Color.hot) }
            HStack {
                Text("You can undo this afterward.").font(.system(size: 12)).foregroundStyle(Color.dim)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(LabButton()).keyboardShortcut(.cancelAction)
                Button("Rename Files") {
                    do { try model.numberFiles(); dismiss() }
                    catch { problem = error.localizedDescription + " Nothing was renamed." }
                }
                .buttonStyle(LabButton(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13)).padding(22).frame(width: 760)
        .background(Color.panel).foregroundStyle(Color.ink).tint(.accent)
    }
}
