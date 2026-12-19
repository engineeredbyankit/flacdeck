import AppKit
import SwiftUI

/// Get Info on a song: what its file is, where it is, and every tag in it.
struct SongInfoView: View {
    let track: Track
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var info: SongInfo?

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ArtworkView(track: track, size: 64, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.text)
                        .lineLimit(2)
                    Text("\(track.displayArtist) — \(track.displayAlbum)")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                FormatChip(text: track.formatSummary)
            }
            .padding(20)
            Rectangle().fill(palette.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let info {
                        section("File", info.file, palette)
                        if let problem = info.problem {
                            Text(problem)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.secondaryText)
                        } else if info.tags.isEmpty {
                            section("Tags", [SongInfo.Line(id: 0, name: "", value: "This file has no tags.")], palette)
                        } else {
                            section("Tags", info.tags, palette)
                        }
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(palette.line).frame(height: 1)
            HStack(spacing: 10) {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([track.url])
                }
                .disabled(!library.isAvailable(track))
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(track.filePath, forType: .string)
                }
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .songTint()
            }
            .quietTint()
            .padding(16)
        }
        .frame(width: 540, height: 600)
        .task(id: track.path) {
            info = await SongInfo.load(track)
        }
    }

    private func section(_ title: String, _ lines: [SongInfo.Line], _ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(palette.text)
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(lines) { line in
                    GridRow {
                        Text(line.name)
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 130, alignment: .trailing)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                        Text(line.value)
                            .foregroundStyle(palette.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .font(.system(size: 12))
        }
    }
}
