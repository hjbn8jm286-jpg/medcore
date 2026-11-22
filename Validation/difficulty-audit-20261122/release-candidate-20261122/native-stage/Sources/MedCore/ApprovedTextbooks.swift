import Foundation

struct ApprovedTextbook {
    let subject, authors, isbn, source: String
    struct Chapter: Decodable { let title: String; let sections: [String] }
    static let contents = LocalAssets.read("EditionContents",as:[String:[Chapter]].self) ?? [:]
    var editionLabel = ""
    var editionID: String { isbn.isEmpty ? subject + "/" + authors : isbn }
    private var publisherOrder: Int {
        if editionLabel.contains("中国中医药出版社") || editionLabel.contains("中医药社") || isbn.hasPrefix("97875132") || isbn.hasPrefix("97875247") { return 0 }
        if editionLabel.contains("人民卫生出版社") || editionLabel.contains("人卫") || isbn.hasPrefix("9787117") { return 1 }
        if editionLabel.contains("上海科学技术出版社") || isbn.hasPrefix("97875478") { return 2 }
        return 3
    }
    static let books = Dictionary(grouping: [
        Self(subject:"医学微生物学",authors:"郭晓奎、彭宜红",isbn:"9787117365932",source:"https://www.pmphmall.com/gdsdetail/653275-331872",editionLabel:"人民卫生出版社 · 第十版 · 郭晓奎、彭宜红 · 候选待审核"),
        Self(subject:"西医外科学",authors:"曹建春、顾宏刚",isbn:"9787524702221",source:"https://wjw.beijing.gov.cn/xwzx_20031/jcdt/202603/t20260330_4570038.html",editionLabel:"中国中医药出版社 · 十五五 · 第十二轮 / 新世纪第六版《外科学》 · 曹建春、顾宏刚"),
        Self(subject:"西医外科学",authors:"谢建兴",isbn:"9787513268165",source:"https://detail.youzan.com/show/goods?alias=35vvugq6vxzds81",editionLabel:"中国中医药出版社 · 十四五 · 新世纪第五版《外科学》 · 谢建兴"),
        Self(subject:"西医外科学",authors:"张辉、史晓光",isbn:"9787117315852",source:"https://ylc.njucm.edu.cn/_upload/article/files/05/e8/287efc13424a827d323608392826/594d1762-9f8e-4270-a2ec-e8e4aca12990.pdf",editionLabel:"人民卫生出版社 · 十四五 · 第三版《西医外科学》 · 张辉、史晓光"),
        Self(subject:"西医外科学",authors:"主编待核",isbn:"",source:"https://xyw.njucm.edu.cn/2025/0921/c7113a161013/page.htm",editionLabel:"人民卫生出版社 · 十五五新版《西医外科学》 · 版次、ISBN与主编待核"),
        Self(subject:"西医外科学",authors:"陈孝平、张英泽、兰平",isbn:"9787117365925",source:"https://hudong.moe.gov.cn/jyb_xxgk/s5743/s5745/202511/W020251103413802225668.pdf",editionLabel:"人民卫生出版社 · 临床医学大本 · 第十版《外科学》 · 陈孝平、张英泽、兰平"),
        Self(subject:"西医内科学",authors:"潘涛、戴爱国",isbn:"9787524706748",source:"https://www.bucmdf.edu.cn/ZW.php?newsid=6613613",editionLabel:"中国中医药出版社 · 十五五 · 新世纪第六版《内科学》 · 潘涛、戴爱国"),
        Self(subject:"西医内科学",authors:"潘涛、戴爱国",isbn:"9787513267892",source:"https://jwc.njucm.edu.cn/_upload/article/files/e5/cf/a499afcf48349d23af2bc8b2d371/e387da67-3ec3-4d03-8a2e-56c12f09ea11.pdf",editionLabel:"中国中医药出版社 · 十四五 · 新世纪第五版《内科学》 · 潘涛、戴爱国"),
        Self(subject:"西医内科学",authors:"葛均波、王辰、王建安",isbn:"9787117365710",source:"https://rwjc.ipmph.com/c/2026-05-29/80094.shtml",editionLabel:"人民卫生出版社 · 第十版《内科学》 · 葛均波、王辰、王建安"),
        Self(subject:"病理生理学",authors:"姜昕、高维娟",isbn:"9787117398428",source:"https://www.yuntaigo.com/book.action?recordid=b2htemxhaGM5Nzg3MTE3Mzk4NDI4",editionLabel:"人民卫生出版社 · 十五五 · 《疾病学基础》第四版 · 2026年 · 姜昕、高维娟"),
        Self(subject:"诊断学基础",authors:"王肖龙",isbn:"9787117315746",source:"https://www.pmphmall.com/gdsdetail/643551-321148",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 王肖龙"),
        Self(subject:"局部解剖学",authors:"钱亦华、张卫光",isbn:"9787117366823",source:"https://medu.pmph.com/readdetail/todetail.action?id=32647",editionLabel:"人民卫生出版社 · 第十版 · 钱亦华、张卫光"),
        Self(subject:"神经解剖学",authors:"孙红梅、申国明",isbn:"9787513281997",source:"https://detail.youzan.com/show/goods?alias=2xlcx1uf9qbm5s5",editionLabel:"中国中医药出版社 · 十四五 · 新世纪第二版 · 孙红梅、申国明"),
        Self(subject:"神经定位诊断学",authors:"杨文明",isbn:"9787117362177",source:"https://www.pmphmall.com/gdsdetail/652729-331327",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 杨文明"),
        Self(subject:"推拿功法学",authors:"王春林、吴云川",isbn:"9787030839978",source:"https://www.ecsponline.com/goods.php?id=236517",editionLabel:"科学出版社 · 第二版 · 王春林、吴云川"),
        Self(subject:"病理生理学",authors:"陈国强、钱睿哲",isbn:"9787117363006",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117363006",editionLabel:"人民卫生出版社 · 第十版 · 陈国强、钱睿哲"),
        Self(subject:"病理学",authors:"卞修武、李一雷",isbn:"9787117364683",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117364683",editionLabel:"人民卫生出版社 · 第十版 · 卞修武、李一雷"),
        Self(subject:"传染病学",authors:"黄象安",isbn:"9787513242677",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513242677",editionLabel:"中国中医药出版社 · 十三五第二版 · 黄象安"),
        Self(subject:"传染病学",authors:"张传涛",isbn:"9787524706328",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524706328",editionLabel:"中国中医药出版社 · 十五五第三版 · 张传涛"),
        Self(subject:"传染病学",authors:"李兰娟、任红",isbn:"9787117266666",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117266666",editionLabel:"人民卫生出版社 · 第九版 · 李兰娟、任红"),
        Self(subject:"传染病学",authors:"李兰娟",isbn:"9787117366168",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117366168",editionLabel:"人民卫生出版社 · 第十版 · 李兰娟"),
        Self(subject:"医学影像学",authors:"侯键、许茂盛",isbn:"9787513268356",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268356",editionLabel:"中国中医药出版社 · 十四五第三版 · 侯键、许茂盛"),
        Self(subject:"医学影像学",authors:"车艳玲、乔鹏飞",isbn:"9787524707844",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524707844",editionLabel:"中国中医药出版社 · 十五五 · 车艳玲、乔鹏飞"),
        Self(subject:"医学影像学",authors:"龚启勇、刘士远",isbn:"9787117367318",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117367318",editionLabel:"人民卫生出版社 · 第九版 · 龚启勇、刘士远"),
        Self(subject:"温病学",authors:"谷晓红、马健",isbn:"9787513268219",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268219",editionLabel:"中国中医药出版社 · 十四五第五版 · 谷晓红、马健"),
        Self(subject:"温病学",authors:"谷晓红、艾军",isbn:"9787524706731",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524706731",editionLabel:"中国中医药出版社 · 十五五第六版 · 谷晓红、艾军"),
        Self(subject:"温病学",authors:"冯全生、吴智兵",isbn:"9787117399708",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117399708",editionLabel:"人民卫生出版社 · 十五五第五版 · 冯全生、吴智兵"),
        Self(subject:"人体解剖学",authors:"邵水金",isbn:"9787524700302",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524700302",editionLabel:"中国中医药出版社 · 十五五第六版 · 邵水金"),
        Self(subject:"人体解剖学",authors:"邵水金",isbn:"9787513269025",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513269025",editionLabel:"中国中医药出版社 · 十四五第五版 · 邵水金"),
        Self(subject:"人体解剖学",authors:"申国明、黎晖",isbn:"9787117316026",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117316026",editionLabel:"人民卫生出版社 · 十四五第三版《正常人体解剖学》 · 申国明、黎晖"),
        Self(subject:"人体解剖学",authors:"崔慧先、刘学政",isbn:"9787117365918",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117365918",editionLabel:"人民卫生出版社 · 第十版《系统解剖学》 · 崔慧先、刘学政"),
        Self(subject:"人体解剖学",authors:"杨茂有、邵水金",isbn:"9787547839096",source:"https://www.yuntaigo.com/bookSearch.action?text=9787547839096",editionLabel:"上海科学技术出版社 · 十三五第三版《正常人体解剖学》 · 杨茂有、邵水金"),
        Self(subject:"中医诊断学",authors:"李灿东、方朝义",isbn:"9787513268493",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268493",editionLabel:"中国中医药出版社 · 十四五第五版 · 李灿东、方朝义"),
        Self(subject:"中医诊断学",authors:"陈家旭、邹小娟",isbn:"9787117314930",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117314930",editionLabel:"人民卫生出版社 · 十四五第四版 · 陈家旭、邹小娟"),
        Self(subject:"中医诊断学",authors:"陈家旭、程绍民",isbn:"9787117398909",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117398909",editionLabel:"人民卫生出版社 · 十五五第五版 · 陈家旭、程绍民"),
        Self(subject:"中医诊断学",authors:"王忆勤",isbn:"9787040598391",source:"https://www.yuntaigo.com/bookSearch.action?text=9787040598391",editionLabel:"高等教育出版社 · 第三版 · 王忆勤"),
        Self(subject:"中药学",authors:"钟赣生、杨柏灿",isbn:"9787513268653",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268653",editionLabel:"中国中医药出版社 · 十四五第五版 · 钟赣生、杨柏灿"),
        Self(subject:"中药学",authors:"唐德才、吴庆光",isbn:"9787117315432",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315432",editionLabel:"人民卫生出版社 · 十四五第四版 · 唐德才、吴庆光"),
        Self(subject:"中药学",authors:"唐德才、李海燕",isbn:"9787117399944",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117399944",editionLabel:"人民卫生出版社 · 十五五第五版 · 唐德才、李海燕"),
        Self(subject:"方剂学",authors:"李冀、左铮云",isbn:"9787513268714",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268714",editionLabel:"中国中医药出版社 · 十四五第五版 · 李冀、左铮云"),
        Self(subject:"方剂学",authors:"全世建",isbn:"9787117315517",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315517",editionLabel:"人民卫生出版社 · 十四五第四版 · 全世建"),
        Self(subject:"方剂学",authors:"全世建",isbn:"9787117398824",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117398824",editionLabel:"人民卫生出版社 · 十五五第五版 · 全世建"),
        Self(subject:"黄帝内经",authors:"翟双庆、黎敬波",isbn:"9787513268646",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268646",editionLabel:"中国中医药出版社 · 十四五第五版《内经选读》 · 翟双庆、黎敬波"),
        Self(subject:"黄帝内经",authors:"贺娟、王小平",isbn:"9787117315975",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315975",editionLabel:"人民卫生出版社 · 十四五第四版《内经讲义》 · 贺娟、王小平"),
        Self(subject:"黄帝内经",authors:"贺娟、李可建",isbn:"9787117399210",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117399210",editionLabel:"人民卫生出版社 · 十五五第五版《内经讲义》 · 贺娟、李可建"),
        Self(subject:"伤寒论",authors:"王庆国、周春祥",isbn:"9787513268233",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268233",editionLabel:"中国中医药出版社 · 十四五规划第十一版《伤寒论选读》 · 王庆国、周春祥"),
        Self(subject:"伤寒论",authors:"李赛美、李宇航",isbn:"9787117315470",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315470",editionLabel:"人民卫生出版社 · 十四五第四版《伤寒论讲义》 · 李赛美、李宇航"),
        Self(subject:"伤寒论",authors:"周春祥、郑丰杰",isbn:"9787117399760",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117399760",editionLabel:"人民卫生出版社 · 十五五第五版《伤寒论讲义》 · 周春祥、郑丰杰"),
        Self(subject:"金匮要略",authors:"范永升、姜德友",isbn:"9787513269049",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513269049",editionLabel:"中国中医药出版社 · 十四五第五版 · 范永升、姜德友"),
        Self(subject:"金匮要略",authors:"林昌松、贾春华",isbn:"9787117315968",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315968",editionLabel:"人民卫生出版社 · 十四五第四版《金匮要略讲义》 · 林昌松、贾春华"),
        Self(subject:"金匮要略",authors:"林昌松、杨景锋",isbn:"9787117399814",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117399814",editionLabel:"人民卫生出版社 · 十五五第五版《金匮要略讲义》 · 林昌松、杨景锋"),
        Self(subject:"针刀医学",authors:"郭长青",isbn:"9787513281980",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513281980",editionLabel:"中国中医药出版社 · 十四五第三版 · 郭长青"),
        Self(subject:"刺法灸法学",authors:"高树中、马铁明",isbn:"9787117315401",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315401",editionLabel:"人民卫生出版社 · 十四五第三版 · 高树中、马铁明"),
        Self(subject:"刺法灸法学",authors:"马铁明、马睿杰",isbn:"9787117399067",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117399067",editionLabel:"人民卫生出版社 · 十五五第四版 · 马铁明、马睿杰"),
        Self(subject:"针灸推拿医籍选读",authors:"高希言",isbn:"9787117315463",source:"https://www.pmphmall.com/gdsdetail/644252-321849",editionLabel:"人民卫生出版社 · 十四五第三版《针灸医籍选读》 · 高希言"),
        Self(subject:"神经定位诊断学",authors:"王东岩、徐向青",isbn:"9787524704515",source:"https://www.yuntaigo.com/book.action?recordid=b2huZm9tYWM5Nzg3NTI0NzA0NTE1",editionLabel:"中国中医药出版社 · 十五五 · 第四版 · 王东岩、徐向青"),
        Self(subject:"针刀医学",authors:"张天民",isbn:"9787117355292",source:"https://wap.pmphmall.com/gdsdetail/651569-330167",editionLabel:"人民卫生出版社 · 十四五 · 第二版 · 张天民"),
        Self(subject:"针刀医学",authors:"唐宏图、刘福水",isbn:"9787524703327",source:"https://www.yuntaigo.com/book.action?recordid=b2h6ZmJua2M5Nzg3NTI0NzAzMzI3",editionLabel:"中国中医药出版社 · 十五五 · 第四版 · 唐宏图、刘福水"),
        Self(subject:"腧穴解剖学",authors:"周志刚、乔海法",isbn:"9787524700524",source:"https://www.yuntaigo.com/book.action?recordid=bm1ibWxhYmM5Nzg3NTI0NzAwNTI0",editionLabel:"中国中医药出版社 · 十五五 · 第三版 · 周志刚、乔海法"),
        Self(subject:"局部解剖学",authors:"姜国华、李义凯",isbn:"9787513268509",source:"https://www.yuntaigo.com/book.action?recordid=enpsbWFhYmM5Nzg3NTEzMjY4NTA5",editionLabel:"中国中医药出版社 · 十四五 · 第二版 · 姜国华、李义凯"),
        Self(subject:"局部解剖学",authors:"姜国华、黎晖",isbn:"9787524707226",source:"https://www.yuntaigo.com/book.action?recordid=b2FobmZrbGM5Nzg3NTI0NzA3MjI2",editionLabel:"中国中医药出版社 · 十五五 · 第三版 · 姜国华、黎晖"),
        Self(subject:"针灸推拿医籍选读",authors:"常小荣、张建斌",isbn:"9787513268134",source:"https://www.yuntaigo.com/book.action?recordid=emtmbW5va2M5Nzg3NTEzMjY4MTM0",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 《针灸医籍选读》 · 常小荣、张建斌"),
        Self(subject:"针灸推拿医籍选读",authors:"张建斌、李璟",isbn:"9787524704102",source:"https://www.yuntaigo.com/book.action?recordid=b2hsem9ma2M5Nzg3NTI0NzA0MTAy",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 《针灸医籍选读》 · 张建斌、李璟"),
        Self(subject:"各家针灸学说",authors:"高希言、王威",isbn:"9787513267984",source:"https://www.yuntaigo.com/book.action?recordid=emtmbW5vemM5Nzg3NTEzMjY3OTg0",editionLabel:"中国中医药出版社 · 十四五 · 第三版 · 高希言、王威"),
        Self(subject:"各家针灸学说",authors:"蔡定均、吴松",isbn:"9787524705291",source:"https://www.yuntaigo.com/book.action?recordid=b2FoYmZmaGM5Nzg3NTI0NzA1Mjkx",editionLabel:"中国中医药出版社 · 十五五 · 《各家针灸推拿学说》 · 蔡定均、吴松"),
        Self(subject:"小儿推拿学",authors:"刘明军、邰先桃",isbn:"9787513268929",source:"https://www.yuntaigo.com/book.action?recordid=emZtb2ZiYmM5Nzg3NTEzMjY4OTI5",editionLabel:"中国中医药出版社 · 十四五 · 第三版 · 刘明军、邰先桃"),
        Self(subject:"小儿推拿学",authors:"刘明军、姚笑",isbn:"9787524701279",source:"https://www.yuntaigo.com/book.action?recordid=b2hrZm9sa2M5Nzg3NTI0NzAxMjc5",editionLabel:"中国中医药出版社 · 十五五 · 第四版 · 刘明军、姚笑"),
        Self(subject:"小儿推拿学",authors:"邵瑛、于娟",isbn:"9787117315982",source:"https://www.yuntaigo.com/book.action?recordid=emxrb2x6bWM5Nzg3MTE3MzE1OTgy",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 邵瑛、于娟"),
        Self(subject:"实验针灸学",authors:"郭义",isbn:"9787513268189",source:"https://www.yuntaigo.com/book.action?recordid=enpuZmxib2M5Nzg3NTEzMjY4MTg5",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 郭义"),
        Self(subject:"实验针灸学",authors:"郭义、佘延芬",isbn:"9787524700463",source:"https://www.yuntaigo.com/book.action?recordid=b2hha2FhbmM5Nzg3NTI0NzAwNDYz",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 郭义、佘延芬"),
        Self(subject:"实验针灸学",authors:"余曙光、徐斌",isbn:"9787117315951",source:"https://www.yuntaigo.com/book.action?recordid=bmFhYm5iYWM5Nzg3MTE3MzE1OTUx",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 余曙光、徐斌"),
        Self(subject:"推拿学",authors:"房敏、王金贵",isbn:"9787513267991",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513267991",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 房敏、王金贵"),
        Self(subject:"推拿学",authors:"王金贵、房敏",isbn:"9787524705284",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524705284",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 王金贵、房敏"),
        Self(subject:"推拿学",authors:"孙武权、吴云川",isbn:"9787117315555",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315555",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 孙武权、吴云川"),
        Self(subject:"推拿学",authors:"吴云川",isbn:"",source:"https://el.njucm.edu.cn/_t110/2025/0829/c1670a159831/page.htm",editionLabel:"人民卫生出版社 · 十五五 · 第四版 · 吴云川 · 书目待核"),
        Self(subject:"中医骨伤学",authors:"黄桂成、王拥军",isbn:"9787513268028",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268028",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 黄桂成、王拥军"),
        Self(subject:"中医骨伤学",authors:"王拥军、穆晓红",isbn:"9787524701248",source:"https://w.yuntaigo.com/book.action?recordid=b2hha25vbGM5Nzg3NTI0NzAxMjQ4",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 王拥军、穆晓红"),
        Self(subject:"中医骨伤学",authors:"詹红生、杨凤云",isbn:"9787117316644",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117316644",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 詹红生、杨凤云"),
        Self(subject:"中医骨伤学",authors:"詹红生、苏友新",isbn:"9787117398817",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117398817",editionLabel:"人民卫生出版社 · 十五五 · 第四版 · 詹红生、苏友新"),
        Self(subject:"推拿手法学",authors:"周运峰",isbn:"9787513267953",source:"https://www.yuntaigo.com/book.action?recordid=emtmbW5saGM5Nzg3NTEzMjY3OTUz",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 周运峰"),
        Self(subject:"推拿手法学",authors:"周运峰、于天源",isbn:"9787524700449",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524700449",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 周运峰、于天源"),
        Self(subject:"推拿手法学",authors:"刘明军、龚利",isbn:"9787117315500",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315500",editionLabel:"人民卫生出版社 · 十四五 · 第四版 · 刘明军、龚利"),
        Self(subject:"推拿手法学",authors:"刘明军、龚利",isbn:"9787117398602",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117398602",editionLabel:"人民卫生出版社 · 十五五 · 第五版 · 刘明军、龚利"),
        Self(subject:"推拿功法学",authors:"吕立江",isbn:"9787513268448",source:"https://www.yuntaigo.com/book.action?recordid=emtob2FvbmM5Nzg3NTEzMjY4NDQ4",editionLabel:"中国中医药出版社 · 十四五 · 第三版 · 吕立江"),
        Self(subject:"推拿功法学",authors:"顾一煌",isbn:"",source:"https://el.njucm.edu.cn/_t110/2025/0829/c1670a159831/page.htm",editionLabel:"人民卫生出版社 · 十五五 · 第四版 · 顾一煌 · 出版待核"),
        Self(subject:"推拿功法学",authors:"吕明、顾一煌",isbn:"9787117315166",source:"https://www.yuntaigo.com/book.action?recordid=enphZnpmaGM5Nzg3MTE3MzE1MTY2",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 吕明、顾一煌"),
        Self(subject:"推拿功法学",authors:"吕立江、王锡友",isbn:"9787524700937",source:"https://www.yuntaigo.com/book.action?recordid=b2hmaGxvYWM5Nzg3NTI0NzAwOTM3",editionLabel:"中国中医药出版社 · 十五五 · 第四版 · 吕立江、王锡友"),
        Self(subject:"中医功法学",authors:"魏玉龙、吴云川",isbn:"9787524700623",source:"https://www.yuntaigo.com/book.action?recordid=b2hra2xmemM5Nzg3NTI0NzAwNjIz",editionLabel:"中国中医药出版社 · 十五五 · 魏玉龙、吴云川"),
        Self(subject:"推拿治疗学",authors:"井夫杰、杨永刚",isbn:"9787513267960",source:"https://www.yuntaigo.com/book.action?recordid=enpuYXptZmM5Nzg3NTEzMjY3OTYw",editionLabel:"中国中医药出版社 · 十四五 · 第二版 · 井夫杰、杨永刚"),
        Self(subject:"推拿治疗学",authors:"井夫杰、杨永刚",isbn:"9787524700814",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524700814",editionLabel:"中国中医药出版社 · 十五五 · 第三版 · 井夫杰、杨永刚"),
        Self(subject:"推拿治疗学",authors:"宋柏林、于天源",isbn:"9787117315562",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315562",editionLabel:"人民卫生出版社 · 十四五 · 第四版 · 宋柏林、于天源"),
        Self(subject:"针灸学",authors:"梁繁荣、王华",isbn:"9787513268127",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268127",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 梁繁荣、王华"),
        Self(subject:"针灸学",authors:"余曙光、倪光夏",isbn:"9787524707080",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524707080",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 余曙光、倪光夏"),
        Self(subject:"针灸学",authors:"赵吉平、李瑛",isbn:"9787117314923",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117314923",editionLabel:"人民卫生出版社 · 十四五 · 第四版 · 赵吉平、李瑛"),
        Self(subject:"针灸学",authors:"刘存志、李瑛",isbn:"9787117398916",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117398916",editionLabel:"人民卫生出版社 · 十五五 · 第五版 · 刘存志、李瑛"),
        Self(subject:"经络腧穴学",authors:"许能贵、赵百孝",isbn:"9787117315487",source:"https://www.yuntaigo.com/book.action?recordid=bmFhYm5mYWM5Nzg3MTE3MzE1NDg3",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 许能贵、赵百孝"),
        Self(subject:"经络腧穴学",authors:"沈雪勇、刘存志",isbn:"9787513268172",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513268172",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 沈雪勇、刘存志"),
        Self(subject:"经络腧穴学",authors:"曾芳、刘存志",isbn:"9787524705178",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524705178",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 曾芳、刘存志"),
        Self(subject:"刺法灸法学",authors:"王富春、岳增辉",isbn:"9787513267977",source:"https://www.yuntaigo.com/book.action?recordid=emtmbW56aGM5Nzg3NTEzMjY3OTc3",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 王富春、岳增辉"),
        Self(subject:"刺法灸法学",authors:"岳增辉、赵凌",isbn:"9787524701910",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524701910",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 岳增辉、赵凌"),
        Self(subject:"针灸治疗学",authors:"高树中、冀来喜",isbn:"9787513268097",source:"https://www.yuntaigo.com/book.action?recordid=emtmbW56YWM5Nzg3NTEzMjY4MDk3",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 高树中、冀来喜"),
        Self(subject:"针灸治疗学",authors:"杜元灏、董勤",isbn:"9787117315418",source:"https://www.yuntaigo.com/book.action?recordid=bmFiYW1hYmM5Nzg3MTE3MzE1NDE4",editionLabel:"人民卫生出版社 · 十四五 · 第三版 · 杜元灏、董勤"),
        Self(subject:"针灸治疗学",authors:"高树中、陈跃来",isbn:"9787524700357",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524700357",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 高树中、陈跃来"),
        Self(subject:"中医儿科学",authors:"赵霞、李新民",isbn:"9787513269001",source:"https://www.yuntaigo.com/bookSearch.action?text=9787513269001",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 赵霞、李新民"),
        Self(subject:"中医儿科学",authors:"赵霞、李新民",isbn:"9787524708360",source:"https://www.yuntaigo.com/bookSearch.action?text=9787524708360",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 赵霞、李新民"),
        Self(subject:"中医儿科学",authors:"熊磊、肖臻",isbn:"9787117315791",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117315791",editionLabel:"人民卫生出版社 · 十四五 · 第四版 · 熊磊、肖臻"),
        Self(subject:"中医儿科学",authors:"熊磊、姜永红",isbn:"9787117399654",source:"https://www.yuntaigo.com/bookSearch.action?text=9787117399654",editionLabel:"人民卫生出版社 · 十五五 · 第六版 · 熊磊、姜永红"),
        Self(subject:"中医外科学",authors:"陈红风",isbn:"9787513268578",source:"https://se.zhangyue.com/book/detail?appId=22933f62&bookId=12853224&bookType=1",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 陈红风"),
        Self(subject:"中医外科学",authors:"裴晓华、刘胜",isbn:"9787524707929",source:"https://detail.youzan.com/show/goods?alias=1y5muo5gwq174a4",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 裴晓华、刘胜"),
        Self(subject:"中医外科学",authors:"何清湖、刘胜",isbn:"9787117315913",source:"https://www.pmphmall.com/gdsdetail/645952-323549",editionLabel:"人民卫生出版社 · 十四五 · 第四版 · 何清湖、刘胜"),
        Self(subject:"中医外科学",authors:"待公布",isbn:"",source:"https://www.pmph.com/imageServer/static/attch/6790401a90084361d0064db3.pdf",editionLabel:"人民卫生出版社 · 十五五 · 第五版 · 待发行核验"),
        Self(subject:"中医妇科学",authors:"冯晓玲、张婷婷",isbn:"9787513268264",source:"https://se.zhangyue.com/book/detail?appId=22933f62&bookId=12853233&bookType=1",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 冯晓玲、张婷婷"),
        Self(subject:"中医妇科学",authors:"冯晓玲、刘雁峰",isbn:"9787524700722",source:"https://detail.youzan.com/show/goods?alias=1ya3r3snfmii5gb",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 冯晓玲、刘雁峰"),
        Self(subject:"中医妇科学",authors:"刘雁峰、梁雪芳、徐莲薇",isbn:"9787117315845",source:"https://www.aijiaocai.com/textbook/details?textbook_id=896927",editionLabel:"人民卫生出版社 · 十四五 · 第四版 · 刘雁峰、梁雪芳、徐莲薇"),
        Self(subject:"中医妇科学",authors:"梁雪芳、徐莲薇、史云",isbn:"9787117399517",source:"https://www.pmphmall.com/gdsdetail/660480-338809",editionLabel:"人民卫生出版社 · 十五五 · 第五版 · 梁雪芳、徐莲薇、史云"),
        Self(subject:"中医内科学",authors:"吴勉华、石岩",isbn:"9787513268400",source:"https://se.zhangyue.com/book/detail?appId=f0abb098&bookId=12853264&bookType=1",editionLabel:"中国中医药出版社 · 十四五 · 第五版 · 吴勉华、石岩"),
        Self(subject:"中医内科学",authors:"石岩、程海波",isbn:"9787524701927",source:"https://detail.youzan.com/show/goods?alias=3nhsnk5hua3j1m4",editionLabel:"中国中医药出版社 · 十五五 · 第六版 · 石岩、程海波"),
        Self(subject:"中医内科学",authors:"胡鸿毅、方祝元、吴伟",isbn:"9787117316354",source:"https://www.pmphmall.com/gdsdetail/643654-321251",editionLabel:"人民卫生出版社 · 十四五 · 第四版 · 胡鸿毅、方祝元、吴伟"),
        Self(subject:"中医内科学",authors:"方祝元、季光、吴伟",isbn:"9787117399142",source:"https://www.pmphmall.com/gdsdetail/660537-338866",editionLabel:"人民卫生出版社 · 十五五 · 第五版 · 方祝元、季光、吴伟"),
        Self(subject:"医学伦理学",authors:"崔瑞兰、赵丽",isbn:"9787513282246",source:"https://detail.youzan.com/show/goods?alias=271fpnhojztgdxe",editionLabel:"中医药社 · 十四五 · 第三版 · 崔瑞兰、赵丽"),
        Self(subject:"医学伦理学",authors:"尹梅、刘毅",isbn:"9787524700036",source:"https://detail.youzan.com/show/goods?alias=273xfmukpvhcdfg",editionLabel:"中医药社 · 十五五 · 第四版 · 尹梅、刘毅"),
        Self(subject:"医学伦理学",authors:"刘东梅",isbn:"9787117337489",source:"https://www.pmphmall.com/gdsdetail/646159-323756",editionLabel:"人卫 · 十四五 · 第四版 · 刘东梅"),
        Self(subject:"医学伦理学",authors:"刘东梅、赵丽",isbn:"9787117398633",source:"https://detail.youzan.com/show/goods?alias=35z9va5xts2ecah",editionLabel:"人卫 · 十五五 · 第五版 · 刘东梅、赵丽"),
        Self(subject:"卫生法规",authors:"田侃、冯秀云",isbn:"9787513282819",source:"https://detail.youzan.com/show/goods?alias=278v5vejf5ea54n",editionLabel:"中医药社 · 十四五 · 《卫生法学》第四版 · 田侃、冯秀云"),
        Self(subject:"医学免疫学",authors:"袁嘉丽、刘永琦",isbn:"9787513268738",source:"https://se.zhangyue.com/book/detail?bookId=12853204&bookType=1&appId=f3031c46",editionLabel:"中医药社 · 十四五 · 《免疫学基础与病原生物学》第五版 · 袁嘉丽、刘永琦"),
        Self(subject:"医学免疫学",authors:"刘永琦",isbn:"9787524700227",source:"https://detail.youzan.com/show/goods?alias=2fugnq1kvn87kfv",editionLabel:"中医药社 · 十五五 · 《免疫学基础与病原生物学》第六版 · 刘永琦"),
        Self(subject:"医学免疫学",authors:"程纯、郝钰",isbn:"9787117315906",source:"https://product.dangdang.com/29308813.html",editionLabel:"人卫 · 《免疫学基础与病原生物学》第三版 · 程纯、郝钰"),
        Self(subject:"诊断学基础",authors:"詹华奎、刘潜",isbn:"9787513281744",source:"https://www.megbook.com.hk/mall/detail.jsp?proID=3904249",editionLabel:"中国中医药出版社 · 十四五 · 《诊断学》 · 詹华奎、刘潜"),
        Self(subject:"诊断学基础",authors:"孙连桃、谭宝",isbn:"9787524708476",source:"https://detail.youzan.com/show/goods?alias=3eqg01moaqwu5ji",editionLabel:"中国中医药出版社 · 十五五 · 全国高等医药教育 · 孙连桃、谭宝"),
        Self(subject:"诊断学基础",authors:"詹华奎",isbn:"9787547842508",source:"https://www.megbook.com.tw/mall/detail.jsp?proID=3314416",editionLabel:"上海科学技术出版社 · 第三版 · 精编教材 · 詹华奎"),
        Self(subject:"生物化学",authors:"唐炳华",isbn:"9787513268943",source:"https://detail.youzan.com/show/goods?alias=3ni832aj1jzpcj4",editionLabel:"中国中医药出版社 · 第五版 · 唐炳华"),
        Self(subject:"生物化学",authors:"唐炳华",isbn:"9787524700807",source:"https://detail.youzan.com/show/goods?alias=271wvuu2m10wgov",editionLabel:"中国中医药出版社 · 第六版 · 唐炳华"),
        Self(subject:"生物化学",authors:"郑晓珂、冯雪梅",isbn:"9787117316217",source:"https://aijiaocai.com/textbook/details?textbook_id=1005693",editionLabel:"人民卫生出版社 · 第四版 · 郑晓珂、冯雪梅"),
        Self(subject:"生物化学",authors:"姜颖、蔡标",isbn:"9787117399173",source:"https://www.sanmin.com.tw/product/index/015880340",editionLabel:"人民卫生出版社 · 第五版 · 姜颖、蔡标"),
        Self(subject:"病理学",authors:"王谦、高维娟",isbn:"9787030709196",source:"https://book.sciencereading.cn/shop/book/Booksimple/show.do?id=BD58689E366DF0CCBE053020B0A0ADCFF000",editionLabel:"第五版 · 科学出版社 · 王谦、高维娟"),
        Self(subject:"病理学",authors:"刘春英、姜希娟",isbn:"9787513282208",source:"https://www.megbook.com.hk/mall/detail.jsp?proID=3904449",editionLabel:"十四五 · 中国中医药出版社 · 刘春英、姜希娟"),
        Self(subject:"病理学",authors:"姜希娟、何彦丽",isbn:"9787524700425",source:"https://detail.youzan.com/show/goods?alias=3f3yr57qvcvp9w4",editionLabel:"十五五 · 规划教材第十二版 · 新世纪第六版 · 中国中医药出版社 · 姜希娟、何彦丽"),
        Self(subject:"药理学",authors:"张硕峰、方晓艳",isbn:"9787513268271",source:"https://jp.tfswufe.edu.cn/opac/book/fec8bbd86eda2f12e6b58cde95e31e7f",editionLabel:"十四五 · 中国中医药出版社 · 第五版 · 主力 · 张硕峰、方晓艳"),
        Self(subject:"药理学",authors:"黄丽萍、刘振权",isbn:"9787524700678",source:"https://www.bucmdf.edu.cn/ZW.php?newsid=6613613",editionLabel:"十五五 · 中国中医药出版社 · 第六版 · 中医学 · 黄丽萍、刘振权"),
        Self(subject:"药理学",authors:"刘中秋、王芙蓉",isbn:"",source:"https://detail.youzan.com/show/goods?alias=2od8ggs8m7tts2u",editionLabel:"十五五 · 中国中医药出版社 · 第二版 · 中西医临床 · 刘中秋、王芙蓉"),
        Self(subject:"药理学",authors:"周玖瑶、杨烨",isbn:"9787117399197",source:"https://www.pmphmall.com/gdsdetail/660717-339046",editionLabel:"十五五 · 人民卫生出版社 · 第五版 · 备选 · 周玖瑶、杨烨"),
        Self(subject:"生理学",authors:"赵铁建、朱大诚",isbn:"9787513268455",source:"https://lib.shutcm.edu.cn/home/bookrecdetails?recid=3e3f89ac-30c1-43ac-96f6-d67bba1d569b",editionLabel:"赵铁建、朱大诚 · 中国中医药出版社 · 新世纪第五版"),
        Self(subject:"生理学",authors:"朱大诚、储利胜",isbn:"9787524700173",source:"https://detail.youzan.com/show/goods?alias=3nh03ae2b7534xc",editionLabel:"朱大诚、储利胜 · 中国中医药出版社 · 新世纪第六版"),
        Self(subject:"生理学",authors:"郭健、杜联",isbn:"9787117399609",source:"https://wap.pmphmall.com/gdsdetail/660522-338851",editionLabel:"郭健、杜联 · 人民卫生出版社 · 2026 年第五版"),
        Self(subject:"生理学",authors:"徐颖",isbn:"9787524705086",source:"https://www.sanmin.com.tw/product/index/015570766",editionLabel:"徐颖 · 中国中医药出版社 · 2026 年 6 月 · 新世纪第四版"),
        Self(subject:"组织学与胚胎学",authors:"何才姑、李健",isbn:"9787117399524",source:"https://www.pmphmall.com/gdsdetail/660444-338773",editionLabel:"人民卫生出版社 · 第五版"),
        Self(subject:"组织学与胚胎学",authors:"楼航芳、江澍",isbn:"9787524700197",source:"https://detail.youzan.com/show/goods?alias=1yd0kq5qxsm6oyi",editionLabel:"中国中医药出版社 · 第六版"),
        Self(subject:"中医基础理论",authors:"李可建、战丽彬",isbn:"9787524703235",source:"https://detail.youzan.com/show/goods?alias=3ex2jpryac2b4iw",editionLabel:"十五五 · 第六版 · 李可建、战丽彬"),
        Self(subject:"中医基础理论",authors:"郑洪新、杨柱",isbn:"9787513269056",source:"https://se.zhangyue.com/book/detail?appId=cfedca4c&bookId=12853235&bookType=1",editionLabel:"十四五 · 第五版 · 郑洪新、杨柱"),
        Self(subject:"中医诊断学",authors:"李灿东、方朝义",isbn:"9787524700210",source:"https://detail.youzan.com/show/goods?alias=26wjjtv34aa71b9",editionLabel:"中国中医药出版社 · 十五五 · 新世纪第六版 · 李灿东、方朝义"),
        Self(subject:"方剂学",authors:"李冀、许二平",isbn:"9787524702672",source:"https://detail.youzan.com/show/goods?alias=366i40vsk4n59kk",editionLabel:"中国中医药出版社 · 十五五 · 新世纪第六版 · 李冀、许二平"),
        Self(subject:"中药学",authors:"钟赣生、杨柏灿",isbn:"9787524700265",source:"https://detail.youzan.com/show/goods?alias=2x5bkxog52yy585",editionLabel:"中国中医药出版社 · 十五五 · 新世纪第六版 · 钟赣生、杨柏灿"),
        Self(subject:"黄帝内经",authors:"翟双庆、王平",isbn:"9787524702603",source:"https://yuntaigo.com/book.action?recordid=b2huYm5tbGM5Nzg3NTI0NzAyNjAz",editionLabel:"中国中医药出版社 · 十五五 · 新世纪第六版 · 翟双庆、王平"),
        Self(subject:"伤寒论",authors:"王庆国、刘松林",isbn:"9787524702658",source:"https://detail.youzan.com/show/goods?alias=3f20yy1rohrbkou",editionLabel:"中国中医药出版社 · 十五五 · 新世纪第六版 · 王庆国、刘松林"),
        Self(subject:"金匮要略",authors:"姜德友、温成平",isbn:"9787524700418",source:"https://detail.youzan.com/show/goods?alias=2xcph6fotckzh5w",editionLabel:"中国中医药出版社 · 十五五 · 新世纪第六版 · 姜德友、温成平")
    ], by: \.subject).mapValues { $0.sorted { $0.publisherOrder < $1.publisherOrder } }
    var chapters: [Chapter] {
        return Self.directories[editionID] ?? (editionLabel.isEmpty ? Self.directories[subject] : nil) ?? []
    }
    // Some books restart chapter numbering in each part. Retain the printed
    // order, and qualify repeated chapter titles so they have distinct routes.
    private static let directories = contents.mapValues { rows in
        let titles = Dictionary(grouping: rows, by: \.title)
        var part = ""
        return rows.map { row in
            if row.title.range(of: #"^(第[一二三四五六七八九十百0-9]+篇|[上中下]篇)"#, options: .regularExpression) != nil {
                part = row.title
            }
            if row.title.hasPrefix("第"), row.title.contains("章"), (titles[row.title]?.count ?? 0) > 1, !part.isEmpty {
                return Chapter(title: row.title + "（" + part + "）", sections: row.sections)
            }
            return row
        }
    }
    func chapter(matching raw: String) -> Chapter? {
        if let exact = chapters.first(where: { $0.title == raw }) { return exact }
        let label = ChapterDirectory.practiceLabel(raw, edition: isbn == "9787524700302" ? ChapterDirectory.anatomyEdition : nil)
        if let matched = chapters.first(where: { $0.title == label }) { return matched }
        let bare = ChapterDirectory.bare(label)
        let candidates = chapters.filter { ChapterDirectory.bare($0.title) == bare }
        return candidates.count == 1 ? candidates[0] : nil
    }

}
