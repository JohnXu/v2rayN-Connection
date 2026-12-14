# v2rayN-Connection
v2rayN Connection, download client please visit https://github.com/2dust/v2rayN

1. ready VM on azure with deploy-vpn.pa1, this script give some example name (resource group name, instances of VM related)

2. Run script to get VLESS information for the deployed VPN VM:
az vm run-command invoke -g vpn-test-rg -n vpn-japanwest-vm --command-id RunShellScript --scripts 'sudo cat /opt/xray/client-info.txt' --query 'value[0].message' -o tsv


Result example:

<img width="674" height="536" alt="image" src="https://github.com/user-attachments/assets/3385a49a-1a9d-4d99-90b3-65d1ae262631" />

3. They will be applied to VLESS on v2rayN
<img width="1155" height="1109" alt="image" src="https://github.com/user-attachments/assets/ee320e74-7988-436d-a4fa-0a2dbf781a81" />

4. Settings on v2rayN should be enable to the Mixed Port, for example endpoint 10808 in local
<img width="1030" height="765" alt="image" src="https://github.com/user-attachments/assets/26369264-a9e5-426f-9004-dc6f944f2d0e" />

5. VSCode setting should work with proxy from previous local endpoint
<img width="1115" height="760" alt="image" src="https://github.com/user-attachments/assets/42906984-1e1e-42ff-a60f-0d7a9168cdfd" />

6. v2rayN main panel will be like below, if you get they connected information, means you got it:
<img width="1211" height="765" alt="image" src="https://github.com/user-attachments/assets/de0d46c5-a8a9-4457-9d2b-44b53ae9eae5" />
