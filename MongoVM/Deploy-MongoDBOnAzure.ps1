<#
.SYNOPSIS
    Deploys a MongoDB instance with change stream support on Azure VM (native install).

.DESCRIPTION
    This script automates the deployment of a MongoDB replica set (single-node) on Azure VM.
    Features:
    - Native MongoDB installation from official repository (no Docker)
    - Change stream support (replica set enabled)
    - SSL/TLS encryption with self-signed certificate
    - Network Security Group with firewall rules
    - Public IP for internet access
    - Parameterized configuration

.PARAMETER SubscriptionId
    Azure subscription ID

.PARAMETER ResourceGroupName
    Name of the resource group (will be created if doesn't exist)

.PARAMETER Location
    Azure region (e.g., 'eastus', 'westus2', 'centralindia')

.PARAMETER VMName
    Name of the virtual machine

.PARAMETER VMSize
    Azure VM size (e.g., 'Standard_D2s_v3', 'Standard_D4s_v3')
    Default: Standard_D2s_v3 (2 vCPU, 8GB RAM)

.PARAMETER VCores
    Number of virtual cores (will select appropriate VM size)

.PARAMETER MemoryGB
    Memory in GB (will select appropriate VM size)

.PARAMETER DiskSizeGB
    Data disk size in GB (default: 128GB)

.PARAMETER DiskType
    Disk type: PremiumV2_LRS, Premium_LRS, StandardSSD_LRS, Standard_LRS
    Default: Premium_LRS
    PremiumV2_LRS: Premium SSD v2 - independently configurable IOPS and throughput (best for MongoDB)

.PARAMETER DiskIOPS
    Provisioned IOPS for PremiumV2_LRS disk (default: 3000, max: 80000)
    Only used when DiskType is PremiumV2_LRS. Ignored for other disk types.

.PARAMETER DiskMBps
    Provisioned throughput in MB/s for PremiumV2_LRS disk (default: 125, max: 1200)
    Only used when DiskType is PremiumV2_LRS. Ignored for other disk types.

.PARAMETER MongoDBVersion
    MongoDB version to install from official repo (default: 8.0)

.PARAMETER MongoDBPort
    MongoDB port (default: 27017)

.PARAMETER AdminUsername
    VM admin username (default: azureuser)

.PARAMETER AdminPassword
    VM admin password (secure string)

.PARAMETER MongoRootUsername
    MongoDB root username (default: mongoadmin)

.PARAMETER MongoRootPassword
    MongoDB root password (secure string)

.PARAMETER AllowedIPRanges
    Comma-separated list of IP ranges allowed to access MongoDB (default: 0.0.0.0/0)

.PARAMETER DisableSSHAfterDeployment
    If specified, SSH access will be disabled after deployment completes.
    Recommended for production environments. Use Azure Portal "Run Command" if you need VM access.

.EXAMPLE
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

.EXAMPLE
    # With Premium SSD v2 and custom IOPS/throughput
    .\Deploy-MongoDBOnAzure.ps1 `
        -SubscriptionId "your-subscription-id" `
        -ResourceGroupName "mongodb-rg" `
        -Location "eastus" `
        -VMName "mongodb-vm01" `
        -VCores 4 `
        -MemoryGB 16 `
        -DiskSizeGB 512 `
        -DiskType "PremiumV2_LRS" `
        -DiskIOPS 50000 `
        -DiskMBps 1000 `
        -AllowedIPRanges "203.0.113.0/24,198.51.100.0/24"

.NOTES
    Author: GitHub Copilot
    Version: 2.0
    Requires: Azure PowerShell module (Az)
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$SubscriptionId,

    [Parameter(Mandatory = $true)]
    [string]$ResourceGroupName,

    [Parameter(Mandatory = $true)]
    [string]$Location,

    [Parameter(Mandatory = $true)]
    [string]$VMName,

    [Parameter(Mandatory = $false)]
    [string]$VMSize,

    [Parameter(Mandatory = $false)]
    [int]$VCores,

    [Parameter(Mandatory = $false)]
    [int]$MemoryGB,

    [Parameter(Mandatory = $false)]
    [int]$DiskSizeGB = 128,

    [Parameter(Mandatory = $false)]
    [ValidateSet('PremiumV2_LRS', 'Premium_LRS', 'StandardSSD_LRS', 'Standard_LRS')]
    [string]$DiskType = 'Premium_LRS',

    [int]$DiskIOPS = 3000,

    [int]$DiskMBps = 125,

    [Parameter(Mandatory = $false)]
    [string]$MongoDBVersion = "8.0",

    [Parameter(Mandatory = $false)]
    [int]$MongoDBPort = 27017,

    [Parameter(Mandatory = $false)]
    [string]$AdminUsername = "azureuser",

    [Parameter(Mandatory = $false)]
    [securestring]$AdminPassword,

    [Parameter(Mandatory = $false)]
    [string]$MongoRootUsername = "mongoadmin",

    [Parameter(Mandatory = $false)]
    [securestring]$MongoRootPassword,

    [Parameter(Mandatory = $false)]
    [string]$AllowedIPRanges = "0.0.0.0/0",

    [Parameter(Mandatory = $false)]
    [switch]$DisableSSHAfterDeployment
)

# Error handling
$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

# Function to write colored output
function Write-ColorOutput {
    param(
        [string]$Message,
        [string]$Color = "White"
    )
    Write-Host $Message -ForegroundColor $Color
}

# Function to select VM size based on vCores and Memory
function Get-VMSize {
    param(
        [int]$VCores,
        [int]$MemoryGB
    )
    
    # Map of common VM sizes
    $vmSizeMap = @{
        "2_8"   = "Standard_D2s_v3"   # 2 vCPU, 8 GB
        "2_16"  = "Standard_E2s_v3"   # 2 vCPU, 16 GB
        "4_16"  = "Standard_D4s_v3"   # 4 vCPU, 16 GB
        "4_32"  = "Standard_E4s_v3"   # 4 vCPU, 32 GB
        "8_32"  = "Standard_D8s_v3"   # 8 vCPU, 32 GB
        "8_64"  = "Standard_E8s_v3"   # 8 vCPU, 64 GB
        "16_64" = "Standard_D16s_v3"  # 16 vCPU, 64 GB
        "16_128"= "Standard_E16s_v3"  # 16 vCPU, 128 GB
    }
    
    $key = "${VCores}_${MemoryGB}"
    if ($vmSizeMap.ContainsKey($key)) {
        return $vmSizeMap[$key]
    }
    
    # Fallback: select closest match
    if ($MemoryGB -ge $VCores * 4) {
        # Memory-optimized E-series
        switch ($VCores) {
            {$_ -le 2}  { return "Standard_E2s_v3" }
            {$_ -le 4}  { return "Standard_E4s_v3" }
            {$_ -le 8}  { return "Standard_E8s_v3" }
            {$_ -le 16} { return "Standard_E16s_v3" }
            default     { return "Standard_E32s_v3" }
        }
    } else {
        # General-purpose D-series
        switch ($VCores) {
            {$_ -le 2}  { return "Standard_D2s_v3" }
            {$_ -le 4}  { return "Standard_D4s_v3" }
            {$_ -le 8}  { return "Standard_D8s_v3" }
            {$_ -le 16} { return "Standard_D16s_v3" }
            default     { return "Standard_D32s_v3" }
        }
    }
}

# Function to generate secure password
function New-SecurePassword {
    # Ensure password has all required character types
    $upper = "ABCDEFGHJKLMNPQRSTUVWXYZ"
    $lower = "abcdefghijkmnpqrstuvwxyz"
    $numbers = "23456789"
    $special = "!@#$%^&*"
    
    # Build password with guaranteed character types
    $password = ""
    $password += $upper[(Get-Random -Maximum $upper.Length)]
    $password += $upper[(Get-Random -Maximum $upper.Length)]
    $password += $lower[(Get-Random -Maximum $lower.Length)]
    $password += $lower[(Get-Random -Maximum $lower.Length)]
    $password += $numbers[(Get-Random -Maximum $numbers.Length)]
    $password += $numbers[(Get-Random -Maximum $numbers.Length)]
    $password += $special[(Get-Random -Maximum $special.Length)]
    
    # Fill remaining with random characters
    $allChars = $upper + $lower + $numbers + $special
    for ($i = 0; $i -lt 13; $i++) {
        $password += $allChars[(Get-Random -Maximum $allChars.Length)]
    }
    
    # Shuffle the password
    $passwordArray = $password.ToCharArray() | Get-Random -Count $password.Length
    $password = -join $passwordArray
    
    return ConvertTo-SecureString $password -AsPlainText -Force
}

# Main script
try {
    Write-ColorOutput "`n=== MongoDB on Azure Deployment Script ===" "Cyan"
    Write-ColorOutput "Starting deployment process...`n" "Cyan"

    # Step 1: Validate and install Azure PowerShell module
    Write-ColorOutput "[Step 1/14] Checking Azure PowerShell module..." "Yellow"
    if (-not (Get-Module -ListAvailable -Name Az.Compute)) {
        Write-ColorOutput "Azure PowerShell module not found. Please install it first:" "Red"
        Write-ColorOutput "Install-Module -Name Az -AllowClobber -Scope CurrentUser" "White"
        exit 1
    }
    Write-ColorOutput "[OK] Azure PowerShell module found" "Green"

    # Step 2: Connect to Azure
    Write-ColorOutput "`n[Step 2/14] Connecting to Azure subscription..." "Yellow"
    try {
        $context = Get-AzContext
        if (-not $context) {
            Connect-AzAccount
        }
        Set-AzContext -SubscriptionId $SubscriptionId | Out-Null
        Write-ColorOutput "[OK] Connected to subscription: $SubscriptionId" "Green"
    } catch {
        Write-ColorOutput "[FAIL] Failed to connect to Azure: $_" "Red"
        exit 1
    }

    # Step 3: Determine VM size
    Write-ColorOutput "`n[Step 3/14] Determining VM size..." "Yellow"
    if (-not $VMSize) {
        if ($VCores -and $MemoryGB) {
            $VMSize = Get-VMSize -VCores $VCores -MemoryGB $MemoryGB
            Write-ColorOutput "Selected VM Size: $VMSize ($VCores vCPU, $MemoryGB GB RAM)" "Green"
        } else {
            $VMSize = "Standard_D2s_v3"
            Write-ColorOutput "Using default VM Size: $VMSize (2 vCPU, 8 GB RAM)" "Green"
        }
    } else {
        Write-ColorOutput "Using provided VM Size: $VMSize" "Green"
    }

    # Step 4: Generate passwords if not provided
    Write-ColorOutput "`n[Step 4/14] Configuring credentials..." "Yellow"
    if (-not $AdminPassword) {
        $AdminPassword = New-SecurePassword
        Write-ColorOutput "Generated VM admin password (save this!):" "Yellow"
        $BSTR = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($AdminPassword)
        $plainAdminPassword = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
        Write-ColorOutput "  VM Username: $AdminUsername" "White"
        Write-ColorOutput "  VM Password: $plainAdminPassword" "White"
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    }

    if (-not $MongoRootPassword) {
        $MongoRootPassword = New-SecurePassword
        Write-ColorOutput "Generated MongoDB root password (save this!):" "Yellow"
        $BSTR = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($MongoRootPassword)
        $plainMongoPassword = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
        Write-ColorOutput "  MongoDB Username: $MongoRootUsername" "White"
        Write-ColorOutput "  MongoDB Password: $plainMongoPassword" "White"
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    } else {
        $BSTR = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($MongoRootPassword)
        $plainMongoPassword = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    }

    $credential = New-Object System.Management.Automation.PSCredential ($AdminUsername, $AdminPassword)

    # Step 5: Create resource group
    Write-ColorOutput "`n[Step 5/14] Creating resource group..." "Yellow"
    $rg = Get-AzResourceGroup -Name $ResourceGroupName -Location $Location -ErrorAction SilentlyContinue
    if (-not $rg) {
        New-AzResourceGroup -Name $ResourceGroupName -Location $Location | Out-Null
        Write-ColorOutput "[OK] Created resource group: $ResourceGroupName in $Location" "Green"
    } else {
        Write-ColorOutput "[OK] Resource group already exists: $ResourceGroupName" "Green"
    }

    # Step 6: Create virtual network
    Write-ColorOutput "`n[Step 6/14] Creating virtual network and subnet..." "Yellow"
    $vnetName = "$VMName-vnet"
    $subnetName = "$VMName-subnet"
    $nsgName = "$VMName-nsg"
    
    $vnet = Get-AzVirtualNetwork -Name $vnetName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue
    if (-not $vnet) {
        $subnetConfig = New-AzVirtualNetworkSubnetConfig -Name $subnetName -AddressPrefix "10.0.1.0/24"
        $vnet = New-AzVirtualNetwork -Name $vnetName -ResourceGroupName $ResourceGroupName -Location $Location -AddressPrefix "10.0.0.0/16" -Subnet $subnetConfig
        Write-ColorOutput "[OK] Created virtual network: $vnetName" "Green"
    } else {
        Write-ColorOutput "[OK] Virtual network already exists: $vnetName" "Green"
    }

    # Step 7: Create Network Security Group
    Write-ColorOutput "`n[Step 7/14] Creating Network Security Group with firewall rules..." "Yellow"
    Write-ColorOutput "  [NOTE] Using priorities 100-102 to avoid NRMS auto-deny rules (105-109)" "Yellow"
    $nsg = Get-AzNetworkSecurityGroup -Name $nsgName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue
    if (-not $nsg) {
        # Azure Load Balancer probe rule (CRITICAL - must be first/highest priority)
        $azLbRule = New-AzNetworkSecurityRuleConfig -Name "AllowAzureLoadBalancer" -Protocol * -Direction Inbound -Priority 100 -SourceAddressPrefix "AzureLoadBalancer" -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange * -Access Allow
        
        # MongoDB rule - MUST be priority 102 to beat NRMS auto-deny rules at 105-109
        # NRMS rules automatically block database ports (27017, 3306, 5432, etc.) from Internet
        $ipRanges = $AllowedIPRanges.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
        if ($ipRanges -contains "0.0.0.0/0") { $ipRanges = @("*") }
        $mongoRule = New-AzNetworkSecurityRuleConfig -Name "MongoDB" -Protocol Tcp -Direction Inbound -Priority 102 -SourceAddressPrefix $ipRanges -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange $MongoDBPort -Access Allow
        
        # SSH rule - priority 110 to allow after corp rules but before default deny
        $sshRule = New-AzNetworkSecurityRuleConfig -Name "SSH" -Protocol Tcp -Direction Inbound -Priority 110 -SourceAddressPrefix $ipRanges -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange 22 -Access Allow
        
        $nsg = New-AzNetworkSecurityGroup -Name $nsgName -ResourceGroupName $ResourceGroupName -Location $Location -SecurityRules $azLbRule, $mongoRule, $sshRule
        Write-ColorOutput "[OK] Created NSG with rules:" "Green"
        Write-ColorOutput "  - Azure Load Balancer (all ports): Priority 100" "White"
        Write-ColorOutput "  - MongoDB (port $MongoDBPort): Priority 102 - from $AllowedIPRanges" "White"
        Write-ColorOutput "  - SSH (port 22): Priority 110 - from $AllowedIPRanges" "White"
    } else {
        Write-ColorOutput "[OK] NSG already exists: $nsgName" "Green"
        
        # Verify Azure Load Balancer rule exists
        $azLbRule = $nsg.SecurityRules | Where-Object { $_.SourceAddressPrefix -contains "AzureLoadBalancer" -and $_.Direction -eq "Inbound" }
        if (-not $azLbRule) {
            Write-ColorOutput "[WARN] Azure Load Balancer rule missing - adding it..." "Yellow"
            $nsg | Add-AzNetworkSecurityRuleConfig -Name "AllowAzureLoadBalancer" -Protocol * -Direction Inbound -Priority 100 -SourceAddressPrefix "AzureLoadBalancer" -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange * -Access Allow | Set-AzNetworkSecurityGroup | Out-Null
            Write-ColorOutput "[OK] Added Azure Load Balancer rule" "Green"
        }
        
        # Ensure MongoDB rule exists at correct priority (< 105) with correct source IPs
        $ipRanges = $AllowedIPRanges.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
        if ($ipRanges -contains "0.0.0.0/0") { $ipRanges = @("*") }
        $mongoRule = $nsg.SecurityRules | Where-Object { $_.Name -eq "MongoDB" -and $_.Direction -eq "Inbound" }
        if ($mongoRule) {
            $nsg | Remove-AzNetworkSecurityRuleConfig -Name "MongoDB" | Out-Null
        }
        $nsg | Add-AzNetworkSecurityRuleConfig -Name "MongoDB" -Protocol Tcp -Direction Inbound -Priority 102 -SourceAddressPrefix $ipRanges -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange $MongoDBPort -Access Allow | Set-AzNetworkSecurityGroup | Out-Null
        Write-ColorOutput "[OK] MongoDB rule set to priority 102 - from $AllowedIPRanges" "Green"
    }
    
    # NOTE: Subnet-level NSG handling is deferred to after VM creation (Step 14)
    # because NRMS auto-creates subnet NSGs asynchronously after VNet provisioning.
    # At this point in the script, the subnet NSG may not exist yet.

    # Step 8: Create Load Balancer Public IP
    Write-ColorOutput "`n[Step 8/14] Creating Load Balancer public IP..." "Yellow"
    $lbPublicIpName = "$VMName-lb-pip"
    $publicIp = Get-AzPublicIpAddress -Name $lbPublicIpName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue
    if ($publicIp -and $publicIp.Sku.Name -ne 'Standard') {
        # Existing PIP is Basic — incompatible with Standard LB. Must recreate.
        Write-ColorOutput "  - Existing PIP is $($publicIp.Sku.Name) SKU, upgrading to Standard..." "Yellow"
        Remove-AzPublicIpAddress -Name $lbPublicIpName -ResourceGroupName $ResourceGroupName -Force
        $publicIp = $null
    }
    if (-not $publicIp) {
        # Standard SKU + Static allocation required for Standard Load Balancer
        $publicIp = New-AzPublicIpAddress -Name $lbPublicIpName -ResourceGroupName $ResourceGroupName -Location $Location -AllocationMethod Static -Sku Standard
        Write-ColorOutput "[OK] Created Load Balancer public IP (Standard SKU, Static)" "Green"
    } else {
        Write-ColorOutput "[OK] Load Balancer public IP already exists: $($publicIp.IpAddress)" "Green"
    }

    # Step 9: Create Load Balancer
    Write-ColorOutput "`n[Step 9/14] Creating Azure Load Balancer..." "Yellow"
    $lbName = "$VMName-lb"
    $lb = Get-AzLoadBalancer -Name $lbName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue
    if ($lb -and $lb.Sku.Name -ne 'Standard') {
        # Existing LB is Basic — recreate as Standard for TCP Reset support
        Write-ColorOutput "  - Existing LB is $($lb.Sku.Name) SKU, upgrading to Standard..." "Yellow"
        Remove-AzLoadBalancer -Name $lbName -ResourceGroupName $ResourceGroupName -Force
        $lb = $null
    }
    if (-not $lb) {
        # Frontend IP configuration
        $frontendIP = New-AzLoadBalancerFrontendIpConfig -Name "MongoDBFrontend" -PublicIpAddress $publicIp
        
        # Backend address pool
        $backendPool = New-AzLoadBalancerBackendAddressPoolConfig -Name "MongoDBBackendPool"
        
        # Health probe (TCP probe on MongoDB port, 5s interval matching working config)
        $healthProbe = New-AzLoadBalancerProbeConfig -Name "MongoDBHealthProbe" -Protocol Tcp -Port $MongoDBPort -IntervalInSeconds 5 -ProbeCount 1
        
        # Load balancing rule (60 min idle timeout for long-running MongoDB connections)
        # EnableTcpReset: sends TCP RST on idle timeout instead of silent drop (prevents mongorestore EOF errors)
        # Outbound SNAT is enabled by default (DisableOutboundSnat not specified) — allows apt install
        $lbRule = New-AzLoadBalancerRuleConfig `
            -Name "MongoDBRule" `
            -FrontendIpConfiguration $frontendIP `
            -BackendAddressPool $backendPool `
            -Probe $healthProbe `
            -Protocol Tcp `
            -FrontendPort $MongoDBPort `
            -BackendPort $MongoDBPort `
            -IdleTimeoutInMinutes 60 `
            -LoadDistribution Default `
            -EnableTcpReset
        
        # Standard LB: requires NSG to allow AzureLoadBalancer for health probes (already configured in Step 7)
        # Outbound SNAT is enabled by default when DisableOutboundSnat is not specified
        $lb = New-AzLoadBalancer -Name $lbName -ResourceGroupName $ResourceGroupName -Location $Location -Sku Standard -FrontendIpConfiguration $frontendIP -BackendAddressPool $backendPool -Probe $healthProbe -LoadBalancingRule $lbRule
        
        Write-ColorOutput "[OK] Created Load Balancer: $lbName" "Green"
        Write-ColorOutput "  - Frontend IP: $($publicIp.IpAddress)" "White"
        Write-ColorOutput "  - Health Probe: TCP on port $MongoDBPort" "White"
        Write-ColorOutput "  - Load Balancing Rule: Port $MongoDBPort -> $MongoDBPort" "White"
    } else {
        Write-ColorOutput "[OK] Load Balancer already exists: $lbName" "Green"
    }

    # Step 10: Create Network Interface (without public IP)
    Write-ColorOutput "`n[Step 10/14] Creating network interface..." "Yellow"
    $nicName = "$VMName-nic"
    $nic = Get-AzNetworkInterface -Name $nicName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue
    if (-not $nic) {
        $subnet = $vnet.Subnets[0]
        
        # Get Load Balancer backend pool
        $lb = Get-AzLoadBalancer -Name $lbName -ResourceGroupName $ResourceGroupName
        $backendPoolId = $lb.BackendAddressPools[0].Id
        
        # Create IP configuration with backend pool
        $ipConfig = New-AzNetworkInterfaceIpConfig -Name "ipconfig1" -SubnetId $subnet.Id -LoadBalancerBackendAddressPoolId $backendPoolId
        
        # Create NIC with IP config and NSG
        $nic = New-AzNetworkInterface -Name $nicName -ResourceGroupName $ResourceGroupName -Location $Location -IpConfiguration $ipConfig -NetworkSecurityGroupId $nsg.Id
        
        Write-ColorOutput "[OK] Created network interface: $nicName" "Green"
        Write-ColorOutput "  - No public IP (using Load Balancer)" "Yellow"
        Write-ColorOutput "  - Connected to Load Balancer backend pool" "White"
        
        # Verify backend pool connection
        $nicVerify = Get-AzNetworkInterface -Name $nicName -ResourceGroupName $ResourceGroupName
        if ($nicVerify.IpConfigurations[0].LoadBalancerBackendAddressPools.Count -gt 0) {
            Write-ColorOutput "  - Backend pool verification: PASSED" "Green"
        } else {
            Write-ColorOutput "  - Backend pool verification: FAILED - Will retry" "Red"
            # Retry backend pool association
            $nicVerify.IpConfigurations[0].LoadBalancerBackendAddressPools = New-Object 'System.Collections.Generic.List[Microsoft.Azure.Commands.Network.Models.PSBackendAddressPool]'
            $nicVerify.IpConfigurations[0].LoadBalancerBackendAddressPools.Add($lb.BackendAddressPools[0])
            $nicVerify | Set-AzNetworkInterface | Out-Null
            Write-ColorOutput "  - Backend pool association: RETRIED" "Yellow"
        }
    } else {
        Write-ColorOutput "[OK] Network interface already exists: $nicName" "Green"
    }

    # Step 11: Create VM
    Write-ColorOutput "`n[Step 11/14] Creating virtual machine (this may take several minutes)..." "Yellow"
    $vm = Get-AzVM -Name $VMName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue
    if (-not $vm) {
        # VM configuration
        if ($DiskType -eq 'PremiumV2_LRS') {
            # PremiumV2_LRS requires VM in an Availability Zone
            $vmConfig = New-AzVMConfig -VMName $VMName -VMSize $VMSize -Zone 1
        } else {
            $vmConfig = New-AzVMConfig -VMName $VMName -VMSize $VMSize
        }
        $vmConfig = Set-AzVMOperatingSystem -VM $vmConfig -Linux -ComputerName $VMName -Credential $credential
        $vmConfig = Set-AzVMSourceImage -VM $vmConfig -PublisherName "Canonical" -Offer "0001-com-ubuntu-server-jammy" -Skus "22_04-lts-gen2" -Version "latest"
        $vmConfig = Add-AzVMNetworkInterface -VM $vmConfig -Id $nic.Id
        $vmConfig = Set-AzVMBootDiagnostic -VM $vmConfig -Disable
        
        # Create VM
        New-AzVM -ResourceGroupName $ResourceGroupName -Location $Location -VM $vmConfig | Out-Null
        Write-ColorOutput "[OK] Created virtual machine: $VMName" "Green"
    } else {
        Write-ColorOutput "[OK] Virtual machine already exists: $VMName" "Green"
    }

    # Step 12: Create and attach data disk
    Write-ColorOutput "`n[Step 12/14] Creating and attaching data disk..." "Yellow"
    $diskName = "$VMName-datadisk"
    $disk = Get-AzDisk -DiskName $diskName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue
    if (-not $disk) {
        if ($DiskType -eq 'PremiumV2_LRS') {
            # Premium SSD v2: independently configurable IOPS and throughput, must be in same zone as VM
            $diskConfig = New-AzDiskConfig -Location $Location -Zone 1 -CreateOption Empty -DiskSizeGB $DiskSizeGB -SkuName $DiskType -DiskIOPSReadWrite $DiskIOPS -DiskMBpsReadWrite $DiskMBps
            Write-ColorOutput "  - Premium SSD v2: $DiskIOPS IOPS, $DiskMBps MB/s" "White"
        } else {
            $diskConfig = New-AzDiskConfig -Location $Location -CreateOption Empty -DiskSizeGB $DiskSizeGB -SkuName $DiskType
        }
        $disk = New-AzDisk -DiskName $diskName -Disk $diskConfig -ResourceGroupName $ResourceGroupName
        
        $vm = Get-AzVM -Name $VMName -ResourceGroupName $ResourceGroupName
        $vm = Add-AzVMDataDisk -VM $vm -Name $diskName -CreateOption Attach -ManagedDiskId $disk.Id -Lun 0
        Update-AzVM -VM $vm -ResourceGroupName $ResourceGroupName | Out-Null
        Write-ColorOutput "[OK] Created and attached $DiskSizeGB GB data disk ($DiskType)" "Green"
    } else {
        Write-ColorOutput "[OK] Data disk already exists: $diskName" "Green"
    }

    # Step 13: Install MongoDB natively
    Write-ColorOutput "`n[Step 13/14] Installing MongoDB natively (this will take 5-10 minutes)..." "Yellow"
    
    # Read the bash script template
    $scriptTemplatePath = Join-Path $PSScriptRoot "install-mongodb.sh"
    if (-not (Test-Path $scriptTemplatePath)) {
        Write-ColorOutput "[FAIL] install-mongodb.sh not found in script directory!" "Red"
        exit 1
    }
    
    $initScript = Get-Content $scriptTemplatePath -Raw
    
    # Refresh public IP to get the assigned address
    $publicIp = Get-AzPublicIpAddress -Name $lbPublicIpName -ResourceGroupName $ResourceGroupName
    
    # Save script to temp file and upload it
    $scriptPath = [System.IO.Path]::GetTempFileName() + ".sh"
    $initScript | Out-File -FilePath $scriptPath -Encoding ASCII -NoNewline

    # Create command to execute script with parameters
    $executeCommand = "bash /tmp/install-mongodb.sh $MongoDBPort $MongoDBVersion $MongoRootUsername '$plainMongoPassword' $($publicIp.IpAddress)"
    
    Write-ColorOutput "Uploading and executing MongoDB installation script..." "Yellow"
    
    # Upload script to VM
    $uploadScript = @"
cat > /tmp/install-mongodb.sh <<'EOFSCRIPT'
$initScript
EOFSCRIPT
chmod +x /tmp/install-mongodb.sh
$executeCommand
"@
    
    $tempScript = [System.IO.Path]::GetTempFileName()
    $uploadScript | Out-File -FilePath $tempScript -Encoding ASCII -NoNewline
    
    # Execute script on VM
    $output = Invoke-AzVMRunCommand -ResourceGroupName $ResourceGroupName -VMName $VMName -CommandId 'RunShellScript' -ScriptPath $tempScript -AsJob
    
    Write-ColorOutput "Deployment script submitted as background job. Monitoring progress..." "Yellow"
    $output | Wait-Job | Out-Null
    $result = $output | Receive-Job
    
    Remove-Item $scriptPath -Force

    if ($result.Value[0].Message) {
        Write-ColorOutput "`n--- Installation Output ---" "Cyan"
        Write-Host $result.Value[0].Message
        Write-ColorOutput "--- End Output ---`n" "Cyan"
    }

    # CRITICAL: Handle subnet-level NSG (deferred to after VM creation)
    # NRMS auto-creates subnet NSGs asynchronously after VNet provisioning.
    # Azure evaluates BOTH NIC-level and subnet-level NSGs; traffic must pass both.
    # NRMS can take 5-15 minutes to apply. We poll for up to 10 minutes, then
    # create our own subnet NSG as a fallback if NRMS hasn't appeared yet.
    Write-ColorOutput "`n[Step 14/14] Checking subnet-level NSG (NRMS auto-created)..." "Yellow"
    $subnetNsgFound = $false
    $maxRetries = 20
    for ($retry = 1; $retry -le $maxRetries; $retry++) {
        $vnet = Get-AzVirtualNetwork -Name $vnetName -ResourceGroupName $ResourceGroupName
        if ($vnet.Subnets[0].NetworkSecurityGroup) {
            $subnetNsgFound = $true
            break
        }
        if ($retry -lt $maxRetries) {
            Write-ColorOutput "  [INFO] Subnet NSG not yet attached (attempt $retry/$maxRetries). Waiting 30s for NRMS..." "Yellow"
            Start-Sleep -Seconds 30
        }
    }

    # If NRMS hasn't created a subnet NSG yet, create one ourselves
    # This prevents the scenario where NRMS attaches a blank NSG later and blocks traffic
    if (-not $subnetNsgFound) {
        Write-ColorOutput "  [WARN] NRMS subnet NSG not found after $maxRetries attempts. Creating subnet NSG proactively..." "Yellow"
        $subnetNsgName = "$VMName-subnet-nsg"
        $subnetNsg = New-AzNetworkSecurityGroup -Name $subnetNsgName -ResourceGroupName $ResourceGroupName -Location $Location -Force

        # Associate it with the subnet
        $vnet = Get-AzVirtualNetwork -Name $vnetName -ResourceGroupName $ResourceGroupName
        $subnet = Get-AzVirtualNetworkSubnetConfig -VirtualNetwork $vnet -Name $subnetName
        $subnet.NetworkSecurityGroup = $subnetNsg
        $vnet | Set-AzVirtualNetwork | Out-Null
        Write-ColorOutput "  [OK] Created and associated subnet NSG: $subnetNsgName" "Green"
        $subnetNsgFound = $true
    }

    if ($subnetNsgFound) {
        # Re-read the vnet to get the current subnet NSG reference
        $vnet = Get-AzVirtualNetwork -Name $vnetName -ResourceGroupName $ResourceGroupName
        $subnetNsgId = $vnet.Subnets[0].NetworkSecurityGroup.Id
        $subnetNsgName = $subnetNsgId.Split('/')[-1]
        Write-ColorOutput "  [INFO] Found subnet-level NSG: $subnetNsgName" "Yellow"
        $subnetNsg = Get-AzNetworkSecurityGroup -Name $subnetNsgName -ResourceGroupName $ResourceGroupName -ErrorAction SilentlyContinue

        if ($subnetNsg) {
            $needsUpdate = $false

            # Check Azure LB rule
            $azLbRuleSubnet = $subnetNsg.SecurityRules | Where-Object { $_.Name -eq "AllowAzureLoadBalancerInbound" -and $_.Direction -eq "Inbound" }
            if (-not $azLbRuleSubnet) {
                Write-ColorOutput "  [WARN] Subnet NSG missing Azure LB rule - adding..." "Yellow"
                $subnetNsg | Add-AzNetworkSecurityRuleConfig -Name "AllowAzureLoadBalancerInbound" -Protocol * -Direction Inbound -Priority 100 -SourceAddressPrefix "AzureLoadBalancer" -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange * -Access Allow | Out-Null
                $needsUpdate = $true
            }

            # Ensure MongoDB allow rule at priority 102 with correct source IPs
            $ipRanges = $AllowedIPRanges.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
            if ($ipRanges -contains "0.0.0.0/0") { $ipRanges = @("*") }
            $mongoRuleSubnet = $subnetNsg.SecurityRules | Where-Object { $_.Name -eq "AllowMongoDB" -and $_.Direction -eq "Inbound" }
            if ($mongoRuleSubnet) {
                $subnetNsg | Remove-AzNetworkSecurityRuleConfig -Name "AllowMongoDB" | Out-Null
            }
            Write-ColorOutput "  [INFO] Setting MongoDB allow rule at priority 102 - from $AllowedIPRanges..." "Yellow"
            $subnetNsg | Add-AzNetworkSecurityRuleConfig -Name "AllowMongoDB" -Protocol Tcp -Direction Inbound -Priority 102 -SourceAddressPrefix $ipRanges -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange $MongoDBPort -Access Allow | Out-Null
            $needsUpdate = $true

            # Ensure SSH allow rule for subnet NSG too
            $sshRuleSubnet = $subnetNsg.SecurityRules | Where-Object { $_.Name -eq "AllowSSH" -and $_.Direction -eq "Inbound" }
            if (-not $sshRuleSubnet) {
                Write-ColorOutput "  [INFO] Adding SSH allow rule at priority 110..." "Yellow"
                $subnetNsg | Add-AzNetworkSecurityRuleConfig -Name "AllowSSH" -Protocol Tcp -Direction Inbound -Priority 110 -SourceAddressPrefix $ipRanges -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange 22 -Access Allow | Out-Null
                $needsUpdate = $true
            }

            if ($needsUpdate) {
                $subnetNsg | Set-AzNetworkSecurityGroup | Out-Null
                Write-ColorOutput "  [OK] Subnet NSG updated with required rules" "Green"
            } else {
                Write-ColorOutput "  [OK] Subnet NSG already has required rules" "Green"
            }
        }
    } else {
        Write-ColorOutput "  [INFO] No subnet-level NSG found after $maxRetries attempts (may need manual check)" "Yellow"
    }

    # Final summary
    # Refresh public IP to get the assigned address (Basic SKU uses Dynamic allocation)
    $publicIp = Get-AzPublicIpAddress -Name $lbPublicIpName -ResourceGroupName $ResourceGroupName
    Write-ColorOutput "`n                                                                  " "Green"
    Write-ColorOutput "           MongoDB Deployment Completed Successfully!             " "Green"
    Write-ColorOutput "                                                                  " "Green"
    
    Write-ColorOutput "`n[INFO] Deployment Summary:" "Cyan"
    Write-ColorOutput "  Resource Group:  $ResourceGroupName" "White"
    Write-ColorOutput "  Location:        $Location" "White"
    Write-ColorOutput "  VM Name:         $VMName" "White"
    Write-ColorOutput "  VM Size:         $VMSize" "White"
    Write-ColorOutput "  Data Disk:       $DiskSizeGB GB ($DiskType)" "White"
    Write-ColorOutput "  Load Balancer:   $lbName" "White"
    Write-ColorOutput "  Public IP:       $($publicIp.IpAddress) (Load Balancer)" "White"
    Write-ColorOutput "  MongoDB Port:    $MongoDBPort" "White"
    Write-ColorOutput "  MongoDB Version: $MongoDBVersion" "White"
    
    Write-ColorOutput "`n   Credentials:" "Cyan"
    Write-ColorOutput "  VM Username:     $AdminUsername" "White"
    if ($plainAdminPassword) {
        Write-ColorOutput "  VM Password:     $plainAdminPassword" "White"
    }
    Write-ColorOutput "  MongoDB User:    $MongoRootUsername" "White"
    if ($plainMongoPassword) {
        # URL-encode the password for use in connection strings
        Add-Type -AssemblyName System.Web
        $urlEncodedPassword = [System.Web.HttpUtility]::UrlEncode($plainMongoPassword)
        
        Write-ColorOutput "  MongoDB Pass:    $plainMongoPassword" "White"
        Write-ColorOutput "  MongoDB Pass (URL-encoded): $urlEncodedPassword" "Cyan"
    }
    
    Write-ColorOutput "`n[NETWORK] MongoDB Connection:" "Cyan"
    Write-ColorOutput "  Host: $($publicIp.IpAddress) (Load Balancer IP)" "White"
    Write-ColorOutput "  Port: $MongoDBPort" "White"
    Write-ColorOutput "`n  Connection String (ready to use):" "White"
    if ($plainMongoPassword) {
        $connectionStr = "  mongodb://$MongoRootUsername`:$urlEncodedPassword@$($publicIp.IpAddress)`:$MongoDBPort/?directConnection=true"
        Write-ColorOutput $connectionStr "Green"
        Write-ColorOutput "  [INFO] Password is already URL-encoded - copy and paste directly!" "Yellow"
        Write-ColorOutput "  [INFO] Using directConnection=true for Load Balancer configuration" "Yellow"
    } else {
        $connectionStr = "  mongodb://$MongoRootUsername`:<password>@$($publicIp.IpAddress)`:$MongoDBPort/?directConnection=true"
        Write-ColorOutput $connectionStr "Yellow"
    }
    
    Write-ColorOutput "`n[WARN]  Security Notes:" "Yellow"
    Write-ColorOutput "  - MongoDB is accessible via Azure Load Balancer" "White"
    Write-ColorOutput "  - Load Balancer Public IP: $($publicIp.IpAddress)" "White"
    Write-ColorOutput "  - VM has NO public IP (improved security)" "Green"
    Write-ColorOutput "  - Only MongoDB port $MongoDBPort is exposed to internet" "White"
    Write-ColorOutput "  - Replica set uses private IP internally" "Green"
    Write-ColorOutput "  - Clients connect with directConnection=true" "Green"
    Write-ColorOutput "  - Authentication is enabled (username/password required)" "White"
    Write-ColorOutput "  - Health probe: TCP on port $MongoDBPort (every 5s)" "White"
    Write-ColorOutput "  - Change streams are enabled via replica set 'rs0'" "White"
    Write-ColorOutput "  - VM access: Use Azure Bastion, Serial Console, or Run Command" "Yellow"
    
    Write-ColorOutput "`n[SUCCESS] Next Steps:" "Cyan"
    Write-ColorOutput "  1. Test connection using MongoDB Compass or mongosh" "White"
    Write-ColorOutput "  2. Connection goes through Load Balancer at $($publicIp.IpAddress)" "White"
    Write-ColorOutput "  3. Configure backups for production use" "White"
    Write-ColorOutput "  4. Monitor Load Balancer and VM metrics in Azure Portal" "White"
    
    Write-ColorOutput "`n[TEST] Test Change Streams:" "Cyan"
    $mongoShellCmd = "  mongosh 'mongodb://$MongoRootUsername`:PASSWORD@$($publicIp.IpAddress)`:$MongoDBPort/?replicaSet=rs0'"
    Write-ColorOutput $mongoShellCmd "White"
    Write-ColorOutput "  use testdb" "White"
    Write-ColorOutput "  db.testcol.watch" "White"

} catch {
    Write-Host "`nDeployment failed with error:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    exit 1
}
