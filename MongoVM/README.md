# MongoDB on Azure - Automated Deployment

Automated PowerShell script to deploy MongoDB with change stream support on Azure VM using native installation.

## Features

- Single-node replica set (required for change streams)
- Public internet access via Standard Load Balancer (TCP Reset enabled)
- Native MongoDB installation from official repository (no Docker)
- Authentication enabled
- Configurable firewall rules
- Premium SSD v2 support with configurable IOPS/throughput
- Automatic resource provisioning
- Reuses existing resource groups

## Prerequisites

```powershell
# Install Azure PowerShell
Install-Module -Name Az

# Login to Azure
Connect-AzAccount
```

## Usage

### Complete Example with All Parameters

```powershell
.\Deploy-MongoDBOnAzure.ps1 `
    -SubscriptionId "your-subscription-id" `
    -ResourceGroupName "MongoDBMigrationTestRG" `
    -Location "westus2" `
    -VMName "CSEnabledMongoDB" `
    -VCores 8 `
    -MemoryGB 32 `
    -DiskSizeGB 4096 `
    -DiskType "Premium_LRS" `
    -MongoDBVersion "7.0" `
    -MongoDBPort 27017 `
    -AllowedIPRanges "0.0.0.0/0" `
    -AdminUsername "azureuser" `
    -MongoRootUsername "mongoadmin"
```

### With Premium SSD v2 (Configurable IOPS/Throughput)

```powershell
.\Deploy-MongoDBOnAzure.ps1 `
    -SubscriptionId "your-subscription-id" `
    -ResourceGroupName "MongoDBMigrationTestRG" `
    -Location "westus2" `
    -VMName "CSEnabledMongoDB" `
    -VCores 8 `
    -MemoryGB 32 `
    -DiskSizeGB 4096 `
    -DiskType "PremiumV2_LRS" `
    -DiskIOPS 50000 `
    -DiskMBps 1000 `
    -MongoDBPort 27017 `
    -AllowedIPRanges "0.0.0.0/0" `
    -AdminUsername "azureuser" `
    -MongoRootUsername "mongoadmin"
```

**Note**: Passwords are auto-generated and displayed on screen only. Save them immediately!

## Parameters

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `SubscriptionId` | Yes | - | Azure subscription ID |
| `ResourceGroupName` | Yes | - | Resource group name |
| `Location` | Yes | - | Azure region (e.g., `australiaeast`) |
| `VMName` | Yes | - | Virtual machine name |
| `VCores` | | - | Number of CPU cores |
| `MemoryGB` | | - | RAM in GB |
| `VMSize` | | auto | Azure VM size |
| `DiskSizeGB` | | 128 | Data disk size in GB |
| `DiskType` | | Premium_LRS | `PremiumV2_LRS`, `Premium_LRS`, `StandardSSD_LRS`, `Standard_LRS` |
| `DiskIOPS` | | 3000 | Provisioned IOPS (PremiumV2_LRS only) |
| `DiskMBps` | | 125 | Provisioned throughput in MB/s (PremiumV2_LRS only) |
| `MongoDBVersion` | | 8.0 | MongoDB version |
| `MongoDBPort` | | 27017 | MongoDB port |
| `AllowedIPRanges` | | 0.0.0.0/0 | Comma-separated IP ranges |
| `AdminUsername` | | azureuser | VM username |
| `AdminPassword` | | auto-generated | VM password (SecureString) |
| `MongoRootUsername` | | mongoadmin | MongoDB username |
| `MongoRootPassword` | | auto-generated | MongoDB password (SecureString) |

## After Deployment

The script displays:
- Public IP address
- MongoDB port
- Generated credentials (save these!)
- Connection string

### Connection String Format

```
mongodb://<username>:<url-encoded-password>@<public-ip>:<port>/?directConnection=true
```

## Testing Change Streams

```javascript
use testdb
db.testcol.insertOne({test: "initial"})

const changeStream = db.testcol.watch()
db.testcol.insertOne({test: "new document"})

changeStream.next()  // Returns the insert operation
```

## Resources Created

- Resource Group
- Virtual Network (10.0.0.0/16)
- Subnet (10.0.1.0/24)
- Network Security Group (NIC-level + subnet-level for NRMS compatibility)
- Standard Load Balancer (TCP Reset enabled, 60-min idle timeout)
- Standard Static Public IP (on Load Balancer)
- Network Interface (no public IP — traffic goes through LB)
- Virtual Machine (Ubuntu 22.04 LTS)
- Data Disk (Premium SSD or Premium SSD v2)

## Security Best Practices

1. **Restrict IP ranges**: Replace `0.0.0.0/0` with specific IPs
2. **Store credentials securely**: Use Azure Key Vault
3. **Enable backups**: Configure Azure Backup
4. **Monitor**: Enable Azure Monitor
5. **High availability**: Deploy 3-node replica set

## Cleanup

```powershell
Remove-AzResourceGroup -Name "MongoDBRG" -Force
```

## Files

- `Deploy-MongoDBOnAzure.ps1` - Main deployment script
- `install-mongodb.sh` - MongoDB installation script
- `Test-MongoDBDeployment.ps1` - Validation script
- `README.md` - This file

## Troubleshooting

**Connection timeout?**
- Verify NSG rules allow your IP (both NIC-level and subnet-level NSGs)
- Check MongoDB service is running: `systemctl status mongod`
- Check if NRMS subnet NSG is blocking (priorities 104-109)

**Replica set issues?**
- Verify initialized with private IP: `rs.status()`
- Use `?directConnection=true` in connection string when connecting through Load Balancer

**mongorestore EOF errors?**
- Standard LB with TCP Reset should prevent silent drops
- For very large restores, consider running `mongorestore` locally on the VM via `az vm run-command`
- Increase parallelism: `--numInsertionWorkersPerCollection=4`

**apt-get fails during install?**
- The script clears stale apt cache automatically (`rm -rf /var/lib/apt/lists/*`)
- Outbound SNAT is provided through the Standard LB rule

## License

Provided as-is for educational and deployment purposes.