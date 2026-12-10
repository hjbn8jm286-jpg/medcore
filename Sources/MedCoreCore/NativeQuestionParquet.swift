import Foundation

/// Parquet v1, one required UTF8 BYTE_ARRAY column, one uncompressed PLAIN data page.
/// The compact Thrift footer describes the column for standard Parquet readers.
enum NativeQuestionParquet {
    private static let magic = Data("PAR1".utf8)
    private static func unsigned(_ value:Int)->Data {
        var n=value, bytes=Data()
        while n>=128 { bytes.append(UInt8(n & 127)|128); n >>= 7 }
        bytes.append(UInt8(n)); return bytes
    }
    private static func integer(_ value:Int)->Data { unsigned(value*2) }
    private static func string(_ value:String)->Data { unsigned(value.utf8.count)+Data(value.utf8) }
    private static func little(_ value:Int)->Data {
        Data((0..<4).map {UInt8(truncatingIfNeeded:value >> ($0*8))})
    }
    private static func readLittle(_ bytes:Data,_ offset:Int)->Int {
        (0..<4).reduce(0){$0 | Int(bytes[offset+$1]) << ($1*8)}
    }
    private static func header(count:Int,size:Int)->Data {
        let v1 = Data([0x15])+integer(count)+Data([0x15,0,0x15,6,0x15,6,0])
        return Data([0x15,0,0x15])+integer(size)+Data([0x15])+integer(size)+Data([0x2c])+v1+Data([0])
    }
    private static func footer(count:Int,pageBytes:Int)->Data {
        let name=string("question_json")
        let root=Data([0x48])+string("schema")+Data([0x15,2,0])
        let leaf=Data([0x15,12,0x25,0,0x18])+name+Data([0x25,0,0])
        var metadata=Data([0x15,12,0x19,0x25,0,6,0x19,0x18])+name
        metadata += Data([0x15,0,0x16])+integer(count)
        for field:UInt8 in [0x16,0x16] {metadata.append(field);metadata += integer(pageBytes)}
        metadata += Data([0x26,8,0])
        let chunk=Data([0x26,0,0x1c])+metadata+Data([0])
        let group=Data([0x19,0x1c])+chunk+Data([0x16])+integer(pageBytes)+Data([0x16])+integer(count)+Data([0])
        var result=Data([0x15,2,0x19,0x2c])+root+leaf
        result += Data([0x16])+integer(count)+Data([0x19,0x1c])+group
        result += Data([0x28])+string("MedCore/1")+Data([0])
        return result
    }
    static func write(_ jsonl:Data)->Data {
        let lines=jsonl.split(separator:10)
        var page=Data()
        for line in lines {page += little(line.count);page.append(contentsOf:line)}
        let body=header(count:lines.count,size:page.count)+page
        let metadata=footer(count:lines.count,pageBytes:body.count)
        return magic+body+metadata+little(metadata.count)+magic
    }
    static func read(_ bytes:Data)throws->Data? {
        guard bytes.count>=16,bytes.starts(with:magic),bytes.suffix(4)==magic else {throw AdditionalFormats.invalid}
        let end=bytes.count-8-readLittle(bytes,bytes.count-8)
        guard end>4 else{throw AdditionalFormats.invalid}
        let metadata=bytes[end..<bytes.count-8]
        guard metadata.suffix(10)==Data("MedCore/1".utf8)+Data([0]) else{return nil}
        // Parse the bounded v1 page header, then verify the complete schema and row group.
        var index=4
        func expect(_ value:UInt8)throws{guard index<end,bytes[index]==value else{throw AdditionalFormats.invalid};index+=1}
        func number()throws->Int{
            var n=0
            for shift in stride(from:0,to:35,by:7){guard index<end else{throw AdditionalFormats.invalid};let b=Int(bytes[index]);index+=1;n |= (b&127)<<shift;if b<128{guard n%2==0 else{throw AdditionalFormats.invalid};return n/2}}
            throw AdditionalFormats.invalid
        }
        try expect(0x15);try expect(0);try expect(0x15)
        let size=try number()
        try expect(0x15);guard try number()==size else{throw AdditionalFormats.invalid}
        try expect(0x2c);try expect(0x15)
        let count=try number()
        let expected=header(count:count,size:size)
        index=4+expected.count
        guard count>0,count<=100000,index+size==end,bytes[4..<index]==expected,metadata==footer(count:count,pageBytes:end-4) else{throw AdditionalFormats.invalid}
        var lines=Data()
        for _ in 0..<count {
            guard index+4<=end else{throw AdditionalFormats.invalid}
            let length=readLittle(bytes,index);index+=4
            guard length<=end-index else{throw AdditionalFormats.invalid}
            lines.append(bytes[index..<index+length]);lines.append(10);index+=length
        }
        guard index==end else{throw AdditionalFormats.invalid}
        return lines
    }
}
