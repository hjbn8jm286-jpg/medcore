using MedCore.Core.Models;

namespace MedCore.Core.Data;

public sealed record KnowledgeNode(string Id, string Textbook, string Chapter, string Name, string Title);

public sealed record KnowledgeEdge(string FromQuestionId, string ToKnowledgeId, string Role, double Confidence);

/// <summary>
/// 知识点与题目的多对多关联（KnowledgeLink）。
/// 与 macOS 版同构：knowledge_nodes / question_knowledge 两张表的关系模型，
/// 这里从题库自身的 textbook/chapter/knowledge 字段构建，保证与题目来源一致。
/// </summary>
public sealed class KnowledgeGraph
{
    private readonly Dictionary<string, KnowledgeNode> _nodes = new(StringComparer.Ordinal);
    private readonly Dictionary<string, List<KnowledgeEdge>> _byKnowledge = new(StringComparer.Ordinal);
    private readonly Dictionary<string, List<KnowledgeEdge>> _byQuestion = new(StringComparer.Ordinal);

    public IReadOnlyCollection<KnowledgeNode> Nodes => _nodes.Values;

    public static string MakeId(string textbook, string chapter, string name)
    {
        var raw = $"{textbook}\u001f{chapter}\u001f{name}";
        var bytes = System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(raw));
        return "k_" + Convert.ToHexString(bytes)[..16].ToLowerInvariant();
    }

    public void Build(IEnumerable<Question> questions)
    {
        _nodes.Clear(); _byKnowledge.Clear(); _byQuestion.Clear();
        foreach (var q in questions)
        {
            var name = string.IsNullOrWhiteSpace(q.Knowledge) ? q.Chapter : q.Knowledge;
            if (string.IsNullOrWhiteSpace(name)) continue;
            var id = MakeId(q.Textbook, q.Chapter, name);
            if (!_nodes.ContainsKey(id))
                _nodes[id] = new KnowledgeNode(id, q.Textbook, q.Chapter, name, name);

            var edge = new KnowledgeEdge(q.Id, id, "属于", 1.0);
            if (!_byKnowledge.TryGetValue(id, out var list)) _byKnowledge[id] = list = new List<KnowledgeEdge>();
            list.Add(edge);
            if (!_byQuestion.TryGetValue(q.Id, out var ql)) _byQuestion[q.Id] = ql = new List<KnowledgeEdge>();
            ql.Add(edge);
        }
    }

    public IReadOnlyList<KnowledgeEdge> EdgesOfQuestion(string questionId) =>
        _byQuestion.TryGetValue(questionId, out var list) ? list : Array.Empty<KnowledgeEdge>();

    public IReadOnlyList<KnowledgeEdge> EdgesOfKnowledge(string knowledgeId) =>
        _byKnowledge.TryGetValue(knowledgeId, out var list) ? list : Array.Empty<KnowledgeEdge>();

    /// <summary>按知识点分组统计，供知识点界面展示。</summary>
    public IEnumerable<(KnowledgeNode Node, int Count)> Summary() =>
        _nodes.Values
            .Select(n => (n, EdgesOfKnowledge(n.Id).Count))
            .Where(x => x.Item2 > 0)
            .OrderByDescending(x => x.Item2);
}
