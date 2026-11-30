import AppKit
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct ChatImageAttachment: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let jpeg: Data
    var sourceByteCount: Int?
    var fileBytes: Int { sourceByteCount ?? jpeg.count }
    var imageURL: String { "data:image/jpeg;base64," + jpeg.base64EncodedString() }
    static let maximumCount = 4
    static let maximumFileBytes = 10_000_000
    static let maximumTotalBytes = 20_000_000
    static func read(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let bytes = values.fileSize, bytes <= maximumFileBytes else {
            throw ChatGPTFailure.message("choose an image smaller than 10 MB.")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= maximumFileBytes, let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048,
                ] as CFDictionary)
        else { throw ChatGPTFailure.message("this file isn’t a supported image.") }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileReadCorruptFile) }
        return Self(id: UUID(), name: url.lastPathComponent, jpeg: output as Data, sourceByteCount: bytes)
    }
}

nonisolated struct ChatDocumentAttachment: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let text: String
    let fileBytes: Int
    static let maximumCharacters = 40_000
    static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "jsonl", "log", "xml", "yaml", "yml", "swift", "js", "jsx", "ts",
        "tsx", "py", "rb", "rs", "go", "c", "h", "cpp", "hpp", "m", "mm", "html", "htm", "css", "sh", "zsh", "sql",
        "toml", "ini", "rtf",
    ]
    static func read(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= ChatImageAttachment.maximumFileBytes
        else {
            throw ChatGPTFailure.message("each attachment must be a regular file no larger than 10 MB.")
        }
        let ext = url.pathExtension.lowercased()
        guard ext == "pdf" || textExtensions.contains(ext) else {
            throw ChatGPTFailure.message("unsupported file. attach an image, PDF, plain text or code file.")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= ChatImageAttachment.maximumFileBytes else {
            throw ChatGPTFailure.message("each attachment must be no larger than 10 MB.")
        }
        let text: String
        if ext == "pdf" {
            guard let document = PDFDocument(data: data), !document.isLocked else {
                throw ChatGPTFailure.message("this PDF can’t be read or is password protected.")
            }
            guard document.pageCount <= 200 else {
                throw ChatGPTFailure.message("attach a PDF with no more than 200 pages.")
            }
            var parts: [String] = []
            var count = 0
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                let page = document.page(at: index)?.string ?? ""
                count += page.count
                guard count <= maximumCharacters else {
                    throw ChatGPTFailure.message(
                        "this PDF has too much text. attach an excerpt under 40,000 characters.")
                }
                parts.append(page)
            }
            text = parts.joined(separator: "\n\n")
        } else if ext == "rtf" {
            guard let rich = NSAttributedString(rtf: data, documentAttributes: nil) else {
                throw ChatGPTFailure.message("this rich text file can’t be read.")
            }
            text = rich.string
        } else {
            guard let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16),
                !decoded.unicodeScalars.contains(where: { $0.value == 0 })
            else { throw ChatGPTFailure.message("this file isn’t supported text. use UTF-8 or UTF-16.") }
            text = decoded
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatGPTFailure.message("this file has no readable text. scanned PDFs need selectable text.")
        }
        guard text.count <= maximumCharacters else {
            throw ChatGPTFailure.message("attach an excerpt under 40,000 characters.")
        }
        return Self(id: UUID(), name: url.lastPathComponent, text: text, fileBytes: data.count)
    }
}

nonisolated struct ChatAttachmentBatch: Sendable {
    let images: [ChatImageAttachment]
    let documents: [ChatDocumentAttachment]
    static func read(
        _ urls: [URL], images: [ChatImageAttachment], documents: [ChatDocumentAttachment], acceptsImages: Bool
    ) throws -> Self {
        guard !urls.isEmpty else { throw ChatGPTFailure.message("this drop doesn’t contain a readable file.") }
        guard images.count + documents.count + urls.count <= ChatImageAttachment.maximumCount else {
            throw ChatGPTFailure.message("attach up to 4 files.")
        }
        var allImages = images
        var allDocuments = documents
        for url in urls {
            try Task.checkCancellation()
            guard url.isFileURL else { throw ChatGPTFailure.message("attach a local file.") }
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                guard acceptsImages else {
                    throw ChatGPTFailure.message("choose an image-capable ChatGPT model before attaching images.")
                }
                allImages.append(try ChatImageAttachment.read(url))
            } else {
                allDocuments.append(try ChatDocumentAttachment.read(url))
            }
            guard
                allImages.reduce(0, { $0 + $1.fileBytes }) + allDocuments.reduce(0, { $0 + $1.fileBytes })
                    <= ChatImageAttachment.maximumTotalBytes
            else { throw ChatGPTFailure.message("attachments must total no more than 20 MB.") }
            guard allDocuments.reduce(0, { $0 + $1.text.count }) <= 80_000 else {
                throw ChatGPTFailure.message("attached text must total no more than 80,000 characters.")
            }
        }
        return Self(images: allImages, documents: allDocuments)
    }
}

@MainActor enum ChatAttachmentImport {
    static func fileURLs(_ providers: [NSItemProvider]) async throws -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            let item = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let url = value as? URL, url.isFileURL {
                        continuation.resume(returning: url)
                    } else if let data = value as? Data, let url = URL(dataRepresentation: data, relativeTo: nil),
                        url.isFileURL
                    {
                        continuation.resume(returning: url)
                    } else {
                        continuation.resume(
                            throwing: ChatGPTFailure.message("this drop doesn’t contain a readable file."))
                    }
                }
            }
            urls.append(item)
        }
        return urls
    }
}

struct ChatToolApprovalView: View {
    let request: ChatToolRequest
    let decide: (PageReadDecision) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(request.kind == "search_web" ? "allow web search?" : "allow site fetch?", systemImage: "network")
                .font(.system(size: 12, weight: .medium))
            Text(request.value).font(.system(size: 12)).textSelection(.enabled).lineLimit(3)
            Text(
                request.kind == "search_web"
                    ? "this query will be sent to web search." : "loaf will read this public page without your cookies."
            )
            .font(.system(size: 10)).foregroundStyle(.secondary)
            ChatApprovalActions(decide: decide)
        }.padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }
}
