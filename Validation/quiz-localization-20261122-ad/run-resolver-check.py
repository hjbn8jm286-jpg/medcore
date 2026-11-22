import hashlib, json, pathlib, re, subprocess, sys, tempfile
out=pathlib.Path(__file__).resolve().parent
root=out.parent/'difficulty-audit-20261122/release-candidate-20261122/catalog-difficulty-stage'
m=root/'Sources/MedCore'
c=root/'Sources/MedCoreCore'
def read(p): return p.read_text()
store=read(c/'Store.swift')
question=store[store.index('public struct Question:'):store.index('// All database work')]
loc=read(c/'LocalizedQuestion.swift').replace('import Foundation','')
link=read(m/'VerifiedTextbookLinks.swift')
fp=link[link.index('    static func hash('):link.index('    static func match(')]
resolver=read(m/'ReviewedQuizLocalizations.swift').replace('import MedCoreCore','')
main=read(out/'Verify.swift').replace('import MedCoreCore','').replace('@testable import MedCore','').replace('@_cdecl("quiz_qa_main")\n','')
main=main.replace('func verifyMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32 {','func verifyMain() -> Int32 {').replace('String(cString: argv[1]!)','CommandLine.arguments[1]')
fixtures={}
for name in ('Batch28TextbookLinks.swift','ExpandedTextbookLinks.swift','VerifiedTextbookLinks.swift','Batch30TextbookLinks.swift'):
    for ident,fingerprint,edition in re.findall(r'questionID:"([^"]+:(?:241|242|243|244|245|246|247|248|249|251|252|253|254|255|257|258|259|262|263|268|269))",questionHash:"([0-9a-f]+)",edition:"(\d+)"',read(m/name)):
        fixtures.setdefault(ident,[]).append((fingerprint,edition))
fixtures.update(json.loads(read(out/'resolver-correction-anchors.json')))
assert len(fixtures)==83
def swift_anchors(vals):
    return ",".join('.init(edition: "{}", questionHash: "{}")'.format(e,h) for h,e in vals)
baked="\n".join('"{}": [{}],'.format(key,swift_anchors(vals)) for key,vals in fixtures.items())
support='''
import Foundation
import CryptoKit
enum CryptoService {
    static func sha256(_ data: Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
}
enum LocalIllustratedTextbook {
    static let edition = "9787524703235"
    static func digest(_ data: Data) -> String { CryptoService.sha256(data) }
}
enum LocalTextbookOriginal { static let edition = "9787524700302" }
enum CuratedTCMTranslation {
    static func contentDigest(_ q: Question) -> String { preconditionFailure("not part of no-rubric fixture") }
}
struct Anchor { let edition: String; let questionHash: String; var automaticCandidate: Bool? = nil }
enum TextbookEvidenceRegistry {
    static let fixtures: [String:[Anchor]] = [
''' + baked + '''
    ]
    static func links(for q: Question) -> [Anchor] { fixtures[q.id] ?? [] }
}
enum VerifiedTextbookLinks {
''' + fp + '\n}\n'
with tempfile.TemporaryDirectory() as tmp:
    p=pathlib.Path(tmp)/'main.swift'
    p.write_text(support+question+loc+resolver+main+'\nexit(verifyMain())\n')
    exe=p.with_suffix('')
    subprocess.run(['swiftc',str(p),'-o',str(exe)],check=True)
    subprocess.run([str(exe),str(out)],check=True)
