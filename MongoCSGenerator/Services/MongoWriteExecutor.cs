using MongoDB.Bson;
using MongoDB.Driver;
using MongoCSGenerator.Models;

namespace MongoCSGenerator.Services;

public static class MongoWriteExecutor
{
    private static readonly Random Rng = new();

    public static async Task<OperationMetric> ExecuteAsync(
        IMongoDatabase db, string collectionName, string opType, CancellationToken ct)
    {
        var collection = db.GetCollection<BsonDocument>(collectionName);
        var metric = new OperationMetric
        {
            Collection = collectionName,
            OperationType = opType
        };

        try
        {
            switch (opType)
            {
                case "Insert":
                    var doc = new BsonDocument
                    {
                        { "generatedBy", "MongoCSGenerator" },
                        { "value", Rng.Next(1, 100000) },
                        { "label", $"item-{Rng.Next(1, 10000)}" },
                        { "createdAt", DateTime.UtcNow }
                    };
                    await collection.InsertOneAsync(doc, cancellationToken: ct);
                    break;

                case "Update":
                    var filter = Builders<BsonDocument>.Filter.Exists("generatedBy");
                    var update = Builders<BsonDocument>.Update
                        .Set("value", Rng.Next(1, 100000))
                        .Set("updatedAt", DateTime.UtcNow);
                    var updateResult = await collection.UpdateOneAsync(filter, update, cancellationToken: ct);
                    if (updateResult.MatchedCount == 0)
                    {
                        // No docs to update — insert one instead so future updates work
                        await collection.InsertOneAsync(new BsonDocument
                        {
                            { "generatedBy", "MongoCSGenerator" },
                            { "value", Rng.Next(1, 100000) },
                            { "createdAt", DateTime.UtcNow }
                        }, cancellationToken: ct);
                    }
                    break;

                case "Delete":
                    var delFilter = Builders<BsonDocument>.Filter.Exists("generatedBy");
                    await collection.DeleteOneAsync(delFilter, ct);
                    break;
            }

            metric.Success = true;
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            metric.Success = false;
            metric.Error = ex.Message;
        }

        metric.Timestamp = DateTime.UtcNow;
        return metric;
    }
}
