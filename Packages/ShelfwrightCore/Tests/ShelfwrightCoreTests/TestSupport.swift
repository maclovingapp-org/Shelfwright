import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ShelfwrightCore

enum TestImages {
    static func png(width: Int, height: Int, red: CGFloat = 0.6, green: CGFloat = 0.2, blue: CGFloat = 0.2) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = ctx.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }
}

enum TestBooks {
    /// An EPUB laid out like an Adobe ADEPT protected book (rights.xml plus encrypted content).
    static func drmEPUB() throws -> Data {
        var builder = EPUBBuilder(metadata: BookMetadata(title: "Protected Sample", authors: ["Test Author"], language: "en"))
        builder.documents = [.init(path: "text/one.xhtml", xhtml: EPUBBuilder.xhtml(title: "One", body: "<p>Encrypted.</p>"))]
        let base = try ZipArchive(data: builder.build())
        var writer = ZipWriter()
        for e in base.entries { try writer.add(e.path, data: base.read(e), compress: e.path != "mimetype") }
        try writer.add("META-INF/rights.xml", string: "<adept:rights xmlns:adept=\"http://ns.adobe.com/adept\"><adept:licenseToken/></adept:rights>")
        try writer.add("META-INF/encryption.xml", string: """
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
        <enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>
        <KeyInfo xmlns="http://www.w3.org/2000/09/xmldsig#"><resource xmlns="http://ns.adobe.com/adept">urn:uuid:0</resource></KeyInfo>
        <enc:CipherData><enc:CipherReference URI="OEBPS/text/one.xhtml"/></enc:CipherData></enc:EncryptedData></encryption>
        """)
        return writer.finish()
    }
}
