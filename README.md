# sg_admin — установка

Публичные установщики и скрипты sg_admin (Sport & Gadgets). Ключей и настроек компании здесь нет.

## Подключить Windows-машину к tailnet

PowerShell **от администратора** (Win+X → «Windows PowerShell (администратор)» на Win10, «Терминал (администратор)» на Win11):

```powershell
irm https://raw.githubusercontent.com/strapiserver/sg_admin-releases/main/join.ps1 | iex
```

Скрипт спросит имя машины, поставит Tailscale и покажет QR-код. Его нужно отсканировать телефоном и войти
админом tailnet. Затем он включит SSH и RDP, доступные только из tailnet.

С ключом, без QR: `$env:SG_TS_KEY='tskey-auth-...'; irm https://raw.githubusercontent.com/strapiserver/sg_admin-releases/main/join.ps1 | iex`
