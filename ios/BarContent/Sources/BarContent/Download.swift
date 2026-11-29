import CryptoKit
import Foundation

public enum DownloadError: Error, CustomStringConvertible {
    case httpStatus(path: String, status: Int)
    case notHTTP(path: String)
    case badRange(path: String, contentRange: String?)
    case sizeMismatch(path: String, expected: Int64, got: Int64)
    case hashMismatch(path: String, expected: String, got: String)

    public var description: String {
        switch self {
        case .httpStatus(let p, let s): return "\(p): HTTP \(s)"
        case .notHTTP(let p): return "\(p): not an HTTP response"
        case .badRange(let p, let r): return "\(p): unexpected Content-Range \(r ?? "none")"
        case .sizeMismatch(let p, let e, let g): return "\(p): expected \(e) bytes, got \(g)"
        case .hashMismatch(let p, let e, let g): return "\(p): sha256 \(g), manifest says \(e)"
        }
    }
}

/// Streams one response body onto the end of a partial file and hashes it on the way.
/// URLSession calls it on the session's serial delegate queue; the fields are read by
/// the awaiting task only after the continuation resumes.
final class FileReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let path: String
    let handle: FileHandle
    var hasher: SHA256
    /// Bytes already in the partial file when the request was made.
    var offset: Int64
    var received: Int64 = 0
    var status = 0
    var failure: Error?
    let onBytes: @Sendable (Int64) -> Void
    var continuation: CheckedContinuation<Void, Error>?

    init(path: String, handle: FileHandle, hasher: SHA256, offset: Int64,
         onBytes: @escaping @Sendable (Int64) -> Void) {
        self.path = path
        self.handle = handle
        self.hasher = hasher
        self.offset = offset
        self.onBytes = onBytes
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            failure = DownloadError.notHTTP(path: path)
            completionHandler(.cancel)
            return
        }
        status = http.statusCode
        switch http.statusCode {
        case 206 where offset > 0:
            let cr = http.value(forHTTPHeaderField: "Content-Range")
            guard let cr, cr.hasPrefix("bytes \(offset)-") else {
                failure = DownloadError.badRange(path: path, contentRange: cr)
                completionHandler(.cancel)
                return
            }
        case 200:
            // Server sent the whole file: start the partial again.
            if offset > 0 {
                do {
                    try handle.truncate(atOffset: 0)
                } catch {
                    failure = error
                    completionHandler(.cancel)
                    return
                }
                onBytes(-offset)
                offset = 0
                hasher = SHA256()
            }
        default:
            failure = DownloadError.httpStatus(path: path, status: http.statusCode)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            failure = error
            dataTask.cancel()
            return
        }
        hasher.update(data: data)
        received += Int64(data.count)
        onBytes(Int64(data.count))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let c = continuation
        continuation = nil
        if let failure {
            c?.resume(throwing: failure)
        } else if let error {
            c?.resume(throwing: error)
        } else {
            c?.resume()
        }
    }
}
