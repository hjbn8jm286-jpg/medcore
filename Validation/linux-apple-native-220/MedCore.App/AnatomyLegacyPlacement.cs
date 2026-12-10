namespace MedCore.App;

// Reviewed against the 6th edition's table of contents. This is a presentation route
// keyed by exact ISBN, signed package UUID and local row ID, not an edit to signed data.
internal static class AnatomyLegacyPlacement
{
    internal const string Edition="9787524700302";
    const string Mixed="E1CB0001-0000-4000-8000-000000000001:";
    const string Senses="E1CB0010-0000-4000-8000-000000000012:";
    internal record Row(string Chapter,string Section,string[] Also);
    const string Dig="第二章 消化系统", Res="第三章 呼吸系统", Uri="第四章 泌尿系统",
        Rep="第五章 生殖系统", Cir="第六章 循环系统", End="第七章 内分泌系统", Sen="第八章 感觉器";
    static Row R(string c,string s,params string[] also)=>new(c,s,also);
    internal static Row? Find(string id,string? isbn,string rawChapter)
    {
        if(isbn!=Edition)return null;
        var chapter=rawChapter.Trim();
        if(chapter is "第一节 运动系统" or "运动系统")return R("第一章 运动系统","");
        if(chapter is "循环系统" or "循环系统知识点")return R(Cir,"");
        var colon=id.IndexOf(':');
        if(colon<0||!int.TryParse(id.AsSpan(colon+1),out var n))return null;
        var prefix=id[..(colon+1)];
        if(prefix==Mixed)
        {
            if(chapter=="循环系统复习" && n==101)return R(Cir,"第二节 心血管系统");
            if(chapter=="感觉器内分泌复习" && n is 175 or 178)return R(Sen,"第三节 前庭蜗器");
            if(chapter!="内脏学复习")return null;
            if(n is >=190 and <=219 or >=270 and <=279 or 260)
            {
                var section=n switch{
                    192 or 193 or 205 or 206 or 209 or 216 or 219 or 273 or 275 => "第三节 消化腺",
                    198 or 260 => "第四节 腹膜",
                    _ => "第二节 消化管"};
                return n switch {194 or 210 or 213 => R(Dig,section,Res),260=>R(Dig,section,Rep),_=>R(Dig,section)};
            }
            if(n is >=220 and <=239 or >=280 and <=284)
            {
                var section=n switch{
                    220 or 227 or 228 or 284 => "第三节 肺",
                    230 or 238 or 239 or 280 or 282 => "第四节 胸膜和纵隔",
                    _ => "第二节 肺外呼吸道"};
                return n==236 ? R(Res,section,Dig) : R(Res,section);
            }
            if(n is >=240 and <=249 or 256 or 285)
            {
                var section=n switch{
                    241 or 242 or 243 or 247 or 248 => "第二节 肾",
                    244 or 246 => "第三节 输尿管",
                    256 => "第五节 尿道",
                    _ => "第四节 膀胱"};
                return n switch {244 or 246=>R(Uri,section,Cir),256=>R(Uri,section,Rep),285=>R(Uri,section,Rep,Dig),_=>R(Uri,section)};
            }
            if(n is >=250 and <=269 or >=286 and <=289)
            {
                var section=n is 250 or 253 or 255 or 258 or 261 or 262 or 263 or 264 or 267 or 269 or 286
                    ? "第二节 男性生殖系统" : "第三节 女性生殖系统";
                return n==257 ? R(Rep,section,Dig) : R(Rep,section);
            }
        }
        if(prefix==Senses && chapter=="感觉器与内分泌系统")
        {
            if(n is >=16 and <=20)return n==18 ? R(End,"第一节 概述",Cir) : R(End,"第二节 内分泌腺");
            if(n is >=1 and <=24 and not (10 or 13))
                return R(Sen,n is 3 or 5 or 11 or 21 or 22 ? "第三节 前庭蜗器" : "第二节 视器");
        }
        return null;
    }
}
