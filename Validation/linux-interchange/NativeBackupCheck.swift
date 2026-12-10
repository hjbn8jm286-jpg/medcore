import Foundation
import MedCoreCore
@main struct Check {
 static func main() async throws {
  let a=CommandLine.arguments
  let store=try Store(directory:URL(fileURLWithPath:a[1]))
  let file=URL(fileURLWithPath:a[2])
  if a[3]=="template"{ try await store.writePersonalBackup(to:file);return }
  if a[3]=="seed"{try await store.saveAnnotation("fixture-question",value:.init(note:"Mac 原始备注",favorite:true));try await store.writePersonalBackup(to:file);return}
  try await store.restorePersonalBackup(from:file)
  let result=try await store.annotation("fixture-question")
  guard result.note=="Linux 修改备注",result.favorite else {throw CocoaError(.fileReadCorruptFile)}
  print("Mac 原生恢复验证通过")
 }
}
