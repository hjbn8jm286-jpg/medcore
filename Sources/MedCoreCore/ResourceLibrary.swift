import Foundation
import CSQLite

public struct SubjectResourcePlan: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let minimumQuestionsPerEdition: Int64
    public static let editionMinimum: Int64 = 100_000
    public struct Category: Identifiable, Sendable {
        public let title: String
        public let courses: [SubjectResourcePlan]
        public var id: String { title }
    }
    public let displayTitle: String
    public let aliases: [String]

    public var clinicalGroup: String? {
        switch id {
        case "tcm-internal-medicine", "tcm-surgery", "tcm-gynecology", "tcm-pediatrics", "tcm-orthopedics", "acupuncture", "tuina": "综合临床课程"
        case "meridians-acupoints", "needling-moxibustion", "acupuncture-therapeutics", "experimental-acupuncture", "acupuncture-schools", "acupuncture-classics": "针灸分科"
        case "tuina-techniques", "tuina-exercises", "tuina-therapeutics", "pediatric-tuina": "推拿分科"
        case "acupoint-anatomy", "neurological-localization", "acupotomy", "tcm-exercises": "配套备查学科"
        default: nil
        }
    }

    private init(_ id: String, _ title: String, displayTitle: String? = nil, aliases: [String] = []) {
        self.id = id
        self.title = title
        self.displayTitle = displayTitle ?? title
        self.aliases = aliases
        minimumQuestionsPerEdition = Self.editionMinimum
    }

    public static let categories: [Category] = [
        Category(title: "中医基础学科", courses: [
            .init("tcm-foundations", "中医基础理论"),
            .init("tcm-diagnostics", "中医诊断学"),
            .init("chinese-materia-medica", "中药学"),
            .init("formulas", "方剂学"),
        ]),
        Category(title: "中医经典学科", courses: [
            .init("huangdi-neijing", "黄帝内经", displayTitle: "内经选读"),
            .init("shanghan-lun", "伤寒论", displayTitle: "伤寒论选读"),
            .init("jingui-yaolue", "金匮要略"),
            .init("wenbing", "温病学"),
        ]),
        Category(title: "中医临床学科", courses: [
            .init("tcm-internal-medicine", "中医内科学"),
            .init("tcm-surgery", "中医外科学"),
            .init("tcm-gynecology", "中医妇科学"),
            .init("tcm-pediatrics", "中医儿科学"),
            .init("tcm-orthopedics", "中医骨伤学", displayTitle: "中医骨伤科学"),
            .init("acupuncture", "针灸学"),
            .init("tuina", "推拿学"),
            .init("meridians-acupoints", "经络腧穴学"),
            .init("needling-moxibustion", "刺法灸法学"),
            .init("acupuncture-therapeutics", "针灸治疗学"),
            .init("experimental-acupuncture", "实验针灸学"),
            .init("acupuncture-schools", "各家针灸学说", aliases: ["各家针灸推拿学说"]),
            .init("acupuncture-classics", "针灸推拿医籍选读", aliases: ["针推医籍选读", "针灸医籍选读"]),
            .init("tuina-techniques", "推拿手法学"),
            .init("tuina-exercises", "推拿功法学"),
            .init("tuina-therapeutics", "推拿治疗学"),
            .init("pediatric-tuina", "小儿推拿学"),
            .init("acupoint-anatomy", "腧穴解剖学"),
            .init("neurological-localization", "神经定位诊断学"),
            .init("acupotomy", "针刀医学"),
            .init("tcm-exercises", "中医功法学"),
        ]),
        Category(title: "西医基础", courses: [
            .init("anatomy", "人体解剖学"),
            .init("regional-anatomy", "局部解剖学"),
            .init("neuroanatomy", "神经解剖学"),
            .init("histology-embryology", "组织学与胚胎学", displayTitle: "组织胚胎学"),
            .init("physiology", "生理学"),
            .init("biochemistry", "生物化学"),
            .init("pathology", "病理学"),
            .init("pharmacology", "药理学"),
            .init("immunology", "医学免疫学", displayTitle: "免疫学基础与病原生物学（医学免疫学）"),
            .init("diagnostics", "诊断学基础"),
            .init("pathophysiology", "病理生理学"),
            .init("microbiology", "医学微生物学"),
        ]),
        Category(title: "人文、伦理与法规学科", courses: [
            .init("medical-ethics", "医学伦理学"),
            .init("health-law", "卫生法规", displayTitle: "卫生法学"),
        ]),
        Category(title: "西医临床学科", courses: [
            .init("infectious-diseases", "传染病学"),
            .init("imaging", "医学影像学"),
            .init("internal-medicine", "西医内科学"),
            .init("surgery", "西医外科学"),
        ]),
    ]
    public static let builtIn = categories.flatMap(\.courses)
}
public struct InstalledResource: Identifiable, Sendable {
    public let id: UUID
    public let medicallyReviewed: Bool
    public let knowledgeCount: Int64
    public let developmentOnly: Bool
    public let textbookID: UUID
    public var catalogEditionID: String? = nil
    public let subjectTitle: String
    public let displayTitle: String
    public let chapterTitle: String?
    public let questionCount: Int64
    public let version: Int
    public let diskBytes: Int64
    public let fileAvailable: Bool
}
extension Store {
    public func installedResources() throws -> [InstalledResource] {
        var statement: OpaquePointer?; defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT manifest,title,filename FROM installed_packages ORDER BY title", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        var rows: [InstalledResource] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let count = Int(sqlite3_column_bytes(statement, 0))
            guard let blob = sqlite3_column_blob(statement, 0) else { throw PackageError.invalidManifest }
            let manifest = try JSONDecoder().decode(PackageManifest.self, from: Data(bytes: blob, count: count))
            let filename = String(cString: sqlite3_column_text(statement, 2))
            let file = try LocalFiles(root: folder).url(named: filename)
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            rows.append(InstalledResource(id: manifest.packageID, medicallyReviewed: manifest.medicallyReviewed == true, knowledgeCount: manifest.knowledgeCount ?? 0, developmentOnly: manifest.developmentOnly == true, textbookID: manifest.textbookID, catalogEditionID: ApprovedAnatomyEditionScope.resolve(manifest.catalogEditionID, namespace: manifest.packageID.uuidString, developmentOnly: manifest.developmentOnly == true), subjectTitle: manifest.title, displayTitle: String(cString: sqlite3_column_text(statement, 1)), chapterTitle: manifest.chapterTitle, questionCount: manifest.questionCount, version: manifest.contentVersion, diskBytes: (attributes?[.size] as? NSNumber)?.int64Value ?? 0, fileAvailable: attributes != nil))
        }
        return rows
    }
}

extension Store {
    /// Only de-duplicate within the same edition. Factory samples are not public-bank rows.
    public func subjectQuestionCounts() throws -> [String: Int] {
        var catalog: OpaquePointer?
        defer { sqlite3_finalize(catalog) }
        let sql = """
        SELECT json_extract(CAST(manifest AS TEXT),'$.title'),filename,package_id,
               json_extract(CAST(manifest AS TEXT),'$.catalogEditionID'),
               coalesce(json_extract(CAST(manifest AS TEXT),'$.schemaVersion'),1),0
          FROM installed_packages
         WHERE coalesce(json_extract(CAST(manifest AS TEXT),'$.developmentOnly'),0)=0
        UNION ALL SELECT name,filename,NULL,NULL,1,1 FROM packages
        """
        guard sqlite3_prepare_v2(db,sql,-1,&catalog,nil)==SQLITE_OK else {throw StoreError.invalidInput}
        var result=[String:Set<[String]>]()
        func norm(_ text:String)->String {text.precomposedStringWithCompatibilityMapping.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")}
        var status=sqlite3_step(catalog)
        while status==SQLITE_ROW {
            func text(_ col:Int32)->String? {sqlite3_column_text(catalog,col).map{String(cString:$0)}}
            guard let subject=text(0),let filename=text(1) else {throw StoreError.invalidInput}
            let file=try LocalFiles(root:folder).url(named:filename)
            let prototype=sqlite3_column_int(catalog,5)==1
            if FileManager.default.fileExists(atPath:file.path), !(prototype && isUntouchedFactoryDemo(name:subject,source:file)) {
                let edition=ApprovedAnatomyEditionScope.resolve(text(3),namespace:text(2),developmentOnly:false)
                let schema=sqlite3_column_int(catalog,4)
                var bank:OpaquePointer?, q:OpaquePointer?
                defer {sqlite3_finalize(q);sqlite3_close(bank)}
                guard sqlite3_open_v2(file.absoluteString+"?mode=ro",&bank,SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,nil)==SQLITE_OK
                else {throw StoreError.invalidInput}
                try DatabaseMigrations.execute(bank,"PRAGMA trusted_schema=OFF")
                let request="SELECT prompt,options,"+(schema>=2 ? "json_extract(payload,'$.catalogEditionID')" : "NULL")+" FROM questions"
                guard sqlite3_prepare_v2(bank,request,-1,&q,nil)==SQLITE_OK else {throw StoreError.invalidInput}
                var step=sqlite3_step(q)
                while step==SQLITE_ROW {
                    guard let prompt=sqlite3_column_text(q,0),let raw=sqlite3_column_text(q,1) else {throw StoreError.invalidInput}
                    let options=try JSONDecoder().decode([String].self,from:Data(String(cString:raw).utf8))
                    let rowEdition=sqlite3_column_text(q,2).map{String(cString:$0)} ?? edition ?? ""
                    result[subject,default:[]].insert([rowEdition,norm(String(cString:prompt))]+options.map(norm).sorted())
                    step=sqlite3_step(q)
                }
                guard step==SQLITE_DONE else {throw StoreError.invalidInput}
            }
            status=sqlite3_step(catalog)
        }
        guard status==SQLITE_DONE else {throw StoreError.invalidInput}
        return result.mapValues(\.count)
    }
}
