namespace MongoCSGenerator.Models;

public class OperationMetric
{
    public DateTime Timestamp { get; set; } = DateTime.UtcNow;
    public string Collection { get; set; } = string.Empty;
    public string OperationType { get; set; } = string.Empty; // Insert, Update, Delete
    public bool Success { get; set; }
    public string? Error { get; set; }
}
