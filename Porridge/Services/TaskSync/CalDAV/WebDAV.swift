import Foundation

// The WebDAV side of CalDAV: requests and responses behind a transport protocol (`URLSessionCalDAVTransport`; tests
// and test runs: `MemoryCalDAVServer`), and the multistatus answers (RFC 4918) read into a small tree.

struct DAVRequest: Hashable, Sendable {
    var method: String
    var url: URL
    var headers: [String: String] = [:]
    var body: Data?
}

struct DAVResponse: Hashable, Sendable {
    var status: Int
    /// Header names in lower case.
    var headers: [String: String] = [:]
    var body = Data()

    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// Why a CalDAV request failed (before any HTTP status could be read, or because of it).
enum CalDAVError: Error, Equatable, Sendable {
    /// The address is not HTTPS.
    case insecure
    /// The server's certificate is not valid.
    case certificate
    /// The server could not be reached (offline, timeout, no such host).
    case offline
    /// User name or password not accepted.
    case unauthorized
    /// No CalDAV service found at the address.
    case noCalDAV
    case notFound
    case conflict
    case server(Int)
    case invalidResponse

    /// As the sync counts it: never a deletion.
    var providerError: TaskProviderError {
        switch self {
        case .unauthorized: .unauthorized
        case .notFound: .notFound
        case .conflict: .conflict
        case .offline, .certificate, .insecure: .offline
        case .noCalDAV: .listGone
        case .server(let code): .server(code)
        case .invalidResponse: .server(0)
        }
    }

    /// What Settings says ("Check Connection").
    var message: String {
        switch self {
        case .insecure: String(localized: "The address must start with https://. Porridge connects only over HTTPS.")
        case .certificate: String(localized: "The server’s certificate is not valid, so Porridge did not connect.")
        case .offline: String(localized: "The server could not be reached. Check the address and your connection.")
        case .unauthorized: String(localized: "The user name or password was not accepted. Use an app password where the server asks for one.")
        case .noCalDAV: String(localized: "No CalDAV calendars were found at this address.")
        case .notFound: String(localized: "The address was not found on the server.")
        case .conflict: String(localized: "The server reported a conflict. Try again.")
        case .server(let code): String(localized: "The server answered with an error (\(code)).")
        case .invalidResponse: String(localized: "The server’s answer could not be read.")
        }
    }
}

/// Sends a WebDAV request. Never follows redirects itself (the client does, HTTPS only).
protocol CalDAVTransport: AnyObject, Sendable {
    func send(_ request: DAVRequest) async throws -> DAVResponse
}

/// The transport over the network: HTTPS only, Basic authentication with the account's app password, no cookies, no
/// cache, no redirects followed (`CalDAVClient` follows them).
final class URLSessionCalDAVTransport: NSObject, CalDAVTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private let authorization: String
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    init(username: String, password: String) {
        authorization = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
    }

    func send(_ request: DAVRequest) async throws -> DAVResponse {
        guard request.url.scheme?.lowercased() == "https" else { throw CalDAVError.insecure }
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.setValue(authorization, forHTTPHeaderField: "Authorization")
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else { throw CalDAVError.invalidResponse }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
            }
            return DAVResponse(status: http.statusCode, headers: headers, body: data)
        } catch let error as URLError {
            throw Self.map(error)
        }
    }

    static func map(_ error: URLError) -> CalDAVError {
        switch error.code {
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired, .secureConnectionFailed:
            .certificate
        case .appTransportSecurityRequiresSecureConnection:
            .insecure
        case .userAuthenticationRequired:
            .unauthorized
        default:
            .offline
        }
    }

    // No redirect is followed by the session: the client decides (HTTPS only, the method kept).
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

// MARK: - XML

/// An XML element of a WebDAV answer: its namespace and local name, its text and children.
final class DAVElement: @unchecked Sendable {
    let namespace: String
    let name: String
    var attributes: [String: String] = [:]
    var text = ""
    var children: [DAVElement] = []

    init(namespace: String, name: String) {
        self.namespace = namespace
        self.name = name
    }

    func child(_ name: String, _ namespace: String = DAV.dav) -> DAVElement? {
        children.first { $0.name == name && $0.namespace == namespace }
    }

    func all(_ name: String, _ namespace: String = DAV.dav) -> [DAVElement] {
        children.filter { $0.name == name && $0.namespace == namespace }
    }

    /// Every descendant of that name, depth first.
    func descendants(_ name: String, _ namespace: String = DAV.dav) -> [DAVElement] {
        children.flatMap { ($0.name == name && $0.namespace == namespace ? [$0] : []) + $0.descendants(name, namespace) }
    }

    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum DAV {
    static let dav = "DAV:"
    static let caldav = "urn:ietf:params:xml:ns:caldav"
    static let calendarServer = "http://calendarserver.org/ns/"
    static let apple = "http://apple.com/ns/ical/"

    /// Reads an XML document into a tree (namespaces resolved); nil when it is not XML.
    static func parse(_ data: Data) -> DAVElement? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse() else { return nil }
        return reader.root
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var root: DAVElement?
        var stack: [DAVElement] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            let element = DAVElement(namespace: namespaceURI ?? "", name: elementName)
            element.attributes = attributes
            if let parent = stack.last { parent.children.append(element) } else { root = element }
            stack.append(element)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            stack.last?.text += String(decoding: CDATABlock, as: UTF8.self)
        }
    }

    /// One `response` of a multistatus: its href, the status of the whole response (a deleted member in a
    /// sync-collection answer), and the properties found (status 200).
    struct Item {
        var href: String
        var status: Int?
        var props: [DAVElement]

        func prop(_ name: String, _ namespace: String = DAV.dav) -> DAVElement? {
            props.first { $0.name == name && $0.namespace == namespace }
        }
    }

    /// The responses of a multistatus document, and its `sync-token` (sync-collection).
    static func multistatus(_ data: Data) -> (items: [Item], syncToken: String?)? {
        guard let root = parse(data), root.name == "multistatus" else { return nil }
        let items: [Item] = root.all("response").compactMap { response in
            guard let href = response.child("href")?.trimmedText else { return nil }
            let status = response.child("status").flatMap { statusCode($0.trimmedText) }
            var props: [DAVElement] = []
            for propstat in response.all("propstat") {
                let code = propstat.child("status").flatMap { statusCode($0.trimmedText) } ?? 200
                guard (200..<300).contains(code), let prop = propstat.child("prop") else { continue }
                props += prop.children
            }
            return Item(href: href, status: status, props: props)
        }
        return (items, root.child("sync-token")?.trimmedText)
    }

    /// 207 from "HTTP/1.1 207 Multi-Status".
    static func statusCode(_ line: String) -> Int? {
        line.split(separator: " ").dropFirst().first.flatMap { Int($0) }
    }

    /// Text escaped for an XML element.
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
