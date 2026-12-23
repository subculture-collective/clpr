import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A video chosen from the photo library, copied where it can be read until it is sent.
struct PickedVideo: Transferable, Equatable {
    let file: URL
    let size: Int

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.file) } importing: { received in
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appending(path: received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(file: copy, size: try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
    }

    func delete() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}

/// A multipart form in a file, so a large video is never held in memory.
struct UploadForm {
    let file: URL
    let contentType: String

    init(video: URL, fields: [(name: String, value: String)]) throws {
        let boundary = "clpr-\(UUID().uuidString)"
        contentType = "multipart/form-data; boundary=\(boundary)"
        file = URL.temporaryDirectory.appending(path: boundary)
        _ = FileManager.default.createFile(atPath: file.path(), contents: nil)
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        func write(_ text: String) throws { try output.write(contentsOf: Data(text.utf8)) }
        for field in fields {
            try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n\(field.value)\r\n")
        }
        let name = video.lastPathComponent.replacing("\"", with: "_")
        let type = UTType(filenameExtension: video.pathExtension)?.preferredMIMEType ?? "video/mp4"
        try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n")
        let input = try FileHandle(forReadingFrom: video)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
        try write("\r\n--\(boundary)--\r\n")
    }
}

/// Reports how much of a request body has been sent, from 0 to 1.
final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let report: @Sendable (Double) -> Void

    init(_ report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        if totalBytesExpectedToSend > 0 { report(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
    }
}

extension APIClient {
    func upload(_ form: UploadForm, progress: @escaping @Sendable (Double) -> Void) async throws -> Submission {
        struct Answer: Decodable { let submission: Submission }
        var request = URLRequest(url: baseURL.appending(path: "submissions/upload"))
        request.httpMethod = "POST"
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        // The server checks and stores the whole video before it answers.
        request.timeoutInterval = 300
        let data = try await authorized { [request] token in
            var request = request
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            do {
                let (data, response) = try await session.upload(
                    for: request, fromFile: form.file, delegate: UploadProgress(progress)
                )
                return try Self.checked(data, response)
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch is URLError {
                throw APIError.offline
            }
        }
        guard let answer = try? JSONDecoder.clpr.decode(Answer.self, from: data) else { throw APIError.invalidResponse }
        return answer.submission
    }
}
