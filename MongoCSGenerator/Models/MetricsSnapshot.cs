namespace MongoCSGenerator.Models;

public class MetricsSnapshot
{
    public DateTime Timestamp { get; set; }
    public int InsertCount { get; set; }
    public int UpdateCount { get; set; }
    public int DeleteCount { get; set; }
    // Key: collection name, Value: { Insert, Update, Delete counts }
    public Dictionary<string, CollectionOps> ByCollection { get; set; } = new();
}

public class CollectionOps
{
    public int InsertCount { get; set; }
    public int UpdateCount { get; set; }
    public int DeleteCount { get; set; }
}

public class WriteError
{
    public DateTime Timestamp { get; set; }
    public string Collection { get; set; } = string.Empty;
    public string OperationType { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
}
