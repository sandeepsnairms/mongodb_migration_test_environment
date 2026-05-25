# MongoDB Migration Test Environment

A toolkit for deploying MongoDB on Azure and generating write traffic to test change streams, migration validation, and load testing.

## Components

### [MongoVM/](MongoVM/)

Automated deployment of a MongoDB instance on an Azure VM with change stream support.

- Provisions a full Azure infrastructure (VM, VNet, Load Balancer, NSG, data disk)
- Native MongoDB installation from official repository (no Docker)
- Single-node replica set for change stream support
- Standard Load Balancer with TCP Reset and 60-minute idle timeout
- Configurable VM size, disk type (including Premium SSD v2), and IOPS
- Auto-generates secure credentials

### [MongoCSGenerator/](MongoCSGenerator/)

A Blazor Server app that generates configurable write traffic against MongoDB collections and visualizes operations in real time.

- Configurable workload: set connection string, database, collections, ops/sec, and operation types (insert/update/delete)
- Real-time dashboard with Chart.js small multiples via SignalR
- Live success/error counts and recent error details
- Cookie-based authentication with admin and user roles
- Deployable to Azure App Service

## Quick Start

### 1. Deploy MongoDB VM

```powershell
cd MongoVM
.\Deploy-MongoDBOnAzure.ps1 `
    -SubscriptionId "your-subscription-id" `
    -ResourceGroupName "MongoDBMigrationTestRG" `
    -Location "westus2" `
    -VMName "CSEnabledMongoDB" `
    -VCores 4 `
    -MemoryGB 16
```

### 2. Run the Change Stream Generator

```powershell
cd MongoCSGenerator
dotnet run
```

Open `https://localhost:5001`, set passwords on first visit, then configure and start a workload on the Admin page.

## Prerequisites

- [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0)
- [Azure PowerShell module](https://learn.microsoft.com/powershell/azure/install-azure-powershell) (for VM deployment)
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (for App Service deployment)

## Repository Structure

```
├── MongoVM/                    # Azure VM deployment scripts
│   ├── Deploy-MongoDBOnAzure.ps1   # Main deployment script
│   ├── install-mongodb.sh          # MongoDB installation (runs on VM)
│   └── README.md
├── MongoCSGenerator/           # Blazor Server write traffic generator
│   ├── Pages/                  # Razor pages (Admin, Dashboard, Login, Setup)
│   ├── Services/               # WorkloadService, MongoWriteExecutor, MetricsCollector
│   ├── Hubs/                   # SignalR hub for real-time metrics
│   ├── Models/                 # WorkloadConfig, MetricsSnapshot, OperationMetric
│   ├── deploy/                 # Azure App Service deployment (Bicep + PowerShell)
│   └── README.md
└── .gitignore
```
