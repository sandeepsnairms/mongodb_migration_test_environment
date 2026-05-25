using System.Collections.Concurrent;
using MongoCSGenerator.Hubs;
using MongoCSGenerator.Models;
using Microsoft.AspNetCore.SignalR;

namespace MongoCSGenerator.Services;

public class MetricsCollector
{
    private readonly ConcurrentQueue<OperationMetric> _buffer = new();
    private readonly IHubContext<MetricsHub> _hubContext;
    private readonly IServiceProvider _sp;
    private WorkloadService? _workloadService;
    private readonly Timer _timer;
    private readonly object _lock = new();
    private readonly object _errorLock = new();
    private readonly List<WriteError> _recentErrors = new();
    private long _totalSuccessCount;
    private long _totalErrorCount;

    public MetricsCollector(IHubContext<MetricsHub> hubContext, IServiceProvider sp)
    {
        _hubContext = hubContext;
        _sp = sp;
        _timer = new Timer(Flush, null, TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(1));
    }

    private WorkloadService WorkloadSvc => _workloadService ??= _sp.GetRequiredService<WorkloadService>();

    public void Record(OperationMetric metric)
    {
        _buffer.Enqueue(metric);
    }

    public List<MetricsSnapshot> RecentSnapshots { get; } = new();

    private void Flush(object? state)
    {
        var metrics = new List<OperationMetric>();
        while (_buffer.TryDequeue(out var m))
            metrics.Add(m);

        var byCollection = new Dictionary<string, CollectionOps>();
        foreach (var m in metrics.Where(m => m.Success))
        {
            if (!byCollection.TryGetValue(m.Collection, out var ops))
            {
                ops = new CollectionOps();
                byCollection[m.Collection] = ops;
            }
            switch (m.OperationType)
            {
                case "Insert": ops.InsertCount++; break;
                case "Update": ops.UpdateCount++; break;
                case "Delete": ops.DeleteCount++; break;
            }
        }

        // Track errors
        var failedMetrics = metrics.Where(m => !m.Success).ToList();
        var successCount = metrics.Count(m => m.Success);
        Interlocked.Add(ref _totalSuccessCount, successCount);
        Interlocked.Add(ref _totalErrorCount, failedMetrics.Count);

        if (failedMetrics.Count > 0)
        {
            lock (_errorLock)
            {
                foreach (var fm in failedMetrics)
                {
                    _recentErrors.Add(new WriteError
                    {
                        Timestamp = fm.Timestamp,
                        Collection = fm.Collection,
                        OperationType = fm.OperationType,
                        Message = fm.Error ?? "Unknown error"
                    });
                }
                // Keep only last 50 errors
                if (_recentErrors.Count > 50)
                    _recentErrors.RemoveRange(0, _recentErrors.Count - 50);
            }
        }

        var snapshot = new MetricsSnapshot
        {
            Timestamp = DateTime.UtcNow,
            InsertCount = metrics.Count(m => m.OperationType == "Insert" && m.Success),
            UpdateCount = metrics.Count(m => m.OperationType == "Update" && m.Success),
            DeleteCount = metrics.Count(m => m.OperationType == "Delete" && m.Success),
            ByCollection = byCollection
        };

        lock (_lock)
        {
            RecentSnapshots.Add(snapshot);
            var cutoff = DateTime.UtcNow.AddMinutes(-5);
            RecentSnapshots.RemoveAll(s => s.Timestamp < cutoff);
        }

        _hubContext.Clients.All.SendAsync("ReceiveMetrics",
            snapshot.Timestamp.ToString("o"),
            snapshot.InsertCount,
            snapshot.UpdateCount,
            snapshot.DeleteCount,
            snapshot.ByCollection);

        // Broadcast workload status so dashboard auto-refreshes
        var cfg = WorkloadSvc.CurrentConfig;
        _hubContext.Clients.All.SendAsync("WorkloadStatus",
            WorkloadSvc.IsRunning,
            cfg?.OpsPerSecond ?? 0,
            cfg?.CollectionsCsv ?? "");

        // Broadcast write status (errors + counts)
        List<WriteError> errorsSnapshot;
        lock (_errorLock)
        {
            errorsSnapshot = _recentErrors.ToList();
        }
        _hubContext.Clients.All.SendAsync("WriteStatus",
            Interlocked.Read(ref _totalSuccessCount),
            Interlocked.Read(ref _totalErrorCount),
            failedMetrics.Count,
            errorsSnapshot.TakeLast(10).Select(e => new
            {
                e.Timestamp,
                e.Collection,
                e.OperationType,
                e.Message
            }));
    }

    public void ClearErrors()
    {
        lock (_errorLock) { _recentErrors.Clear(); }
        Interlocked.Exchange(ref _totalSuccessCount, 0);
        Interlocked.Exchange(ref _totalErrorCount, 0);
    }

    public List<MetricsSnapshot> GetSnapshots()
    {
        lock (_lock)
        {
            return RecentSnapshots.ToList();
        }
    }
}
