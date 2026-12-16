<#
.SYNOPSIS
Prints the follow-up commands for a deployed VPN VM, using the actual resource group, VM and Key Vault names.

.DESCRIPTION
Covers (1) re-reading the v2rayN client info and (2) SSH access: the Key Vault holding the generated SSH key,
how to download it, and whether the signed-in user is allowed to read it.
Names come from the outputs of the latest deployment for the resource group; nothing is hard-coded.
Read-only: it creates and changes nothing.

.EXAMPLE
.\Show-AccessInfo.ps1 -ResourceGroup vpn-japanwest-rg -VmName vpn-japanwest-vm
#>
param(
    [Parameter(Mandatory)][string]$ResourceGroup,
    [string]$VmName,
    # Deployment outputs as JSON (a flat name/value object); skips the Azure lookup. Used by tests.
    [string]$OutputsJson,
    # Skips the signed-in-user lookup and the Key Vault read test. Used by tests.
    [switch]$SkipAccessCheck
)

$ErrorActionPreference = 'Stop'

function Get-Out($o, $name) {
    if ($o -and $o.PSObject.Properties[$name]) { return [string]$o.$name }
    $null
}

if ($OutputsJson) {
    $o = $OutputsJson | ConvertFrom-Json
} else {
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw "Azure CLI not found. Install it and run 'az login'." }
    $deployments = (az deployment sub list -o json) -join "`n" | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw "Not logged in. Run 'az login'." }
    $latest = $deployments |
        Where-Object { $_.name -like 'vpn-xray-reality-runtime-*' -and $_.properties.outputs.runtimeResourceGroupName.value -eq $ResourceGroup } |
        Sort-Object { $_.properties.timestamp } -Descending | Select-Object -First 1
    $o = $null
    if ($latest) {
        $flat = [ordered]@{}
        foreach ($p in $latest.properties.outputs.PSObject.Properties) { $flat[$p.Name] = $p.Value.value }
        $o = [pscustomobject]$flat
    }
}

if (-not $VmName) { $VmName = Get-Out $o 'vmName' }
if (-not $VmName) { throw "Pass -VmName: no deployment outputs found for resource group '$ResourceGroup'." }

$clientCmd = Get-Out $o 'getClientInfoCommand'
if (-not $clientCmd) {
    $clientCmd = "az vm run-command invoke -g $ResourceGroup -n $VmName --command-id RunShellScript --scripts `"sudo cat /opt/xray/client-info.txt`" --query `"value[0].message`" -o tsv"
}

$vault = Get-Out $o 'keyVaultName'
if (-not $vault -and -not $OutputsJson) {
    $vaults = (az keyvault list -g $ResourceGroup -o json) -join "`n" | ConvertFrom-Json
    if ($vaults) { $vault = @($vaults)[0].name }
}
$privSecret = Get-Out $o 'privateKeySecretName'; if (-not $privSecret) { $privSecret = 'vm-ssh-private-key' }
$pubSecret  = Get-Out $o 'publicKeySecretName';  if (-not $pubSecret)  { $pubSecret = 'vm-ssh-public-key' }

"## Re-read the v2rayN client info (resource group: $ResourceGroup, VM: $VmName)"
$clientCmd
''

if (-not $vault) {
    '## SSH key'
    "No Key Vault found in resource group $ResourceGroup."
    return
}

"## SSH key (Key Vault: $vault)"
"Secrets: $privSecret (private key), $pubSecret (public key). The SSH key is only for logging in to the VM; the VPN itself does not need it."
''
'Download the private key:'
$download = Get-Out $o 'downloadPrivateKeyPowerShell'
if (-not $download) { $download = "az keyvault secret show --vault-name $vault --name $privSecret --query value -o tsv" }
$download
$ssh = Get-Out $o 'sshCommand'
if ($ssh) { ''; 'Then connect:'; $ssh }
''

$oid = '<your-object-id>'
$readable = $null
if (-not $SkipAccessCheck) {
    # az writes errors to stderr; under 'Stop' that would abort the script instead of just reporting "denied".
    $ErrorActionPreference = 'Continue'
    $me = az ad signed-in-user show --query id -o tsv 2>$null
    if ($LASTEXITCODE -eq 0 -and $me) { $oid = $me }
    $null = az keyvault secret show --vault-name $vault --name $pubSecret --query id -o tsv 2>$null
    $readable = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = 'Stop'
}

if ($readable -eq $true) {
    "Key Vault access: OK (the signed-in user can read the secrets)."
} else {
    if ($readable -eq $false) { 'Key Vault access: DENIED for the signed-in user, so the download above fails until access is granted.' }
    'To grant yourself read access (access-policy vault):'
    "az keyvault set-policy -n $vault -g $ResourceGroup --object-id $oid --secret-permissions get list"
}
