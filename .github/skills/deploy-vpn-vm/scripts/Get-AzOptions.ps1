<#
.SYNOPSIS
Queries Azure for the Location and VMSize choices that deploy-vpn.ps1 accepts, with estimated monthly cost. Outputs JSON.

.DESCRIPTION
Prices are pay-as-you-go USD list prices from the public Azure Retail Prices API (730 h/month).
totalUsdPerMonth = VM + Standard static public IP + 32 GiB StandardSSD OS disk (the template's fixed resources).
Outbound data transfer is extra: the first 100 GB/month is free, then egressUsdPerGbAfter100Gb per GB.

.EXAMPLE
.\Get-AzOptions.ps1 -Type Locations
.\Get-AzOptions.ps1 -Type Locations -ReferenceSize Standard_B2s
.\Get-AzOptions.ps1 -Type Sizes -Location japanwest
.\Get-AzOptions.ps1 -Type Sizes -Location japanwest -MaxVCpus 4 -Top 15
.\Get-AzOptions.ps1 -Type Sizes -Location japanwest -NamePattern '^Standard_D'
#>
param(
    [Parameter(Mandatory)][ValidateSet('Locations', 'Sizes')][string]$Type,
    [string]$Location,
    [int]$MaxVCpus = 2,
    [int]$Top = 10,
    # Regex on the size name; default is the burstable B-series (cheapest). Use '.' to consider every family (slow: one price call per size).
    [string]$NamePattern = '^Standard_B',
    # Locations only: the VM size whose price is shown for every region.
    [string]$ReferenceSize = 'Standard_B2ts_v2'
)

$ErrorActionPreference = 'Stop'
$HoursPerMonth = 730

function Get-Cap($sku, $name) {
    ($sku.capabilities | Where-Object { $_.name -eq $name } | Select-Object -First 1).value
}

# All items of a Retail Prices API query, following paging.
function Get-Prices($filter) {
    $items = @()
    $uri = 'https://prices.azure.com/api/retail/prices?$filter=' + [uri]::EscapeDataString($filter)
    while ($uri) {
        $r = Invoke-RestMethod -Uri $uri -TimeoutSec 30
        $items += $r.Items
        $uri = $r.NextPageLink
    }
    $items
}

# Hourly Linux VM price per region: @{ region = price }. Excludes Windows, Spot, Low Priority and Cloud Services meters.
function Get-VmHourlyByRegion($sizeName, $region) {
    $filter = "serviceName eq 'Virtual Machines' and armSkuName eq '$sizeName' and priceType eq 'Consumption'"
    if ($region) { $filter += " and armRegionName eq '$region'" }
    $map = @{}
    foreach ($i in Get-Prices $filter) {
        if ($i.productName -match 'Windows|Cloud Services' -or $i.skuName -match 'Spot|Low Priority' -or $i.unitPrice -le 0) { continue }
        if (-not $map.ContainsKey($i.armRegionName) -or $i.unitPrice -lt $map[$i.armRegionName]) { $map[$i.armRegionName] = $i.unitPrice }
    }
    $map
}

# Monthly cost of the template's fixed resources per region: Standard static public IP + 32 GiB (E4) StandardSSD LRS disk.
function Get-FixedMonthlyByRegion($region) {
    $scope = if ($region) { " and armRegionName eq '$region'" } else { '' }
    $ip = Get-Prices "serviceName eq 'Virtual Network' and meterName eq 'Standard IPv4 Static Public IP' and priceType eq 'Consumption'$scope"
    $disk = Get-Prices "serviceName eq 'Storage' and meterName eq 'E4 LRS Disk' and priceType eq 'Consumption' and contains(productName,'Standard SSD')$scope"
    $diskByRegion = @{}
    foreach ($i in $disk) { $diskByRegion[$i.armRegionName] = [double]$i.unitPrice }
    $map = @{}
    foreach ($i in $ip) {
        if ($diskByRegion.ContainsKey($i.armRegionName)) {
            $map[$i.armRegionName] = [double]$i.unitPrice * $HoursPerMonth + $diskByRegion[$i.armRegionName]
        }
    }
    $map
}

# USD per GB of internet egress beyond the free 100 GB/month; $null if not found.
function Get-EgressPerGb($region) {
    $items = Get-Prices "serviceName eq 'Bandwidth' and armRegionName eq '$region' and meterName eq 'Standard Data Transfer Out' and priceType eq 'Consumption'"
    $tier = $items | Where-Object { $_.productName -match 'Internet' -and $_.tierMinimumUnits -eq 100 } | Select-Object -First 1
    if ($tier) { [double]$tier.unitPrice } else { $null }
}

if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw "Azure CLI not found. Install it and run 'az login'." }
& az account show -o none 2>$null
if ($LASTEXITCODE -ne 0) { throw "Not logged in. Run 'az login'." }

if ($Type -eq 'Locations') {
    $query = "[?metadata.regionType=='Physical'].{name:name,displayName:displayName,geography:metadata.geographyGroup,city:metadata.physicalLocation}"
    $locations = az account list-locations --query $query -o json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'az account list-locations failed.' }

    $vm = Get-VmHourlyByRegion $ReferenceSize $null
    $fixed = Get-FixedMonthlyByRegion $null

    # Regions where the reference size has no price are dropped: the deployment would fail there.
    $result = foreach ($l in $locations) {
        if (-not $vm.ContainsKey($l.name) -or -not $fixed.ContainsKey($l.name)) { continue }
        $vmMonth = [double]$vm[$l.name] * $HoursPerMonth
        [pscustomobject]@{
            name             = $l.name
            displayName      = $l.displayName
            geography        = $l.geography
            city             = $l.city
            referenceSize    = $ReferenceSize
            vmUsdPerMonth    = [math]::Round($vmMonth, 2)
            fixedUsdPerMonth = [math]::Round($fixed[$l.name], 2)
            totalUsdPerMonth = [math]::Round($vmMonth + $fixed[$l.name], 2)
        }
    }
    ConvertTo-Json -InputObject @($result | Sort-Object totalUsdPerMonth, name)
    return
}

if (-not $Location) { throw '-Location is required when -Type Sizes.' }

$sub = az account show --query id -o tsv
# az vm list-skus takes minutes; the REST call with a location filter returns the same data in seconds.
$url = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Compute/skus?api-version=2021-07-01&`$filter=location eq '$Location'"
$json = az rest --method get --url $url -o json
if ($LASTEXITCODE -ne 0) { throw "Could not list VM SKUs for $Location." }
$skus = ($json -join "`n" | ConvertFrom-Json).value | Where-Object { $_.resourceType -eq 'virtualMachines' }

# Keep sizes the subscription can actually deploy, on x64, within the vCPU budget.
$candidates = foreach ($s in $skus) {
    if ($s.name -notmatch $NamePattern) { continue }
    if ($s.restrictions -and @($s.restrictions).Count -gt 0) { continue }
    if ((Get-Cap $s 'CpuArchitectureType') -ne 'x64') { continue }
    $vcpu = [int](Get-Cap $s 'vCPUs')
    if ($vcpu -lt 1 -or $vcpu -gt $MaxVCpus) { continue }
    [pscustomobject]@{
        name     = $s.name
        vCPUs    = $vcpu
        memoryGB = [double](Get-Cap $s 'MemoryGB')
    }
}

$fixedMonth = (Get-FixedMonthlyByRegion $Location)[$Location]
$egress = Get-EgressPerGb $Location

$priced = foreach ($c in $candidates) {
    $price = (Get-VmHourlyByRegion $c.name $Location)[$Location]
    if ($null -eq $price) { continue }
    $vmMonth = [double]$price * $HoursPerMonth
    [pscustomobject]@{
        name                     = $c.name
        vCPUs                    = $c.vCPUs
        memoryGB                 = $c.memoryGB
        usdPerHour               = [math]::Round($price, 4)
        vmUsdPerMonth            = [math]::Round($vmMonth, 2)
        fixedUsdPerMonth         = if ($null -ne $fixedMonth) { [math]::Round($fixedMonth, 2) } else { $null }
        totalUsdPerMonth         = if ($null -ne $fixedMonth) { [math]::Round($vmMonth + $fixedMonth, 2) } else { $null }
        egressUsdPerGbAfter100Gb = $egress
    }
}

ConvertTo-Json -InputObject @($priced | Sort-Object usdPerHour, name | Select-Object -First $Top)
