<#
.SYNOPSIS
Creates (or updates) a monthly cost budget that emails the given addresses when actual spend reaches a percentage of the budget.

.DESCRIPTION
With -ResourceGroup the budget covers only that group (name: vpn-monthly-budget).
Without it, the budget covers the whole subscription (name: subscription-credit-budget). Use that form with the
subscription's monthly credit as -Amount, to be warned before a spending-limited subscription (Visual Studio / MSDN)
runs out of credit and Azure disables its resources.
Budgets only send emails: they never stop or delete anything, and cost data can lag by hours.
Budget periods are calendar months, while a Visual Studio credit resets on the subscription's billing date.

.EXAMPLE
.\Set-CostBudget.ps1 -ResourceGroup vpn-japanwest-rg -Amount 20 -Email me@example.com
.\Set-CostBudget.ps1 -Amount 50 -Email me@example.com
.\Set-CostBudget.ps1 -Amount 50 -Email a@x.com,b@x.com -ThresholdPercent 80
#>
param(
    [string]$ResourceGroup,
    [Parameter(Mandatory)][ValidateRange(1, 1000000)][double]$Amount,
    [Parameter(Mandatory)][string[]]$Email,
    [ValidateRange(1, 1000)][int]$ThresholdPercent = 80,
    [string]$Name,
    [string]$SubscriptionId
)

$ErrorActionPreference = 'Stop'

if (-not $Name) { $Name = if ($ResourceGroup) { 'vpn-monthly-budget' } else { 'subscription-credit-budget' } }
foreach ($e in $Email) {
    if ($e -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { throw "Invalid email address: $e" }
}
if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw "Azure CLI not found. Install it and run 'az login'." }
if (-not $SubscriptionId) {
    $SubscriptionId = az account show --query id -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $SubscriptionId) { throw "Not logged in. Run 'az login'." }
}

$scope = "/subscriptions/$SubscriptionId"
if ($ResourceGroup) {
    $exists = az group exists -n $ResourceGroup --subscription $SubscriptionId
    if ($exists -ne 'true') { throw "Resource group '$ResourceGroup' does not exist in subscription $SubscriptionId. Deploy first." }
    $scope += "/resourceGroups/$ResourceGroup"
}

$state = az provider show --namespace Microsoft.Consumption --subscription $SubscriptionId --query registrationState -o tsv
if ($state -ne 'Registered') {
    az provider register --namespace Microsoft.Consumption --subscription $SubscriptionId --wait
    if ($LASTEXITCODE -ne 0) { throw 'Could not register Microsoft.Consumption.' }
}

# Budget periods must start on the first day of a month (UTC).
$now = [datetime]::UtcNow
$start = Get-Date -Year $now.Year -Month $now.Month -Day 1 -Hour 0 -Minute 0 -Second 0 -Millisecond 0
$body = @{
    properties = @{
        category      = 'Cost'
        amount        = $Amount
        timeGrain     = 'Monthly'
        timePeriod    = @{
            startDate = $start.ToString('yyyy-MM-dd') + 'T00:00:00Z'
            endDate   = $start.AddYears(10).ToString('yyyy-MM-dd') + 'T00:00:00Z'
        }
        notifications = @{
            "actual_$ThresholdPercent" = @{
                enabled       = $true
                operator      = 'GreaterThanOrEqualTo'
                threshold     = $ThresholdPercent
                thresholdType = 'Actual'
                contactEmails = @($Email)
            }
        }
    }
} | ConvertTo-Json -Depth 8

$bodyFile = Join-Path ([IO.Path]::GetTempPath()) "budget-$([guid]::NewGuid()).json"
try {
    Set-Content -Path $bodyFile -Value $body -Encoding utf8
    $url = "https://management.azure.com$scope/providers/Microsoft.Consumption/budgets/${Name}?api-version=2023-05-01"
    az rest --method put --url $url --body "@$bodyFile" --query '{name:name,amount:properties.amount,timeGrain:properties.timeGrain,notifications:properties.notifications}' -o json
    if ($LASTEXITCODE -ne 0) { throw "Budget creation failed for scope $scope." }
} finally {
    Remove-Item $bodyFile -ErrorAction SilentlyContinue
}
