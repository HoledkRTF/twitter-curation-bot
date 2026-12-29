import XCTest
@testable import CurationCore

final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var recordedRequests: [URLRequest] = []
    private static let lock = NSLock()

    static func reset() {
        lock.lock()
        recordedRequests = []
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.recordedRequests.append(request)
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class CurationCoreTests: XCTestCase {
    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    func testOptimizedImageURLAndBaseURLNormalization() {
        let jpg = MediaURLHelper.optimizedImageURL("https://pbs.twimg.com/media/ABC123.jpg", size: "medium")
        XCTAssertTrue(jpg.contains("format=jpg"))
        XCTAssertTrue(jpg.contains("name=medium"))
        XCTAssertFalse(jpg.contains(".jpg?"))

        let base = MediaURLHelper.normalizeBaseURL("my-app.vercel.app/")
        XCTAssertEqual(base?.absoluteString, "https://my-app.vercel.app")

        let proxy = MediaURLHelper.proxyURL(baseURL: base!, target: "https://video.twimg.com/v.mp4")
        XCTAssertEqual(proxy?.host, "my-app.vercel.app")
        XCTAssertEqual(proxy?.path, "/api/proxy")
    }

    func testQueueDecodingAndAuthorHandle() throws {
        let json = """
        {
          "queue": [{
            "tweet_url": "https://x.com/alice/status/42",
            "text": "Hello",
            "type": "video",
            "url": "https://video.twimg.com/42.mp4",
            "width": 720,
            "height": 1280,
            "duration_millis": 65000
          }],
          "stats": { "loved": 3, "skipped": 1 },
          "active_list": "2",
          "totalCount": 1,
          "hasMore": false
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(QueueResponse.self, from: json)
        let item = decoded.queue[0]
        XCTAssertEqual(item.authorHandle, "@alice")
        XCTAssertEqual(item.durationLabel, "1:05")
        XCTAssertEqual(item.resolutionLabel, "720p")
        XCTAssertEqual(decoded.activeList, "2")
    }

    func testActionQueueSerializesFIFOAndAttachesBearerHeader() async {
        let expectation = XCTestExpectation(description: "Two actions recorded")
        var bodies: [String] = []
        MockURLProtocol.handler = { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret-123")
            let bodyData: Data = {
                if let direct = req.httpBody { return direct }
                guard let stream = req.httpBodyStream else { return Data() }
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count > 0 { data.append(buffer, count: count) } else { break }
                }
                return data
            }()
            bodies.append(String(decoding: bodyData, as: UTF8.self))
            if bodies.count == 2 { expectation.fulfill() }
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"success":true,"remainingCount":0}"#.data(using: .utf8)!)
        }

        let client = APIClient(
            baseURL: URL(string: "https://example.com")!,
            apiToken: "secret-123",
            session: makeSession()
        )
        let queue = ActionQueue(client: client)
        await queue.enqueue(action: .like, tweetURL: "https://x.com/a/status/1")
        await queue.enqueue(action: .skip, tweetURL: "https://x.com/a/status/2")
        await queue.waitUntilIdle()
        await fulfillment(of: [expectation], timeout: 2.0)

        XCTAssertEqual(bodies.count, 2)
        XCTAssertTrue(bodies[0].contains("status\\/1") || bodies[0].contains("status/1"))
        XCTAssertTrue(bodies[1].contains("status\\/2") || bodies[1].contains("status/2"))
    }

    func testScrapeStatusDecoding() throws {
        let json = """
        {
          "request": {
            "id": "req-1",
            "list_num": "2",
            "target_count": 30,
            "status": "done",
            "requested_at": "2026-12-30T00:00:00.000Z",
            "updated_at": "2026-12-30T00:00:10.000Z",
            "added": 12,
            "message": "Added 12 new items from List 2"
          },
          "listCounts": { "1": 29, "2": 12 },
          "active_list": "2",
          "totalCount": 41
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ScrapeStatusResponse.self, from: json)
        XCTAssertEqual(decoded.request?.status, "done")
        XCTAssertEqual(decoded.request?.listNum, "2")
        XCTAssertEqual(decoded.request?.added, 12)
        XCTAssertEqual(decoded.listCounts["2"], 12)
    }
}
