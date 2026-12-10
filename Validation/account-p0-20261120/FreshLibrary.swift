import Foundation
import MedCoreCore
@testable import MedCore

// Test-only transport to an ephemeral HTTP listener bound to IPv4 loopback.
struct LabTransport: PrivateSyncTransport {
    let origin: URL
    let token: String
    func call(_ path:String, _ body:[String:Any]) async throws -> Data {
        guard origin.host == "127.0.0.1" else { throw StoreError.invalidInput }
        var req = URLRequest(url: origin.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField:"Content-Type")
        req.setValue("Bearer "+token, forHTTPHeaderField:"Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject:body)
        let (bytes,response) = try await URLSession.shared.data(for:req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw StoreError.invalidInput }
        return bytes
    }
    func push(userID:String, deviceID:String, records:[SyncRecord]) async throws -> SyncPushReply {
        let rows = try JSONSerialization.jsonObject(with: JSONEncoder().encode(records))
        return try JSONDecoder().decode(SyncPushReply.self, from: await call("v1/private-sync/push",["userID":userID,"deviceID":deviceID,"syncProtocol":2,"records":rows]))
    }
    func pull(userID:String, deviceID:String, cursor:String,limit:Int) async throws -> SyncPage {
        try JSONDecoder().decode(SyncPage.self, from: await call("v1/private-sync/pull",["userID":userID,"deviceID":deviceID,"syncProtocol":2,"cursor":cursor,"limit":limit]))
    }
}

@main struct Lab {
    static func main() async throws {
        struct Login: Decodable { let userID,accessToken:String }
        let args=CommandLine.arguments
        let login=try JSONDecoder().decode(Login.self,from:FileHandle.standardInput.readDataToEndOfFile())
        let scope=CryptoService.sha256(try JSONEncoder().encode(["https://example.invalid",login.userID]))
        let store=try await Store(directory:URL(fileURLWithPath:args[2])).library(forAccount:scope)
        guard try await store.privateSyncOwnership(scope:scope,claim:true) else { throw StoreError.invalidInput }
        let ledger=try SyncLedger(directory:store.folder.appendingPathComponent("ledger"),userID:login.userID)
        let device="device-"+args[1]
        let adapter=AppPrivateSyncAdapter(store:store,ledger:ledger,scope:scope,userID:login.userID,deviceID:device,syncProtocol:2)
        let transport=LabTransport(origin:URL(string:args[3])!,token:login.accessToken)
        let engine=SyncEngine(userID:login.userID,deviceID:device,ledger:ledger,transport:transport,adapter:adapter)
        let title="私人 · QA七类资料"
        if args[1] == "original" {
            let question=ExchangeQuestion(textbook:"QA七类资料",prompt:"QA 膝关节 731",options:["左","右"],answer:0,explanation:"QA")
            _ = try await store.importQuestions([question])
            guard let q=try await store.page(textbook:title).first else { throw StoreError.invalidInput }
            try await store.recordAnswer(q,choice:1,elapsed:4)
            try await store.addMistake(q.id)
            try await store.saveAnnotation(q.id,value:.init(note:"QA 学习笔记 731",favorite:true))
            try await store.saveKnowledge(.init(title:"QA 知识点 731",body:"七类资料",textbook:title,chapter:"一"))
            try await store.savePrivateTextbook(.init(title:"私人 · QA教材731",summary:"七类资料"),scope:scope)
        } else {
            guard try await store.page(textbook:title).isEmpty, try await store.privateKnowledge().isEmpty,
                  try await store.recentAttempts().isEmpty else { throw StoreError.invalidInput }
        }
        try await engine.synchronize()
        try await engine.synchronize()
        guard let q=try await store.page(textbook:title).first, q.prompt=="QA 膝关节 731",
              try await store.annotation(q.id).note=="QA 学习笔记 731", try await store.annotation(q.id).favorite,
              try await store.isMistake(q.id), try await store.recentAttempts().count==1,
              try await store.privateKnowledge().contains(where:{$0.title=="QA 知识点 731"}),
              try await store.textbooks().contains("私人 · QA教材731") else { throw StoreError.invalidInput }
        print("PASS",args[1],"7/7 types, private question links resolve, progress count=1 after second sync")
    }
}
