using Microsoft.Data.Sqlite;

namespace MedCore.Core.Data;

public sealed partial class BankStore
{
    private static SqliteConnection OpenBackup(string path, SqliteOpenMode mode)
    {
        var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = path, Mode = mode, Pooling = false }.ToString());
        connection.Open();
        return connection;
    }

    public void WriteSnapshot(string destination, bool overwrite = false)
    {
        var path = Path.GetFullPath(destination);
        if (string.Equals(path, Path.GetFullPath(_db.DataSource), StringComparison.OrdinalIgnoreCase))
            throw new IOException("请选择学习数据库以外的备份位置。");
        var temporary = Path.Combine(Path.GetDirectoryName(path)!, $".medcore-{Guid.NewGuid():N}.sqlite");
        try
        {
            using (var copy = OpenBackup(temporary, SqliteOpenMode.ReadWriteCreate))
            {
                _db.BackupDatabase(copy);
                using var command = copy.CreateCommand();
                command.CommandText = "PRAGMA journal_mode=DELETE";
                command.ExecuteScalar();
            }
            File.Move(temporary, path, overwrite);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }

    public void RestoreSnapshot(string input, string safetyPath, IEnumerable<Models.Question> questions)
    {
        var folder = Path.Combine(DataDirectory, ".restore-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        try
        {
            // Validate and migrate a private copy before modifying the active connection.
            var stagedPath = Path.Combine(folder, "private-v2.sqlite");
            using (var inputDb = OpenBackup(input, SqliteOpenMode.ReadOnly))
            using (var staged = OpenBackup(stagedPath, SqliteOpenMode.ReadWriteCreate))
                inputDb.BackupDatabase(staged);
            using (var staged = OpenBackup(stagedPath, SqliteOpenMode.ReadOnly))
            {
                using var check = staged.CreateCommand();
                check.CommandText = "PRAGMA quick_check";
                if (!Equals(check.ExecuteScalar(), "ok")) throw new InvalidDataException("备份文件未通过数据库完整性检查。");
                // Both tables predate optional indices and identify a MedCore private database.
                check.CommandText = "SELECT id,textbook,prompt,options,answer,explanation,stem_hash,payload FROM private_questions LIMIT 0";
                check.ExecuteNonQuery();
                check.CommandText = "SELECT id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision,edition_id FROM private_knowledge LIMIT 0";
                check.ExecuteNonQuery();
            }
            using var restored = new BankStore(folder);
            restored.PopulateLevels(questions);
            _ = restored.Stats();
            _ = restored.AllAnnotations();
            WriteSnapshot(safetyPath);
            // SQLite backs up into a transaction on the destination and rolls it back on failure.
            restored._db.BackupDatabase(_db);
        }
        finally
        {
            // Pooling would otherwise keep the staging database open on Windows.
            if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
        }
    }
}
