"""Project the Mac UI's catalog metadata without bundling textbook prose or bank rows."""
from pathlib import Path
import subprocess, sys, tempfile
repo=Path(__file__).resolve().parents[2]
core=(repo/'Sources/MedCoreCore/ResourceLibrary.swift').read_text()
catalog=core[core.index('public struct SubjectResourcePlan'):core.index('public struct InstalledResource')]
assert catalog.count('Category(title:')==6
approved=(repo/'Sources/MedCore/ApprovedTextbooks.swift').read_text()
approved=approved[:approved.index('    func chapter(matching raw:')]+ '}\n'
harness=r"""
struct LocalAssets {
    static func read<T:Decodable>(_ name:String,as type:T.Type)->T? {
        try? JSONDecoder().decode(type,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
    }
}
struct Chapter:Encodable {let title:String;let sections:[String]}
struct Edition:Encodable {let label:String;let isbn:String;let id:String;let chapters:[Chapter]}
struct Course:Encodable {let title:String;let displayTitle:String;let editions:[Edition]}
struct Category:Encodable {let title:String;let courses:[Course]}
let groups=SubjectResourcePlan.categories.map { group in
    Category(title:group.title,courses:group.courses.map { course in
        Course(title:course.title,displayTitle:course.displayTitle,editions:(ApprovedTextbook.books[course.title] ?? []).map { e in
            Edition(label:e.editionLabel,isbn:e.isbn,id:e.editionID,chapters:e.chapters.map {Chapter(title:$0.title,sections:$0.sections)})
        })
    })
}
precondition(groups.count==6 && groups.flatMap(\.courses).count==47)
let encoder=JSONEncoder()
encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
FileHandle.standardOutput.write(try encoder.encode(groups))
"""
with tempfile.TemporaryDirectory(prefix="medcore-mac-directory-") as temp:
    src=Path(temp)/'main.swift'
    src.write_text('import Foundation\n'+catalog+approved+harness)
    with Path(sys.argv[1]).open('wb') as result:
        subprocess.run(['swift',str(src),str(repo/'Resources/EditionContents.json')],stdout=result,check=True)
