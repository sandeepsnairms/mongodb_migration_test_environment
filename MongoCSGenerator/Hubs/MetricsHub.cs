using Microsoft.AspNetCore.SignalR;

namespace MongoCSGenerator.Hubs;

public class MetricsHub : Hub
{
    // Server-to-client methods:
    // ReceiveMetrics(timestamp, insertCount, updateCount, deleteCount, byCollection)
    // WorkloadStatus(isRunning, opsPerSecond, collections)
}
