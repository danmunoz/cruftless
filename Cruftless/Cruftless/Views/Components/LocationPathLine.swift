import CruftlessCore
import SwiftUI

/// One folder a Detail screen measured.
struct LocationPath: Hashable, Identifiable {
    let url: URL
    /// Where the folder came from, for locations that resolve it from outside configuration.
    let note: String?

    var id: URL {
        url
    }

    init(url: URL, note: String? = nil) {
        self.url = url
        self.note = note
    }

    /// Android roots carry their provenance; other platforms show the path alone.
    init(root: RootSize, platform: DevelopmentPlatform) {
        let provenance = [root.source, root.layout.map { "\($0), volume \(root.volumeIdentifier ?? "unknown")" }]
            .compactMap(\.self)
            .joined(separator: " · ")
        self.init(url: root.url, note: platform == .android && !provenance.isEmpty ? provenance : nil)
    }
}

/// A measured folder's path with Copy and Show in Finder, drawn inside the Detail tier band.
struct LocationPathLine: View {
    let path: LocationPath

    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let note = path.note {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            HStack(spacing: 6) {
                Text(FinderActions.displayPath(path.url))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(RevealTarget.copyablePath(path.url))
                    .frame(maxWidth: .infinity, alignment: .leading)

                copyButton

                Button("Show in Finder") {
                    FinderActions.reveal(path.url)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .font(.system(size: 11, weight: .medium))
                .fixedSize()
            }
        }
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(2))
            didCopy = false
        }
    }

    private var copyButton: some View {
        Button {
            didCopy = FinderActions.copyPath(path.url)
        } label: {
            if didCopy {
                Label("Copied", systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
            } else {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Copy Path")
        .accessibilityLabel(didCopy ? "Path copied" : "Copy path")
    }
}

#if DEBUG
    #Preview("Path line: Derived Data") {
        LocationPathLine(path: LocationPath(url: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Developer/Xcode/DerivedData")))
            .padding()
            .frame(width: PopoverMetrics.width)
    }

    #Preview("Path line: Android root with provenance") {
        LocationPathLine(path: LocationPath(
            url: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Android/sdk"),
            note: "ANDROID_HOME · standard, volume Macintosh HD"
        ))
        .padding()
        .frame(width: PopoverMetrics.width)
    }

    #Preview("Path line: long path truncates in the middle") {
        LocationPathLine(path: LocationPath(
            url: URL(fileURLWithPath: "/Volumes/External Build Disk/Xcode/Custom Derived Data Location/Projects")
        ))
        .padding()
        .frame(width: PopoverMetrics.width)
    }
#endif
