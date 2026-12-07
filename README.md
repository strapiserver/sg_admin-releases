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

## Подключить Mac к tailnet

Terminal, обычный пользователь-админ (пароль спросит один раз):

```bash
curl -fsSL https://raw.githubusercontent.com/strapiserver/sg_admin-releases/main/join.sh | bash
```

Скрипт спросит имя машины, поставит Tailscale, покажет QR-код (скан телефоном, вход админом tailnet) и включит
SSH только по ключам админов. Один ручной клик: разрешить системное расширение/VPN в Системных настройках.
С ключом: `SG_TS_KEY=tskey-auth-... bash join.sh`. Лог: `~/Library/Logs/sg_admin-join.log`.

## Новый Mac с нуля (по шагам)

1. Войти в macOS пользователем-админом, открыть Terminal (Cmd+Пробел → «Терминал»).
2. Tailscale + SSH (команда выше). Разрешить расширение/VPN, отсканировать QR.
3. SG Admin (через curl, не через браузер: приложение не нотаризовано, скачанный браузером файл macOS заблокирует):

```bash
curl -fsSL https://github.com/strapiserver/sg_admin-releases/releases/latest/download/SG.Admin_universal.app.tar.gz | tar xz -C /Applications && open "/Applications/SG Admin.app"
```

4. Claude Code:

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

5. Ключи кладёт админ со своей машины: `admin/push-keys.sh <ssh-host>`.
