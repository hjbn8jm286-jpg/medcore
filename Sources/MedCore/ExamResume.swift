import Foundation

/// 考试中断恢复的选择逻辑。
///
/// 抽成独立函数的原因：`PaperView.onAppear` 里原来的写法是
/// `attempts.first(where: { !$0.recorded })` 再去找试卷——如果这条最新的未完成记录
/// 对应试卷已被删除，整段恢复逻辑直接跳过，**连带挡住了后面本来可以恢复的考试**。
/// 这里改为逐条向后找"未完成且试卷仍在"的第一条，并让自检能直接断言。
@MainActor
enum ExamResume {
    struct Match {
        let attempt: ExamAttempt
        let paper: FixedExam
    }

    /// 未提交（`recorded == false`）且试卷仍存在的最近一条记录。
    static func interrupted(attempts: [ExamAttempt], papers: [FixedExam]) -> Match? {
        guard !papers.isEmpty else { return nil }
        let byID = Dictionary(papers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for attempt in attempts where !attempt.recorded {
            if let paper = byID[attempt.paperID] { return Match(attempt: attempt, paper: paper) }
        }
        return nil
    }

    /// 恢复时是否已超时（超时的考试仍要恢复，进入后由计时器自动交卷）。
    static func isExpired(_ attempt: ExamAttempt, now: Date = Date()) -> Bool {
        now >= attempt.deadline
    }

    /// 剩余秒数（已超时为 0）。
    static func remaining(_ attempt: ExamAttempt, now: Date = Date()) -> TimeInterval {
        max(0, attempt.deadline.timeIntervalSince(now))
    }
}
