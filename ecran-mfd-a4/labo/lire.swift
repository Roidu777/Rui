// Lit le texte visible dans des captures d'écran (reconnaissance de caractères de macOS) : lire <image…>
import AppKit
import Vision

for f in CommandLine.arguments.dropFirst() {
    guard let cg = NSImage(contentsOfFile: f)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print(f, ": illisible"); continue }
    let r = VNRecognizeTextRequest()
    r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.recognitionLanguages = ["fr-FR", "en-US"]
    do { try VNImageRequestHandler(cgImage: cg).perform([r]) } catch { print(f, ": erreur", error) }
    print((f as NSString).lastPathComponent, ":", (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | "))
}
