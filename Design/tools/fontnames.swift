import CoreText
import Foundation
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor] else { continue }
    for d in descs {
        let font = CTFontCreateWithFontDescriptor(d, 12, nil)
        let ps = CTFontCopyPostScriptName(font) as String
        let fam = CTFontCopyFamilyName(font) as String
        let axes = (CTFontCopyVariationAxes(font) as? [[String: Any]])?.map { "\($0[kCTFontVariationAxisNameKey as String] ?? "") \($0[kCTFontVariationAxisMinimumValueKey as String] ?? "")-\($0[kCTFontVariationAxisMaximumValueKey as String] ?? "")" } ?? []
        let feats = (CTFontCopyFeatures(font) as? [[String: Any]])?.compactMap { $0[kCTFontFeatureTypeNameKey as String] as? String }.prefix(30) ?? []
        print(path.split(separator: "/").last!, "|", ps, "|", fam, "|", axes, "|", feats.joined(separator: ","))
    }
}
