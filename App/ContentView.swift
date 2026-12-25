import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct ContentView: View {
    @State private var archive: URL?
    @State private var destination: URL?
    @State private var result: ExtractionResult?
    @State private var errorMessage: String?
    @State private var worker: Task<ExtractionResult, Error>?
    @State private var cancelling = false
    @State private var choosingArchive = false
    @State private var choosingDestination = false
    @State private var dropTargeted = false
    @State private var showingPrivacyPolicy = false

    private let canvas = Color(red: 0.99, green: 0.96, blue: 0.92)
    private let ink = Color(red: 0.19, green: 0.12, blue: 0.20)
    private let muted = Color(red: 0.37, green: 0.29, blue: 0.38)
    private let accent = Color(red: 0.36, green: 0.20, blue: 0.38)

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 25) {
                    header
                    VStack(spacing: 10) {
                        archivePicker
                        destinationPicker
                    }
                    action
                    if let result { success(result) }
                    Button("Try a sample archive", action: selectSample)
                        .buttonStyle(.plain)
                        .foregroundStyle(accent)
                        .disabled(worker != nil)
                        .frame(maxWidth: .infinity)
                    Label("On-device extraction. Free to use.", systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Button("Privacy Policy") { showingPrivacyPolicy = true }
                        .font(.footnote)
                        .buttonStyle(.plain)
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: 430)
                .padding(.horizontal, 24)
                .padding(.vertical, 34)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(canvas.ignoresSafeArea())
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
        .onOpenURL { url in
            if worker == nil { selectArchive(url) }
        }
        .sheet(isPresented: $showingPrivacyPolicy) { privacyPolicy }
        .alert("Extraction unavailable", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: "archivebox")
                .font(.system(size: 29, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .background(accent, in: RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)
                .padding(.bottom, 5)
            Text("RAR Unpack")
                .font(.system(.largeTitle, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Open a RAR archive and save its contents to a folder you choose.")
                .font(.body)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var archivePicker: some View {
        selectionButton(
            "RAR archive",
            detail: archive?.lastPathComponent ?? "Choose a .rar file",
            icon: "doc.zipper",
            highlighted: dropTargeted
        ) { choosingArchive = true }
        .fileImporter(isPresented: $choosingArchive, allowedContentTypes: [rarType]) { selection in
            switch selection {
            case .success(let url): selectArchive(url)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        #if os(macOS)
        .dropDestination(for: URL.self) { urls, _ in
            guard worker == nil, urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            selectArchive(url)
            return url.pathExtension.lowercased() == "rar"
        } isTargeted: { dropTargeted = $0 }
        #endif
    }

    private var destinationPicker: some View {
        selectionButton("Save location", detail: destination?.lastPathComponent ?? "Choose a folder",
                        icon: "folder") { choosingDestination = true }
        .fileImporter(isPresented: $choosingDestination, allowedContentTypes: [.folder]) { selection in
            switch selection {
            case .success(let url):
                destination = url
                result = nil
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    private func selectionButton(_ title: String, detail: String, icon: String,
                                 highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: icon)
                    .font(.title3)
                    .frame(width: 37)
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text(detail).font(.subheadline).foregroundStyle(muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 3)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
            }
            .padding(13)
            .frame(minHeight: 65)
            .background(.white.opacity(highlighted ? 1 : 0.65), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(highlighted ? 0.8 : 0.15)))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(worker != nil)
        .accessibilityElement(children: .combine)
    }

    private var action: some View {
        VStack(spacing: 14) {
            if let worker {
                ProgressView(cancelling ? "Cancelling…" : "Extracting…")
                    .tint(accent)
                    .frame(maxWidth: .infinity)
                Button("Cancel", role: .cancel) {
                    cancelling = true
                    worker.cancel()
                }
                .tint(accent)
                .disabled(cancelling)
            } else {
                Button(action: start) {
                    Label("Extract archive", systemImage: "arrow.down.to.line")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 12))
                .controlSize(.large)
                .tint(accent)
                .disabled(archive == nil || destination == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func success(_ result: ExtractionResult) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Extraction complete", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
            Text("Saved to \(result.folder.lastPathComponent)")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Text("\(result.fileCount) files extracted")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            #if os(macOS)
            Button("Show in Finder") {
                let granted = destination?.startAccessingSecurityScopedResource() ?? false
                defer { if granted { destination?.stopAccessingSecurityScopedResource() } }
                NSWorkspace.shared.activateFileViewerSelecting([result.folder])
            }
            .tint(accent)
            #endif
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }

    private var rarType: UTType {
        UTType(importedAs: "com.rarlab.rar-archive", conformingTo: .archive)
    }

    private var privacyPolicy: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Privacy Policy")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { showingPrivacyPolicy = false }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("RAR Unpack processes archives on your device. The app does not collect personal information, use analytics or advertising, or send your files to us.")
                    Text("You choose the archive and the save location. RAR Unpack uses temporary files during extraction and removes them when extraction finishes, fails, or is cancelled. You can delete the original archive and the extracted files in Finder or Files.")
                    Text("If you choose a cloud-backed location, your storage provider may download or sync files according to its own settings and privacy policy.")
                    if let address = Bundle.main.object(forInfoDictionaryKey: "RARUnpackPrivacyPolicyURL") as? String,
                       let url = URL(string: address), url.scheme == "https", url.host != nil {
                        Link("View privacy policy online", destination: url)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 460, height: 300)
        #endif
    }

    private func selectSample() {
        guard let sample = Bundle.main.url(forResource: "Sample Archive", withExtension: "rar") else {
            errorMessage = "The sample archive is unavailable."
            return
        }
        selectArchive(sample)
    }

    private func selectArchive(_ url: URL) {
        guard url.pathExtension.lowercased() == "rar" else {
            errorMessage = ExtractionError.invalidArchive.localizedDescription
            return
        }
        archive = url
        result = nil
    }

    private func start() {
        guard let archive, let destination, worker == nil else { return }
        result = nil
        let task = Task.detached(priority: .userInitiated) {
            try Extractor.extract(archive: archive, into: destination)
        }
        worker = task
        Task { @MainActor in
            defer {
                worker = nil
                cancelling = false
            }
            do {
                result = try await task.value
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
