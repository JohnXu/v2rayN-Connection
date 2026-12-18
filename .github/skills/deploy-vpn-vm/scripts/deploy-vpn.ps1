<#
.SYNOPSIS
Creates an Xray REALITY VPN VM on Azure and prints the VLESS link for v2rayN.

.EXAMPLE
.\deploy-vpn.ps1 -Location japanwest
.\deploy-vpn.ps1 -Location southeastasia
# run script to get VLESS information for the deployed VPN VM:
az vm run-command invoke -g vpn-test2-rg -n vpn-japanwest-vm --command-id RunShellScript --scripts 'sudo cat /opt/xray/client-info.txt' --query 'value[0].message' -o tsv
#>
param(
    [string]$Location = 'japanwest',
    [string]$VmSize = 'Standard_B2ts_v2',
    [string]$ResourceGroup = "vpn-$Location-rg"
)

$TemplateSpecId = '/subscriptions/8465dda4-bc4a-4f03-9b97-4b566435b1aa/resourceGroups/vpn-common-rg/providers/Microsoft.Resources/templateSpecs/vpn-xray-reality-runtime/versions/1.0.3'
$VmName = "vpn-$Location-vm"
$DeploymentName = "vpn-xray-reality-runtime-$(Get-Date -Format 'yyyyMMddHHmmss')"

function Invoke-Az {
    & az @args
    if ($LASTEXITCODE -ne 0) { throw "az $($args[0..2] -join ' ') failed (exit code $LASTEXITCODE)." }
}

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw "Azure CLI not found. Install it and run 'az login'."
}
& az account show -o none 2>$null
if ($LASTEXITCODE -ne 0) { throw "Not logged in. Run 'az login'." }

foreach ($provider in 'Microsoft.Compute', 'Microsoft.Network', 'Microsoft.KeyVault', 'Microsoft.ManagedIdentity', 'Microsoft.ContainerInstance', 'Microsoft.Storage') {
    $state = & az provider show --namespace $provider --query registrationState -o tsv 2>$null
    if ($state -ne 'Registered') {
        Write-Host "Registering $provider..."
        Invoke-Az provider register --namespace $provider --wait
    }
}

$deployArgs = @(
    '--location', $Location,
    '--template-spec', $TemplateSpecId,
    '--parameters',
    "location=$Location",
    "runtimeResourceGroupName=$ResourceGroup",
    "vmName=$VmName",
    "vmSize=$VmSize",
    'sshPublicKey=',
    'sshKeyAlgorithm=ed25519'
)

# Without a reader object id the vault only trusts the key-generation identity, so nobody can read the generated SSH key.
$readerObjectId = & az ad signed-in-user show --query id -o tsv 2>$null
if ($LASTEXITCODE -eq 0 -and $readerObjectId) {
    $deployArgs += "keyVaultReaderObjectId=$readerObjectId"
} else {
    Write-Warning 'Could not resolve the signed-in user object id; the generated SSH key in Key Vault will not be readable by you until you grant access.'
}

Write-Host "Validating deployment ($Location, $VmSize)..."
Invoke-Az deployment sub validate @deployArgs -o none

Write-Host 'Creating deployment...'
Invoke-Az deployment sub create --name $DeploymentName @deployArgs -o none

Write-Host 'Reading client info from the VM (cloud-init may take a few minutes)...'
for ($i = 1; $i -le 20; $i++) {
    $info = & az vm run-command invoke -g $ResourceGroup -n $VmName --command-id RunShellScript `
        --scripts 'sudo test -s /opt/xray/client-info.txt && sudo cat /opt/xray/client-info.txt' `
        --query 'value[0].message' -o tsv 2>$null
    if ($LASTEXITCODE -eq 0 -and $info) {
        $info

        Write-Host "`nv2rayN client settings:"
        try {
            & (Join-Path $PSScriptRoot 'Format-ClientInfo.ps1') -Text $info -Alias "vpn-$Location-reality"
        } catch {
            Write-Warning "Could not build the settings table: $(($_.Exception.Message -split ' Raw text follows')[0]) Use the raw values above."
        }

        Write-Host ''
        & (Join-Path $PSScriptRoot 'Show-AccessInfo.ps1') -ResourceGroup $ResourceGroup -VmName $VmName
        return
    }
    Write-Host "Not ready yet ($i/20)."
    Start-Sleep -Seconds 15
}

throw "Could not read /opt/xray/client-info.txt. Retry: az vm run-command invoke -g $ResourceGroup -n $VmName --command-id RunShellScript --scripts 'sudo cat /opt/xray/client-info.txt' --query 'value[0].message' -o tsv"
