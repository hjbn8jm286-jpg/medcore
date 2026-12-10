import Foundation
import MedCoreCore
enum ExactPublicKnowledgeLinks {
 static func accepts(point:KnowledgePoint, question:Question, sourcePackageID:UUID,
                     sourceEditionID:String?, resolvedEditionID:String?) -> Bool {
  guard point.isPublic,let edition=resolvedEditionID,!edition.isEmpty,
        sourceEditionID==edition,point.editionID==edition,
        question.catalogEditionID==nil || question.catalogEditionID==edition,
        question.packageNamespace==sourcePackageID.uuidString,
        point.textbook==question.textbook,
        point.questionReferences.contains(question.id) else{return false}
  return true
 }
}
