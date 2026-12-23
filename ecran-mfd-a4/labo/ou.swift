// ou <capture.png> <texte> : place du texte dans l'image (centre, en points de l'image), par reconnaissance de caractères.
import AppKit
import Vision
let a = CommandLine.arguments
guard a.count == 3, let i = NSImage(contentsOfFile: a[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { exit(2) }
let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = false
try VNImageRequestHandler(cgImage: i).perform([r])
func net(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { !$0.isWhitespace } }
for o in r.results ?? [] where net(o.topCandidates(1).first?.string ?? "").contains(net(a[2])) {
    print(Int(o.boundingBox.midX * CGFloat(i.width)), Int((1 - o.boundingBox.midY) * CGFloat(i.height))); exit(0)
}
exit(1)
