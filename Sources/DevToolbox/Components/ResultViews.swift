import SwiftUI
import UniformTypeIdentifiers

// MARK: - Option bar

/// A tool's controls, rendered as a card at the top of the content area.
/// Kept out of the system toolbar so nothing lives in the top-right corner.
struct OptionBar<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 12) {
            content()
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.paneBase, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }
}

/// Small label + value pair used in stat rows.
struct StatChip: View {
    let label: String
    let value: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(.tertiary)
            Text(value)
                .fontWeight(.medium)
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Theme.hoverFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Compact, consistent error/status banner. Tools should show parse and
/// validation failures here instead of stuffing an "✗" line into output.
struct InlineError: View {
    let message: String
    var tint: Color = .orange

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
            Text(message)
                .font(.system(size: 11))
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - Result table

/// Structured, copyable output. Replaces "dump everything into a text box".
struct ResultTable: View {
    let headers: [String]
    let rows: [[String]]
    /// When the table sits inside a `PaneBox`, the pane already draws the card.
    var embedded: Bool = false
    var emptyMessage: String = "没有结果"
    /// Adds a copy button to each row; the last column is treated as the value.
    var rowCopy: Bool = false
    var rowCopyHelp: String = "复制此值"
    /// Set false when the surrounding pane already provides a title.
    var showHeaders: Bool = true
    /// Show complete cell text and let rows grow instead of truncating.
    var fullText: Bool = false
    /// Stretch to the height the parent offers instead of hugging the row
    /// count. Used on pages where the table is the only body content and a
    /// short result would otherwise leave the card floating at the top.
    var fillHeight: Bool = false

    @State private var hoveredRow: Int?

    private var tsv: String {
        ([headers] + rows)
            .map { $0.map(Self.escapeTSV).joined(separator: "\t") }
            .joined(separator: "\n")
    }

    private var csv: String {
        ([headers] + rows)
            .map { $0.map(Self.escapeCSV).joined(separator: ",") }
            .joined(separator: "\n")
    }

    private static func escapeTSV(_ value: String) -> String {
        guard value.contains(where: { $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\"" }) else {
            return value
        }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func escapeCSV(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\n" || $0 == "\r" || $0 == "\"" }) else {
            return value
        }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    var body: some View {
        Group {
            if embedded {
                tableBody
            } else {
                VStack(spacing: 0) {
                    tableBody
                        .background(Theme.paneBase)
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        CopyButton(value: tsv, help: "复制为 TSV", title: "复制 TSV")
                        ActionButton(symbol: "tablecells", title: "复制 CSV", help: "复制为 CSV") {
                            copyToPasteboard(csv)
                        }
                    }
                    .frame(height: 30)
                    .padding(.horizontal, 6)
                    .background(
                        ZStack {
                            Theme.paneBase
                            Theme.paneFooterFill
                        }
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            }
        }
        .frame(
            maxWidth: fillHeight ? .infinity : nil,
            maxHeight: fillHeight ? .infinity : preferredMaxHeight,
            alignment: .top
        )
    }

    /// Standalone tables size to their content instead of stretching to the
    /// bottom of the page; embedded ones and `fillHeight` tables take whatever
    /// space the parent offers.
    private var preferredMaxHeight: CGFloat? {
        guard !embedded else { return nil }
        // 表头约 22pt、每行 23pt、底部复制栏 26pt。原来只加了 32，
        // 5 行时算出 147pt，实际需要 165pt，「有效位」那行会被裁掉。
        let needed = CGFloat(rows.count) * 23 + 50
        return max(132, needed)
    }

    private var tableBody: some View {
        VStack(spacing: 0) {
            if showHeaders {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        MicroLabel(text: header)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 10)
                    }
                    if rowCopy {
                        Spacer(minLength: 26)
                            .frame(width: 26)
                    }
                }
                .padding(.vertical, 5)
                .padding(.trailing, (embedded ? 10 : 26) + (rowCopy ? 24 : 0))
                .background(Theme.subtleFill)

                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1)
            }

            if rows.isEmpty {
                // Centre the placeholder only when the card is actually tall.
                // Flexible `Spacer`s here made `fixedSize` panes (the HMAC card
                // on the hash page) claim far more height than their content and
                // overflow the window edge.
                Text(emptyMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: fillHeight ? .infinity : nil)
                    .padding(.vertical, fillHeight ? 0 : 26)
            } else if fullText {
                rowsBody
            } else {
                ScrollView { rowsBody }
            }
        }
    }

    private var rowsBody: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Group {
                            if fullText {
                                Text(cell)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text(cell)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 10)
                        .padding(.trailing, 4)
                        .padding(.vertical, 4)
                    }
                    if rowCopy {
                        CopyButton(value: row.last ?? "", help: rowCopyHelp)
                            .frame(width: 24)
                    }
                }
                .background(
                    hoveredRow == index
                        ? Theme.hoverFill
                        : (index.isMultiple(of: 2) ? Color.clear : Theme.subtleFill.opacity(0.6))
                )
                .onHover { hovering in
                    hoveredRow = hovering ? index : (hoveredRow == index ? nil : hoveredRow)
                }

                if index < rows.count - 1 {
                    Rectangle()
                        .fill(Theme.hairline.opacity(0.6))
                        .frame(height: 1)
                }
            }
        }
    }
}

// MARK: - File drop

/// A drop target that also supports click-to-browse.
struct FileDropZone: View {
    let prompt: String
    let allowedTypes: [UTType]
    let onPick: (URL) -> Void

    @State private var isTargeted = false
    @State private var showImporter = false

    var body: some View {
        Button {
            showImporter = true
        } label: {
            VStack(spacing: 7) {
                Image(systemName: isTargeted ? "arrow.down.doc.fill" : "arrow.down.doc")
                    .font(.system(size: 17, weight: .light))
                Text(isTargeted ? "松手即可载入" : prompt)
                    .font(.system(size: 11))
            }
            .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isTargeted ? Color.accentColor.opacity(0.08) : Theme.subtleFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isTargeted ? Color.accentColor : Theme.hairlineStrong,
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
            )
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { onPick(url) }
            }
            return true
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: allowedTypes,
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                onPick(url)
            }
        }
    }
}
