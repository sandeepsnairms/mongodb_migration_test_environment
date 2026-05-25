# MongoDB Change Stream Generator

A Blazor Server app that generates configurable write traffic (insert/update/delete) against MongoDB collections and visualizes operations in real time. Designed for testing MongoDB change streams, migration validation, and load testing.

## Features

- **Configurable Workload**: Set connection string, database, collections, ops/sec, and operation types (insert/update/delete)
- **Real-Time Dashboard**: Live charts (Chart.js small multiples) showing ops/sec per collection via SignalR
- **Write Status Panel**: Live success/error counts and recent error details on the admin page
- **Admin/User Auth**: Cookie-based authentication with separate admin and user roles
- **Config Persistence**: Form fields (except connection string) are retained in memory after stopping a workload
- **Password Persistence**: Passwords survive redeployments (stored in `D:\home\data` on Azure)

## Architecture

```
.NET 8 Blazor Server
├── Pages/
│   ├── _Host.cshtml          — Entry point, loads Chart.js + SignalR JS
│   ├── Login.cshtml           — Razor Page for cookie auth
│   ├── Setup.cshtml           — First-run password setup
│   ├── Admin.razor            — Workload config, start/stop, write status, password mgmt
│   └── Dashboard.razor        — Real-time small multiples charts (user view)
├── Services/
│   ├── WorkloadService        — Singleton, runs background write loop at configured rate
│   ├── MongoWriteExecutor     — Executes insert/update/delete against MongoDB
│   ├── MetricsCollector       — Buffers metrics, flushes every 1s, broadcasts via SignalR
│   └── PasswordService        — BCrypt password hashing, persistent storage
├── Hubs/
│   └── MetricsHub             — SignalR hub for ReceiveMetrics, WorkloadStatus, WriteStatus
├── Models/
│   ├── WorkloadConfig         — Connection string, DB, collections CSV, ops/sec, op types
│   ├── MetricsSnapshot        — Per-second aggregated counts by collection
│   ├── OperationMetric        — Individual operation result (success/error)
│   └── WriteError             — Error details (timestamp, collection, op type, message)
└── wwwroot/js/
    └── chart-interop.js       — Small multiples Chart.js rendering
```

## Prerequisites

- [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0)
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (for deployment)
- A MongoDB instance with replica set enabled (required for change streams)

## Run Locally

```powershell
cd MongoCSGenerator
dotnet run
```

Open `https://localhost:5001`. On first visit, set admin and user passwords.

## Deploy to Azure

### Quick Deploy (PowerShell)

```powershell
.\deploy\deploy.ps1 `
    -ResourceGroupName "MyResourceGroup" `
    -Location "westus2" `
    -AppName "my-mongo-cs-gen"
```

### Deploy Parameters

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `ResourceGroupName` | Yes | — | Azure resource group |
| `Location` | Yes | — | Azure region (e.g., `westus2`) |
| `AppName` | Yes | — | Web app name (must be globally unique) |
| `AppServicePlanName` | No | `<AppName>-plan` | App Service Plan name |
| `Sku` | No | `B1` | App Service SKU |

### What Gets Created

- **App Service Plan**: Windows, B1 SKU, Always On enabled
- **Web App**: .NET 8, WebSockets enabled (for SignalR)

## Usage

### Admin Page (`/admin`)

1. Enter MongoDB connection string, database name, and collections (comma-separated)
2. Set ops/sec and check desired operation types
3. Click **Start Workload**
4. Monitor the **Write Status** panel for live success/error counts
5. Click **Stop** to halt — form fields are preserved for next run

### Dashboard (`/dashboard`)

- One mini chart per collection plus a total chart
- Auto-updates via SignalR (1 data point/sec, 5 min rolling window)
- Shows workload status banner (running/stopped)

### Roles

| Role | Access |
|------|--------|
| **Admin** | Start/stop workloads, configure settings, change passwords, view write status |
| **User** | View dashboard only |

## Connection String Format

```
mongodb://username:password@host:27017/?directConnection=true
```

Use `directConnection=true` when connecting through an Azure Load Balancer.

## Security

- Passwords are hashed with BCrypt (never stored in plain text)
- Connection strings are kept in memory only — never persisted to disk
- Cookie authentication with role-based access
- HTTPS enforced on Azure
