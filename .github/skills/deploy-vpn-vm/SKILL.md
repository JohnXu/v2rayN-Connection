---
name: deploy-vpn-vm
description: Use when a user wants to deploy, create, or set up a v2rayN / Xray REALITY VPN server VM on Azure, run deploy-vpn.ps1, choose an Azure region (Location), VM size (VmSize) or resource group for it, or get the VLESS link for v2rayN.
---

# Deploy the v2rayN VPN VM on Azure

Wraps `deploy-vpn.ps1` (in this skill's `scripts\` folder) with guided choices. The script takes three parameters:

| Parameter | Script default | Meaning |
|---|---|---|
| `-Location` | `japanwest` | Azure region of the VM; closer = lower latency |
| `-VmSize` | `Standard_B2ts_v2` | VM size; drives monthly cost |
| `-ResourceGroup` | `vpn-<Location>-rg` | Group holding every created resource (delete it to remove all) |

The script creates billable resources and prints a VLESS link, so confirm before running and treat the output as a secret.

## Workflow

1. **Preflight.** Run `az account show --query "{name:name,id:id}" -o json`.
   - If `az` is missing or not logged in, tell the user to install it / run `az login`, then stop.
   - The VM is billed to the **active** subscription. Show its name and ask the user to confirm it (`ask_user`: "Use this subscription" / "Switch"). To switch: `az account list --query "[].{name:name,id:id}" -o table`, then `az account set --subscription <id>`.

2. **Location.** Run `powershell -File .github\skills\deploy-vpn-vm\scripts\Get-AzOptions.ps1 -Type Locations` (~20 s). It returns the regions where the default size is sold, cheapest first, as JSON: `name`, `displayName`, `geography`, `city`, `vmUsdPerMonth`, `fixedUsdPerMonth`, `totalUsdPerMonth` (for `Standard_B2ts_v2`).
   - Offer ~6 choices with `ask_user`, first `japanwest (Recommended)`, then other nearby/Asia Pacific regions from the result (e.g. `japaneast`, `southeastasia`, `eastasia`, `koreacentral`, `australiaeast`), then one region from another geography if useful.
   - Every option's description MUST carry its cost: `<displayName> - <city>, <geography> | ~$<totalUsdPerMonth>/month`. Mention that regions further from the user add latency even when cheaper.
   - The free-text answer is allowed: accept any `name` that appears in the JSON, otherwise show the closest matches. Regions missing from the JSON do not sell the default size.

3. **VmSize.** Run the script with `-Type Sizes -Location <chosen>` (~25 s). It returns JSON for sizes this subscription can deploy in that region (x64, ≤2 vCPU, B-series by default), cheapest first: `name`, `vCPUs`, `memoryGB`, `vmUsdPerMonth`, `fixedUsdPerMonth` (public IP + OS disk), `totalUsdPerMonth`, `egressUsdPerGbAfter100Gb` (pay-as-you-go Linux list prices, USD).
   - Offer 4-6 of them with `ask_user`, first `Standard_B2ts_v2 (Recommended)` when present.
   - Every option's description MUST carry its cost: `<vCPUs> vCPU, <memoryGB> GB RAM | ~$<totalUsdPerMonth>/month (VM $<vmUsdPerMonth> + IP/disk $<fixedUsdPerMonth>)`. Add that the B-series is burstable (cheap for light VPN traffic, throttled under sustained load).
   - Say once, under the options: the first 100 GB/month of outbound traffic is free, then `$<egressUsdPerGbAfter100Gb>`/GB, so heavy streaming can cost more than the VM; prices are estimates (730 h/month, no discounts or tax).
   - Warn that 0.5 GB sizes (e.g. `Standard_B1ls`) are very tight for installing Xray.
   - If `Standard_B2ts_v2` is missing from the result, it is unavailable there; say so and recommend the cheapest size with at least 1 GB.
   - For bigger or non-B sizes pass `-MaxVCpus 4` and/or `-NamePattern '^Standard_D'` (any regex; `.` = all families, slow).
   - An empty list means the region has no usable sizes for this subscription; go back to step 2.

4. **ResourceGroup.** Ask with choices: `vpn-<Location>-rg (Recommended, script default)` or "Custom name" (free text).
   - Valid names: 1-90 chars of letters, digits, `_`, `-`, `.`, `(`, `)`, not ending in `.`.
   - Run `az group exists -n <name>`. If `true`, tell the user the existing group will be reused and ask whether to continue.
   - When the default is chosen, omit `-ResourceGroup` from the command.

5. **Cost alert (optional).** First check whether the subscription has a spending limit: `az rest --method get --url "https://management.azure.com/subscriptions/<subscription-id>/?api-version=2022-12-01" --query subscriptionPolicies.spendingLimit -o tsv`.
   - If it prints `On` (Visual Studio / MSDN credit subscriptions), explain that Azure disables all resources in the subscription, including this VPN, when the monthly credit is used up, so the alert must watch the remaining credit of the whole subscription. Then ask with choices: `Subscription credit alert at 80% (Recommended)` / `Both (subscription credit + VPN resource group)` / `No cost alert`. Do not offer a resource group alert alone here: it does not warn about the credit running out.
   - Otherwise explain that nothing is stopped automatically and a budget only emails, then ask: `VPN resource group alert at 80% (Recommended)` / `No cost alert`.
   - Ask for the email address(es) (free text).
   - Subscription alert: ask for the subscription's monthly credit in USD, as a free-text answer from the user (offer `$50` for Visual Studio Professional and `$150` for Enterprise only as suggested choices). Never use a remembered or example amount; the budget amount always comes from the user in this run. The budget covers everything in the subscription, not just the VPN. Before creating it, run `az rest --method get --url "https://management.azure.com/subscriptions/<subscription-id>/providers/Microsoft.Consumption/budgets?api-version=2023-05-01" --query "value[].{name:name,amount:properties.amount}"`; if a budget already exists, tell the user and ask whether to replace `subscription-credit-budget` or skip.
   - Resource group alert: ask for the monthly budget in USD from the user, suggesting `totalUsdPerMonth` rounded up to the next $5 plus a little headroom for egress as the default choice.
   - Budgets only send emails: they never stop or delete anything, so act on the mail by freeing credit (delete unused resources) or by removing the spending limit in the portal. Azure refreshes cost data every few hours, so alerts can lag. Budgets use calendar months, while a Visual Studio credit resets on the subscription's billing date, so the 80% mark is approximate.

6. **Confirm and run.** Summarize Subscription, Location, VmSize, ResourceGroup, VM name `vpn-<Location>-vm`, the estimated total monthly cost (`totalUsdPerMonth`, plus egress beyond 100 GB), and the cost alert (budget, threshold, emails) or "none"; get a final yes. Then run from the repo root, async, as it takes several minutes:

   ```powershell
   powershell -NoProfile -File .github\skills\deploy-vpn-vm\scripts\deploy-vpn.ps1 -Location japanwest -VmSize Standard_B2ts_v2 -ResourceGroup vpn-japanwest-rg
   ```

   The script validates, deploys, then polls up to 20 × 15 s for `/opt/xray/client-info.txt`. When it is ready, the script prints, in this order: the raw client info, the v2rayN settings table, and the follow-up commands (re-read command, Key Vault, SSH key).

7. **Create the cost alert(s)** chosen in step 5. The resource group alert only after the deployment succeeded, because the group must exist; the subscription alert does not depend on the deployment.

   ```powershell
   # subscription credit alert
   powershell -NoProfile -File .github\skills\deploy-vpn-vm\scripts\Set-CostBudget.ps1 -Amount <credit-usd> -Email <email> -ThresholdPercent 80
   # VPN resource group alert
   powershell -NoProfile -File .github\skills\deploy-vpn-vm\scripts\Set-CostBudget.ps1 -ResourceGroup <actual-rg> -Amount <budget-usd> -Email <email> -ThresholdPercent 80
   ```

   They create or update `subscription-credit-budget` (whole subscription) and `vpn-monthly-budget` (that group); both are monthly on actual spend. If one fails (for example missing permission to create budgets), report the error, say the VPN itself is deployed and working, and offer to retry or skip. Never roll back the deployment because of it.

8. **Hand over the result.** Do not re-run the formatter: relay the v2rayN settings table that `deploy-vpn.ps1` just printed.

   - Show the table to the user (fields: Alias, Address, Port, UUID, Flow, Encryption, Transport protocol, TLS, SNI, Fingerprint, Public Key, Short Id, Spider X) so they can type the values into v2rayN's VLESS server dialog. Also show the raw VLESS link from the output, for import from the clipboard.
   - UUID, Public Key and Short Id are credentials: show them once, and tell the user not to commit or paste them elsewhere.
   - If the output says the settings table could not be built, map the values from the raw text by hand.
   - Then give the v2rayN steps from `README.md`: enable the Mixed Port (e.g. `10808`) and point VS Code's proxy at `127.0.0.1:10808`.
   - If polling timed out (the script ended with an error and printed no table), the VM is still being set up: run `Show-AccessInfo.ps1` (step 9) and re-run its re-read command until it returns the client info, then render the table with `$info | powershell -NoProfile -File .github\skills\deploy-vpn-vm\scripts\Format-ClientInfo.ps1 -Alias vpn-<Location>-reality`.

9. **Relay the follow-up commands.** The script also printed these with the real resource group and VM name; show them to the user as is. Only when the script did not print them (the timeout case above), run this with the resource group and VM name actually used in this run (never an example name):

   ```powershell
   powershell -NoProfile -File .github\skills\deploy-vpn-vm\scripts\Show-AccessInfo.ps1 -ResourceGroup <actual-rg> -VmName vpn-<Location>-vm
   ```

   It prints (a) the `az vm run-command` command to re-read the client info later, and (b) the Key Vault that holds the generated SSH key (`vm-ssh-private-key` / `vm-ssh-public-key`), how to download it, the `ssh` command, and whether the signed-in user can read the vault.
   - The SSH key is only for logging in to the VM; the VPN does not need it.
   - If it reports `DENIED`, relay the `az keyvault set-policy` command it prints. Do not run it unless the user asks.
   - Deployments made by the current `deploy-vpn.ps1` grant the deploying user vault access automatically; older deployments do not.
   - To stop billing: `az group delete -n <actual-rg> --yes` (only after the user asks). The resource group budget is NOT removed with the group, so also run `az rest --method delete --url "https://management.azure.com/subscriptions/<subscription-id>/resourceGroups/<actual-rg>/providers/Microsoft.Consumption/budgets/vpn-monthly-budget?api-version=2023-05-01"` if one was created. Leave `subscription-credit-budget` in place, it protects the whole subscription. The Key Vault stays soft-deleted for 7 days; `az keyvault purge -n <vault> --location <Location>` frees it immediately.

## Common mistakes

- Running the script before confirming the active subscription: with many subscriptions, the VM lands in whichever is default.
- Showing an option without its cost, or showing only the VM price: the public IP and OS disk add about $6/month, so use `totalUsdPerMonth`.
- Hard-coding region or size lists: availability and prices differ per region and subscription, so query them.
- Passing a `-ResourceGroup` that is just the default: omit it so the script derives it from `-Location`.
- Creating the resource group budget before the deployment finished: the group does not exist yet, so the call fails.
- Reusing an example or earlier budget amount (`50`, `20`): every budget amount is asked from the user in the current run.
- Offering only a resource group budget on a spending-limited subscription: it never warns about the credit running out, which is what stops the VPN.
- Dumping raw `client-info.txt` without the settings table: users need each value mapped to a v2rayN field.
- Typing a resource group or VM name from memory or from an example (`vpn-test-rg`...) into a follow-up command: use the values of this run, or run `Show-AccessInfo.ps1`.
- Leaving out the Key Vault: the generated SSH key lives there, and without the vault access policy the user cannot read it.
- Printing the VLESS link into logs, commits, or issues.
