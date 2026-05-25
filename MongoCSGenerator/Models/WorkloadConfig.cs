namespace MongoCSGenerator.Models;

public class WorkloadConfig
{
    public string ConnectionString { get; set; } = string.Empty;
    public string DatabaseName { get; set; } = string.Empty;
    public string CollectionsCsv { get; set; } = string.Empty;
    public int OpsPerSecond { get; set; } = 10;
    public bool DoInserts { get; set; } = true;
    public bool DoUpdates { get; set; }
    public bool DoDeletes { get; set; }

    public List<string> GetCollections() =>
        CollectionsCsv.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .ToList();
}
