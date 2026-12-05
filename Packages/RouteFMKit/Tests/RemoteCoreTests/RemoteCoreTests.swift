import Foundation
import Testing
@testable import RemoteCore

@Suite struct S3SignerTests {
    let signer = S3Signer(accessKeyID: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-east-1")
    let date = Date(timeIntervalSince1970: 1_369_353_600) // 2013-05-24T00:00:00Z
    let emptyHash = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    /// AWS documentation example "GET Object".
    @Test func signsGetObject() throws {
        var request = URLRequest(url: URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")!)
        request.setValue("bytes=0-9", forHTTPHeaderField: "Range")
        signer.sign(&request, payloadHash: emptyHash, date: date)
        #expect(request.value(forHTTPHeaderField: "Authorization") ==
            "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
    }

    /// AWS documentation example "GET Bucket (List Objects)".
    @Test func signsListWithQuery() throws {
        var request = URLRequest(url: URL(string: "https://examplebucket.s3.amazonaws.com/?max-keys=2&prefix=J")!)
        signer.sign(&request, payloadHash: emptyHash, date: date)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasSuffix("Signature=34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7") == true)
    }

    @Test func buildsPathStyleURLsEncodedLikeTheSignature() throws {
        var connection = RemoteConnection(name: "r2", kind: .s3)
        connection.endpoint = "https://acc.r2.cloudflarestorage.com"
        connection.bucket = "photos"
        connection.accessKeyID = "id"
        let source = try S3FileSource(connection: connection, secret: RemoteSecret(s3SecretKey: "s"))
        let url = source.url(key: "trip 2024/a+b (1).jpg", query: [URLQueryItem(name: "prefix", value: "trip 2024/")])
        #expect(url.absoluteString == "https://acc.r2.cloudflarestorage.com/photos/trip%202024/a%2Bb%20%281%29.jpg?prefix=trip%202024%2F")
        #expect(S3Signer.canonicalPath(url) == "/photos/trip%202024/a%2Bb%20%281%29.jpg")
        #expect(S3Signer.canonicalQuery(url) == "prefix=trip%202024%2F")
    }
}

@Suite struct ParserTests {
    @Test func parsesS3Listings() {
        let xml = """
        <ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
          <IsTruncated>true</IsTruncated><NextContinuationToken>tok</NextContinuationToken>
          <Contents><Key>trip/</Key><Size>0</Size></Contents>
          <Contents><Key>trip/a.jpg</Key><LastModified>2024-05-01T10:00:00.000Z</LastModified><Size>1234</Size></Contents>
          <CommonPrefixes><Prefix>trip/day1/</Prefix></CommonPrefixes>
        </ListBucketResult>
        """
        let page = S3ListParser.parse(Data(xml.utf8), prefix: "trip/")
        #expect(page.nextToken == "tok")
        #expect(page.items == [
            RemoteItem(name: "day1", path: "trip/day1/", isDirectory: true),
            RemoteItem(name: "a.jpg", path: "trip/a.jpg", isDirectory: false, size: 1234, modified: Date(timeIntervalSince1970: 1_714_557_600)),
        ])
    }

    @Test func parsesWebDAVMultistatus() {
        let xml = """
        <?xml version="1.0"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response><d:href>/dav/files/me/Photos/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
          <d:response><d:href>/dav/files/me/Photos/Trip%202024/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
          <d:response><d:href>/dav/files/me/Photos/a.jpg</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>42</d:getcontentlength><d:getlastmodified>Wed, 01 May 2024 10:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        let base = URL(string: "https://cloud.example.com/dav/files/me/")!
        let items = WebDAVResponseParser.items(from: Data(xml.utf8), folder: base.appending(path: "Photos/"), base: base)
        #expect(items == [
            RemoteItem(name: "a.jpg", path: "Photos/a.jpg", isDirectory: false, size: 42, modified: Date(timeIntervalSince1970: 1_714_557_600)),
            RemoteItem(name: "Trip 2024", path: "Photos/Trip 2024", isDirectory: true),
        ])
    }

    @Test func remotePaths() {
        #expect(RemotePath.parent(of: "/home/me/docs") == "/home/me")
        #expect(RemotePath.parent(of: "/home") == "/")
        #expect(RemotePath.parent(of: "trip/day1/") == "trip/")
        #expect(RemotePath.parent(of: "trip/") == "")
        #expect(RemotePath.parent(of: "Photos/Trip") == "Photos")
        #expect(RemotePath.join("/home/me", "a.txt") == "/home/me/a.txt")
        #expect(RemotePath.join("trip/", "a.jpg") == "trip/a.jpg")
        #expect(RemotePath.join("", "a.jpg") == "a.jpg")
        #expect(RemotePath.name(of: "trip/day1/") == "day1")
    }
}
