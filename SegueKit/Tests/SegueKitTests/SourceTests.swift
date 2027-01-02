import CoreImage
import Foundation
import Testing
@testable import SegueKit

private func stubbed() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    StubProtocol.requests = []
    return URLSession(configuration: configuration)
}

extension SourceTests {
    @Suite(.serialized) struct WebTests {
        let session = stubbed()

        @Test func asksForFilesByEscapedNameAndSignsInOnlyIfThereIsAName() async throws {
            StubProtocol.answer = { _ in (200, "music") }
            let open = WebClient(address: try #require(WebAddress("music.example/mine/")), session: session)
            let file = try await open.download("A/1 what? #1.mp3")
            #expect(try String(contentsOf: file, encoding: .utf8) == "music")
            let closed = WebClient(address: try #require(WebAddress("music.example", user: "id", password: "secret")), session: session)
            _ = try await closed.download("a.mp3")
            #expect(StubProtocol.requests[0].url?.absoluteString == "https://music.example/mine/A/1%20what%3F%20%231.mp3")
            #expect(StubProtocol.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
            #expect(StubProtocol.requests[1].value(forHTTPHeaderField: "Authorization") == "Basic aWQ6c2VjcmV0")
        }

        @Test func saysWhatWentWrong() async throws {
            let client = WebClient(address: try #require(WebAddress("music.example")), session: session)
            for (status, error) in [(401, SourceError.badCredentials), (403, .refused("forbidden")), (404, .notFound("a")), (500, .status(500))] {
                StubProtocol.answer = { _ in (status, "") }
                await #expect(throws: error) { try await client.download("a") }
            }
            StubProtocol.answer = { _ in (404, "") }
            await #expect(throws: LibraryStore.Failure.notPublished) { try await client.connect() }
        }

        @Test func makesSenseOfAnAddressHoweverItIsTyped() {
            #expect(WebAddress(" Music.Example/a%20b/?x#y ")?.url.absoluteString == "https://music.example/a%20b")
            #expect(WebAddress("http://nas.local:8080/")?.url.absoluteString == "http://nas.local:8080")
            #expect(WebAddress("https://me:pw@music.example/a") == WebAddress("music.example/a", user: "me", password: "pw"))
            #expect(WebAddress("") == nil && WebAddress("ftp://music.example") == nil && WebAddress("https://") == nil)
        }

        @Test func knowsWhenAnyoneCouldListen() async throws {
            let address = Source.web(try #require(WebAddress("music.example", user: "me", password: "pw")))
            // Whatever it was given, it never asked for it.
            StubProtocol.answer = { _ in (200, "{}") }
            #expect(await address.isOpenToAnyone(session: session))
            #expect(StubProtocol.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(await !Source.web(try #require(WebAddress("http://192.168.1.5"))).isOpenToAnyone(session: session))
            #expect(await !Source.demo.isOpenToAnyone(session: session))
            StubProtocol.answer = { _ in (200, "<html>Sign in</html>") }
            #expect(await !address.isOpenToAnyone(session: session))
            StubProtocol.answer = { _ in (401, "") }
            #expect(await !address.isOpenToAnyone(session: session))
        }

        @Test func knowsWhenABackblazeBucketIsPublic() async {
            let source = Source.backblaze(B2Credentials(keyID: "id", applicationKey: "key"))
            func answer(_ status: Int) -> @Sendable (URLRequest) -> (Int, String) {
                { request in
                    guard request.url?.path().hasSuffix("b2_authorize_account") == true else { return (status, "{}") }
                    return (200, #"{"authorizationToken":"t","apiInfo":{"storageApi":{"downloadUrl":"https://f1.example","bucketName":"my music"}}}"#)
                }
            }
            StubProtocol.answer = answer(200)
            #expect(await source.isOpenToAnyone(session: session))
            #expect(StubProtocol.requests.last?.url?.absoluteString == "https://f1.example/file/my%20music/.segue/manifest.json")
            #expect(StubProtocol.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
            StubProtocol.answer = answer(401)
            #expect(await !source.isOpenToAnyone(session: session))
        }

        @Test func tellsHomeFromTheInternet() {
            for host in ["nas", "nas.local", "10.0.0.1", "172.20.1.1", "127.0.0.1", "[::1]", "fd00::1"] { #expect(Source.isAtHome(host)) }
            for host in ["music.example", "172.32.1.1", "8.8.8.8", "2001:db8::1", "10.example.com"] { #expect(!Source.isAtHome(host)) }
        }

        @Test func readsTheLinkInACode() throws {
            func source(_ text: String) throws -> Source? { Source(link: try #require(URL(string: text))) }
            #expect(try source("segue://source?kind=backblaze&id=005abc&key=K005%2Fa%2Bb")
                == .backblaze(B2Credentials(keyID: "005abc", applicationKey: "K005/a+b")))
            #expect(try source("segue://source?kind=web&address=https%3A%2F%2Foldpc.tail1.ts.net&user=me&password=a%20b%26c")
                == .web(try #require(WebAddress("oldpc.tail1.ts.net", user: "me", password: "a b&c"))))
            #expect(try source("segue://source?kind=web&address=music.example") == .web(try #require(WebAddress("music.example"))))
            #expect(try source("segue://source?kind=s3&server=s3.example&bucket=music&id=a&key=b%2Fc")
                == .s3(try #require(S3Bucket(server: "s3.example", name: "music", keyID: "a", secret: "b/c"))))
            for text in ["segue://source?kind=web&address=ftp%3A%2F%2Fa", "segue://source?kind=web&address=", "segue://source?kind=demo",
                         "segue://source?kind=s3&server=s3.example&bucket=music&id=a", "segue://source?kind=backblaze&id=005abc", "segue://source?kind=backblaze&id=&key=a", "segue://source?kind=web&id=a&key=b",
                         "segue://play?kind=backblaze&id=a&key=b", "https://source?kind=backblaze&id=a&key=b", "segue://source"] {
                #expect(try source(text) == nil)
            }
        }

        /// By way of the picture, as a camera would.
        @Test func anotherDeviceCanReadItsCode() throws {
            let awkward = "a+b/c&d=e #%é🎵"
            let sources: [Source] = [
                .backblaze(B2Credentials(keyID: "005abc", applicationKey: awkward)),
                .s3(try #require(S3Bucket(server: "https://s3.example:9000/a%20b", region: "eu-west-1", name: "my music", keyID: "id", secret: awkward))),
                .web(try #require(WebAddress("http://nas.local:8080/a%20b", user: "me", password: awkward))),
                .web(try #require(WebAddress("music.example"))),
            ]
            let reader = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
            for source in sources {
                let code = try #require(source.code)
                let large = CIImage(cgImage: code).samplingNearest().transformed(by: CGAffineTransform(scaleX: 8, y: 8))
                let read = reader.features(in: large).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
                #expect(read == [source.link?.absoluteString])
                let text = try #require(read.first)
                #expect(Source(link: try #require(URL(string: text))) == source)
            }
            #expect(Source.demo.link == nil && Source.demo.code == nil)
        }

        @Test func isTheSameCollectionWhateverThePassword() throws {
            func id(_ text: String, _ password: String) throws -> String { Source.web(try #require(WebAddress(text, password: password))).id }
            #expect(try id("music.example/a", "1") == id("https://music.example/a/", "2"))
            #expect(try id("music.example/a", "1") != id("music.example/b", "1"))
        }
    }

    @Suite(.serialized) struct S3Tests {
        let session = stubbed()
        let bucket = S3Bucket(server: "s3.example", name: "music", keyID: "AKIAIOSFODNN7EXAMPLE",
                              secret: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")!

        /// The example Amazon gives of getting an object.
        @Test func signsAsAmazonDoes() throws {
            let request = S3Client(bucket: bucket).signed(try #require(URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")),
                                                          at: Date(timeIntervalSince1970: 1_369_353_600), headers: ["range": "bytes=0-9"])
            #expect(request.value(forHTTPHeaderField: "Authorization") == "AWS4-HMAC-SHA256 "
                + "Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request,"
                + "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date,"
                + "Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
        }

        @Test func asksForFilesInTheBucket() async throws {
            StubProtocol.answer = { _ in (200, "music") }
            _ = try await S3Client(bucket: bucket, session: session).download("A/1 what?.mp3")
            #expect(StubProtocol.requests[0].url?.absoluteString == "https://s3.example/music/A/1%20what%3F.mp3")
        }

        @Test func saysWhatWentWrong() async {
            let client = S3Client(bucket: bucket, session: session)
            for (status, code, error) in [(403, "SignatureDoesNotMatch", SourceError.badCredentials), (403, "AccessDenied", .refused("why")),
                                          (404, "NoSuchKey", .notFound("a")), (404, "NoSuchBucket", .refused("why")),
                                          (400, "AuthorizationHeaderMalformed", .refused("why")), (503, "SlowDown", .status(503))] {
                StubProtocol.answer = { _ in (status, "<Error><Code>\(code)</Code><Message>why</Message></Error>") }
                await #expect(throws: error) { try await client.download("a") }
            }
        }
    }
}
