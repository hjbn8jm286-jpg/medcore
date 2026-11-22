import Foundation

enum ParquetExchange {
    static func convert(rows:[ExchangeQuestion], teacher:Bool)throws->Data {
        NativeQuestionParquet.write(try AdditionalFormats.encode(rows,format:.jsonl,teacher:teacher))
    }
    static func read(_ data:Data)throws->[ExchangeQuestion] {
        if let json=try NativeQuestionParquet.read(data) {return try QuestionExchange.decode(json,format:.jsonl)}
        return try QuestionExchange.decode(transform(data,exporting:false),format:.jsonl)
    }
    private static func transform(_ input:Data, exporting:Bool)throws->Data {
#if os(macOS)
        let manager=FileManager.default
        let locations=[Bundle.main.resourceURL?.appendingPathComponent("duckdb").path,"/opt/homebrew/bin/duckdb","/usr/local/bin/duckdb"].compactMap{$0}
        guard let cli=locations.first(where:manager.isExecutableFile(atPath:)) else {throw ExchangeError.invalid("Parquet 需要本机安装 DuckDB CLI。")}
        let dir=manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at:dir,withIntermediateDirectories:false)
        defer{try? manager.removeItem(at:dir)}
        try input.write(to:dir.appendingPathComponent("input"))
        let process=Process()
        process.executableURL=URL(fileURLWithPath:cli)
        process.currentDirectoryURL=dir
        let sql=exporting ? "COPY (SELECT * FROM read_json_auto('input',sample_size=-1)) TO 'output' (FORMAT PARQUET)" : "COPY (SELECT * FROM read_parquet('input') LIMIT 100001) TO 'output' (FORMAT JSON)"
        process.arguments=["-init","/dev/null","-batch",":memory:","-c","SET threads=1; "+sql]
        process.standardOutput=FileHandle.nullDevice
        process.standardError=FileHandle.nullDevice
        try process.run();process.waitUntilExit()
        guard process.terminationStatus==0 else{throw ExchangeError.invalid("Parquet 转换失败，请核对题库字段。")}
        let url=dir.appendingPathComponent("output")
        if !exporting,try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0 > 64_000_000 {throw AdditionalFormats.invalid}
        return try Data(contentsOf:url)
#else
        throw AdditionalFormats.invalid
#endif
    }
}
