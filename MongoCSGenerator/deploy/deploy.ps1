param(
    [Parameter(Mandatory)][string]$ResourceGroupName,
    [Parameter(Mandatory)][string]$Location,
    [Parameter(Mandatory)][string]$AppName,
    [string]$AppServicePlanName = "$AppName-plan",
    [string]$Sku = "B1"
)

$ErrorActionPreference = "Stop"

Write-Host "=== MongoDB Change Stream Generator - Azure Deployment ===" -ForegroundColor Cyan

# 1. Create Resource Group (if not exists)
Write-Host "[1/5] Ensuring resource group '$ResourceGroupName'..."
az group create --name $ResourceGroupName --location $Location --output none

# 2. Create App Service Plan (Windows - avoids Linux B1 availability issues in some regions)
Write-Host "[2/5] Creating App Service Plan '$AppServicePlanName' (SKU: $Sku, Windows)..."
az appservice plan create `
    --name $AppServicePlanName `
    --resource-group $ResourceGroupName `
    --location $Location `
    --sku $Sku `
    --output none

# 3. Create Web App
Write-Host "[3/5] Creating Web App '$AppName'..."
az webapp create `
    --name $AppName `
    --resource-group $ResourceGroupName `
    --plan $AppServicePlanName `
    --runtime "dotnet:8" `
    --output none

# 4. Configure app settings (Always On + WebSockets for SignalR)
Write-Host "[4/5] Configuring app settings..."
az webapp config set `
    --name $AppName `
    --resource-group $ResourceGroupName `
    --always-on true `
    --web-sockets-enabled true `
    --output none

# 5. Build and deploy
Write-Host "[5/5] Publishing and deploying..."
$publishDir = Join-Path $PSScriptRoot ".." "publish"
dotnet publish (Join-Path $PSScriptRoot ".." "MongoCSGenerator.csproj") `
    -c Release `
    -o $publishDir

# Zip and deploy
$zipPath = Join-Path $PSScriptRoot ".." "deploy.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath }
Compress-Archive -Path "$publishDir\*" -DestinationPath $zipPath

az webapp deploy `
    --name $AppName `
    --resource-group $ResourceGroupName `
    --src-path $zipPath `
    --type zip `
    --output none

# Cleanup build artifacts
Remove-Item $publishDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item $zipPath -ErrorAction SilentlyContinue

$url = "https://$AppName.azurewebsites.net"

Write-Host "`nDeployment complete!" -ForegroundColor Green
Write-Host "App URL: $url"
Write-Host "On first visit, you'll be prompted to set admin and user passwords."
