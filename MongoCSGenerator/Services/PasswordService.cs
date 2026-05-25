using System.Text.Json;

namespace MongoCSGenerator.Services;

public class PasswordService
{
    private readonly string _filePath;
    private PasswordData? _cache;
    private readonly object _lock = new();

    public PasswordService(IWebHostEnvironment env)
    {
        // Use D:\home\data on Azure (persists across deployments), fallback to App_Data locally
        var baseDir = Environment.GetEnvironmentVariable("HOME");
        var dataDir = !string.IsNullOrEmpty(baseDir)
            ? Path.Combine(baseDir, "data", "MongoCSGenerator")
            : Path.Combine(env.ContentRootPath, "App_Data");
        Directory.CreateDirectory(dataDir);
        _filePath = Path.Combine(dataDir, "passwords.json");
    }

    public bool IsSetupComplete
    {
        get
        {
            lock (_lock)
            {
                return Load() != null;
            }
        }
    }

    public void SetPasswords(string adminPassword, string userPassword)
    {
        lock (_lock)
        {
            var data = new PasswordData
            {
                AdminHash = BCrypt.Net.BCrypt.HashPassword(adminPassword),
                UserHash = BCrypt.Net.BCrypt.HashPassword(userPassword)
            };
            var json = JsonSerializer.Serialize(data);
            File.WriteAllText(_filePath, json);
            _cache = data;
        }
    }

    public bool VerifyAdmin(string password)
    {
        lock (_lock)
        {
            var data = Load();
            return data != null && BCrypt.Net.BCrypt.Verify(password, data.AdminHash);
        }
    }

    public bool VerifyUser(string password)
    {
        lock (_lock)
        {
            var data = Load();
            return data != null && BCrypt.Net.BCrypt.Verify(password, data.UserHash);
        }
    }

    public void ChangeAdminPassword(string newPassword)
    {
        lock (_lock)
        {
            var data = Load() ?? throw new InvalidOperationException("Not set up yet.");
            data.AdminHash = BCrypt.Net.BCrypt.HashPassword(newPassword);
            File.WriteAllText(_filePath, JsonSerializer.Serialize(data));
            _cache = data;
        }
    }

    public void ChangeUserPassword(string newPassword)
    {
        lock (_lock)
        {
            var data = Load() ?? throw new InvalidOperationException("Not set up yet.");
            data.UserHash = BCrypt.Net.BCrypt.HashPassword(newPassword);
            File.WriteAllText(_filePath, JsonSerializer.Serialize(data));
            _cache = data;
        }
    }

    private PasswordData? Load()
    {
        if (_cache != null) return _cache;
        if (!File.Exists(_filePath)) return null;
        var json = File.ReadAllText(_filePath);
        _cache = JsonSerializer.Deserialize<PasswordData>(json);
        return _cache;
    }

    private class PasswordData
    {
        public string AdminHash { get; set; } = string.Empty;
        public string UserHash { get; set; } = string.Empty;
    }
}
