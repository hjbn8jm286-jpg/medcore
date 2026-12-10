using System;
using System.Collections.Generic;
using System.Linq;

namespace MedCore.App.Data;

public sealed class SubjectResourcePlan
{
	public sealed record Category(string Title, IReadOnlyList<SubjectResourcePlan> Courses);

	public string Id { get; }

	public string Title { get; }

	public string DisplayTitle { get; }

	public IReadOnlyList<string> Aliases { get; }

	public static IReadOnlyList<Category> Categories { get; } = Array.AsReadOnly(new Category[6]
	{
		new Category("中医基础学科", Array.AsReadOnly(new SubjectResourcePlan[4]
		{
			new SubjectResourcePlan("tcm-foundations", "中医基础理论", null),
			new SubjectResourcePlan("tcm-diagnostics", "中医诊断学", null),
			new SubjectResourcePlan("chinese-materia-medica", "中药学", null),
			new SubjectResourcePlan("formulas", "方剂学", null)
		})),
		new Category("中医经典学科", Array.AsReadOnly(new SubjectResourcePlan[4]
		{
			new SubjectResourcePlan("huangdi-neijing", "黄帝内经", "内经选读"),
			new SubjectResourcePlan("shanghan-lun", "伤寒论", "伤寒论选读"),
			new SubjectResourcePlan("jingui-yaolue", "金匮要略", null),
			new SubjectResourcePlan("wenbing", "温病学", null)
		})),
		new Category("中医临床学科", Array.AsReadOnly(new SubjectResourcePlan[21]
		{
			new SubjectResourcePlan("tcm-internal-medicine", "中医内科学", null),
			new SubjectResourcePlan("tcm-surgery", "中医外科学", null),
			new SubjectResourcePlan("tcm-gynecology", "中医妇科学", null),
			new SubjectResourcePlan("tcm-pediatrics", "中医儿科学", null),
			new SubjectResourcePlan("tcm-orthopedics", "中医骨伤学", "中医骨伤科学"),
			new SubjectResourcePlan("acupuncture", "针灸学", null),
			new SubjectResourcePlan("tuina", "推拿学", null),
			new SubjectResourcePlan("meridians-acupoints", "经络腧穴学", null),
			new SubjectResourcePlan("needling-moxibustion", "刺法灸法学", null),
			new SubjectResourcePlan("acupuncture-therapeutics", "针灸治疗学", null),
			new SubjectResourcePlan("experimental-acupuncture", "实验针灸学", null),
			new SubjectResourcePlan("acupuncture-schools", "各家针灸学说", null, "各家针灸推拿学说"),
			new SubjectResourcePlan("acupuncture-classics", "针灸推拿医籍选读", null, "针推医籍选读", "针灸医籍选读"),
			new SubjectResourcePlan("tuina-techniques", "推拿手法学", null),
			new SubjectResourcePlan("tuina-exercises", "推拿功法学", null),
			new SubjectResourcePlan("tuina-therapeutics", "推拿治疗学", null),
			new SubjectResourcePlan("pediatric-tuina", "小儿推拿学", null),
			new SubjectResourcePlan("acupoint-anatomy", "腧穴解剖学", null),
			new SubjectResourcePlan("neurological-localization", "神经定位诊断学", null),
			new SubjectResourcePlan("acupotomy", "针刀医学", null),
			new SubjectResourcePlan("tcm-exercises", "中医功法学", null)
		})),
		new Category("西医基础", Array.AsReadOnly(new SubjectResourcePlan[12]
		{
			new SubjectResourcePlan("anatomy", "人体解剖学", null),
			new SubjectResourcePlan("regional-anatomy", "局部解剖学", null),
			new SubjectResourcePlan("neuroanatomy", "神经解剖学", null),
			new SubjectResourcePlan("histology-embryology", "组织学与胚胎学", "组织胚胎学"),
			new SubjectResourcePlan("physiology", "生理学", null),
			new SubjectResourcePlan("biochemistry", "生物化学", null),
			new SubjectResourcePlan("pathology", "病理学", null),
			new SubjectResourcePlan("pharmacology", "药理学", null),
			new SubjectResourcePlan("immunology", "医学免疫学", "免疫学基础与病原生物学（医学免疫学）"),
			new SubjectResourcePlan("diagnostics", "诊断学基础", null),
			new SubjectResourcePlan("pathophysiology", "病理生理学", null),
			new SubjectResourcePlan("microbiology", "医学微生物学", null)
		})),
		new Category("人文、伦理与法规学科", Array.AsReadOnly(new SubjectResourcePlan[2]
		{
			new SubjectResourcePlan("medical-ethics", "医学伦理学", null),
			new SubjectResourcePlan("health-law", "卫生法规", "卫生法学")
		})),
		new Category("西医临床学科", Array.AsReadOnly(new SubjectResourcePlan[4]
		{
			new SubjectResourcePlan("infectious-diseases", "传染病学", null),
			new SubjectResourcePlan("imaging", "医学影像学", null),
			new SubjectResourcePlan("internal-medicine", "西医内科学", null),
			new SubjectResourcePlan("surgery", "西医外科学", null)
		}))
	});

	public static IReadOnlyList<SubjectResourcePlan> BuiltIn { get; } = Categories.SelectMany((Category c) => c.Courses).ToArray();

	private SubjectResourcePlan(string id, string title, string? displayTitle = null, params string[] aliases)
	{
		Id = id;
		Title = title;
		DisplayTitle = displayTitle ?? title;
		Aliases = aliases;
	}

	public static SubjectResourcePlan? FindByTitle(string title)
	{
		return BuiltIn.FirstOrDefault((SubjectResourcePlan c) => c.Title == title || c.DisplayTitle == title || c.Aliases.Contains(title, StringComparer.Ordinal));
	}
}
