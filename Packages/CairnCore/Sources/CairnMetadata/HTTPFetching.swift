import Foundation

/// Errors raised by metadata lookup, cover caching, and HTTP transport.
public enum MetadataError: Error, Equatable, Sendable {
    case invalidURL(String)
    case invalidResponse
    case httpStatus(Int)
    case decodingFailed(String)
    case emptyImageData
}

/// Protocol seam for HTTP requests so metadata clients and caches remain offline-testable.
public protocol HTTPFetching: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Default `URLSession`-backed HTTP fetcher.
public struct URLSessionHTTPFetcher: HTTPFetching, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MetadataError.invalidResponse
        }
        return (data, http)
    }
}
