using MongoDB.Driver;
using MongoCSGenerator.Models;

namespace MongoCSGenerator.Services;

public class WorkloadService
{
    private readonly MetricsCollector _metrics;
    private readonly ILogger<WorkloadService> _logger;
    private readonly object _lock = new();
    private CancellationTokenSource? _cts;
    private Task? _runningTask;

    public WorkloadService(MetricsCollector metrics, ILogger<WorkloadService> logger)
    {
        _metrics = metrics;
        _logger = logger;
    }

    public bool IsRunning { get; private set; }
    public WorkloadConfig? CurrentConfig { get; private set; }
    public WorkloadConfig? LastConfig { get; private set; }

    public bool Start(WorkloadConfig config)
    {
        lock (_lock)
        {
            if (IsRunning) return false;

            _cts = new CancellationTokenSource();
            IsRunning = true;
            CurrentConfig = config;
            LastConfig = new WorkloadConfig
            {
                DatabaseName = config.DatabaseName,
                CollectionsCsv = config.CollectionsCsv,
                OpsPerSecond = config.OpsPerSecond,
                DoInserts = config.DoInserts,
                DoUpdates = config.DoUpdates,
                DoDeletes = config.DoDeletes
            };
            _runningTask = Task.Run(() => RunAsync(config, _cts.Token));
            return true;
        }
    }

    public void Stop()
    {
        lock (_lock)
        {
            if (!IsRunning) return;
            _cts?.Cancel();
            IsRunning = false;
            CurrentConfig = null;
        }
    }

    private async Task RunAsync(WorkloadConfig config, CancellationToken ct)
    {
        MongoClient? client = null;
        try
        {
            client = new MongoClient(config.ConnectionString);
            var db = client.GetDatabase(config.DatabaseName);
            var collections = config.GetCollections();
            var opTypes = new List<string>();
            if (config.DoInserts) opTypes.Add("Insert");
            if (config.DoUpdates) opTypes.Add("Update");
            if (config.DoDeletes) opTypes.Add("Delete");

            if (collections.Count == 0 || opTypes.Count == 0)
            {
                _logger.LogWarning("No collections or operation types configured.");
                return;
            }

            var delayMs = 1000.0 / config.OpsPerSecond;
            var rng = new Random();

            while (!ct.IsCancellationRequested)
            {
                var collection = collections[rng.Next(collections.Count)];
                var opType = opTypes[rng.Next(opTypes.Count)];

                var metric = await MongoWriteExecutor.ExecuteAsync(db, collection, opType, ct);
                _metrics.Record(metric);

                if (!metric.Success)
                    _logger.LogWarning("Op failed on {Collection}: {Error}", collection, metric.Error);

                await Task.Delay(TimeSpan.FromMilliseconds(delayMs), ct);
            }
        }
        catch (OperationCanceledException)
        {
            _logger.LogInformation("Workload stopped.");
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Workload crashed.");
        }
        finally
        {
            lock (_lock)
            {
                IsRunning = false;
                CurrentConfig = null;
            }
        }
    }
}
