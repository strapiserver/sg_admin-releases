# sg_admin: join this Windows machine to the Sport & Gadgets tailnet as a staff machine (tag:sg-staff)
# and open SSH/RDP to the tailnet only. Run in an elevated PowerShell (Win+X -> Windows PowerShell (Admin) on Win10, Terminal (Admin) on Win11):
#   irm https://raw.githubusercontent.com/strapiserver/sg_admin-releases/main/join.ps1 | iex
# Without a key it shows a QR code / login link: open it on the admin phone signed in as the tailnet admin.
# With a key: $env:SG_TS_KEY='tskey-auth-...'; irm ... | iex
# Optional: $env:SG_NAME='sg-anna' (tailnet machine name). Log: C:\ProgramData\sg_admin\join.log

function Install-SgJoin {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'   # the PS 5.1 progress bar makes downloads 10x slower
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    # Public keys allowed to SSH in (admin side). Public, safe to publish.
    $adminKeys = @(
        'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII5EXpoXq++vq4r0jPAZxf/1GqM8hN6VP8cK/d33s0m8 arthurs-macbook-air',
        'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK6Z+U75WFmcOnB4j19UJ+xbEWTjai4HNKYOAqHkhIzn sg-admin-red',
        'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP2juMgCJoRyUnSXRKJ6D9RQfpGfNMXSGhGTzzfQWqgJ sg-admin-msi',
        'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII4t19cX0UPDr/PzL92OvZVDpkB5ONsoTggzqPUzvTKi sg-mac-mini-admin'
    )

    function Say($t) { Write-Host "==> $t" -ForegroundColor Cyan }

    $me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'Нужен PowerShell от администратора: Win+X -> Windows PowerShell (администратор) / Терминал (администратор).' -ForegroundColor Red
        return
    }
    $dir = "$env:ProgramData\sg_admin"
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Start-Transcript -Path "$dir\join.log" -Append | Out-Null
    try {
        # --- machine name in the tailnet ---
        $name = $env:SG_NAME
        if (-not $name) {
            $name = Read-Host "Имя машины в tailnet, латиницей (Enter = sg-$($env:COMPUTERNAME.ToLower()))"
            if (-not $name) { $name = "sg-$($env:COMPUTERNAME)" }
        }
        $name = ($name.ToLower() -replace '[^a-z0-9-]', '-').Trim('-')

        # --- Tailscale ---
        $ts = "$env:ProgramFiles\Tailscale\tailscale.exe"
        if (-not (Test-Path $ts)) {
            $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
            $msi = "$env:TEMP\tailscale-setup.msi"
            Say "Скачиваю Tailscale ($arch)"
            Invoke-WebRequest "https://pkgs.tailscale.com/stable/tailscale-setup-latest-$arch.msi" -OutFile $msi -UseBasicParsing
            Say 'Ставлю Tailscale'
            $p = Start-Process msiexec.exe -Wait -PassThru -ArgumentList "/i `"$msi`" /qn /norestart TS_UNATTENDEDMODE=always TS_INSTALLUPDATES=always"
            if ($p.ExitCode -notin 0, 3010) { throw "msiexec вернул $($p.ExitCode)" }
        }
        for ($i = 0; $i -lt 60 -and (Get-Service Tailscale -ErrorAction SilentlyContinue).Status -ne 'Running'; $i++) { Start-Sleep 1 }

        # native tools write to stderr; under 'Stop' Windows PowerShell 5.1 would treat that as a fatal error
        $ErrorActionPreference = 'Continue'
        $state = $null
        try { $state = (& $ts status --json 2>$null | Out-String | ConvertFrom-Json) } catch { }
        if ($state -and $state.BackendState -eq 'Running') {
            Say "Tailscale уже подключён: $($state.CurrentTailnet.Name), $($state.Self.HostName). Пропускаю вход."
        } else {
            $upArgs = @('up', '--unattended', '--advertise-tags=tag:sg-staff', "--hostname=$name")
            if ($env:SG_TS_KEY) {
                $upArgs += "--auth-key=$env:SG_TS_KEY"
                Say 'Подключаю по ключу'
            } else {
                $upArgs += '--qr'
                Say 'Отсканируй QR телефоном (или открой ссылку) и войди админом tailnet. Жду...'
            }
            & $ts @upArgs
            if ($LASTEXITCODE -ne 0) { throw "tailscale up вернул $LASTEXITCODE" }
        }
        $ip = (& $ts ip -4 2>$null | Select-Object -First 1)
        $ErrorActionPreference = 'Stop'

        # --- OpenSSH Server, tailnet only ---
        # The Windows Update path (Add-WindowsCapability) can hang for an hour on some machines,
        # so install Microsoft's Win32-OpenSSH MSI from GitHub first and use Windows Update only as a fallback.
        if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
            try {
                Say 'Ставлю OpenSSH Server (MSI Microsoft с GitHub, ~1 минута)'
                $sshArch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'ARM64' } else { 'Win64' }
                $rel = Invoke-RestMethod 'https://api.github.com/repos/PowerShell/Win32-OpenSSH/releases/latest' -UseBasicParsing
                $asset = $rel.assets | Where-Object name -like "OpenSSH-$sshArch-v*.msi" | Select-Object -First 1
                if (-not $asset) { throw "нет MSI для $sshArch в релизе $($rel.tag_name)" }
                $sshMsi = "$env:TEMP\$($asset.name)"
                Invoke-WebRequest $asset.browser_download_url -OutFile $sshMsi -UseBasicParsing
                $p = Start-Process msiexec.exe -Wait -PassThru -ArgumentList "/i `"$sshMsi`" /qn /norestart"
                if ($p.ExitCode -notin 0, 3010) { throw "msiexec OpenSSH вернул $($p.ExitCode)" }
            } catch {
                Say "MSI не встал ($_). Ставлю через Windows Update (1-5 минут, бывает дольше)"
                $cap = Get-WindowsCapability -Online | Where-Object Name -like 'OpenSSH.Server*' | Select-Object -First 1
                Add-WindowsCapability -Online -Name $cap.Name | Out-Null
            }
        }
        Set-Service sshd -StartupType Automatic
        Start-Service sshd
        New-Item -Path 'HKLM:\SOFTWARE\OpenSSH' -Force -ErrorAction SilentlyContinue | Out-Null
        New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -PropertyType String -Force `
            -Value "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" | Out-Null
        $akf = "$env:ProgramData\ssh\administrators_authorized_keys"
        Set-Content -Path $akf -Value $adminKeys -Encoding ascii
        icacls.exe $akf /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
        # the rule Windows / the MSI creates allows any address: narrow every inbound TCP 22 rule to the tailnet
        Get-NetFirewallPortFilter -Protocol TCP -ErrorAction SilentlyContinue | Where-Object LocalPort -eq '22' |
            Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object Direction -eq 'Inbound' |
            Set-NetFirewallRule -RemoteAddress 100.64.0.0/10
        if (-not (Get-NetFirewallRule -Name 'sg-ssh-tailnet' -ErrorAction SilentlyContinue)) {
            New-NetFirewallRule -Name 'sg-ssh-tailnet' -DisplayName 'sg_admin SSH (tailnet only)' -Direction Inbound `
                -Protocol TCP -LocalPort 22 -RemoteAddress 100.64.0.0/10 -Action Allow | Out-Null
        }

        # --- Remote Desktop, tailnet only (not on Home editions) ---
        $os = (Get-CimInstance Win32_OperatingSystem).Caption
        if ($os -notmatch 'Home') {
            Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
            if (-not (Get-NetFirewallRule -Name 'sg-rdp-tailnet' -ErrorAction SilentlyContinue)) {
                New-NetFirewallRule -Name 'sg-rdp-tailnet' -DisplayName 'sg_admin RDP (tailnet only)' -Direction Inbound `
                    -Protocol TCP -LocalPort 3389 -RemoteAddress 100.64.0.0/10 -Action Allow | Out-Null
            }
        }

        Write-Host ''
        Write-Host "Готово: $name  $ip  ($os)" -ForegroundColor Green
        Write-Host "SSH: ssh $($env:USERNAME)@$ip    RDP: ${ip}:3389" -ForegroundColor Green
    } catch {
        Write-Host "Ошибка: $_" -ForegroundColor Red
        Write-Host "Лог: $dir\join.log" -ForegroundColor Red
    } finally {
        Stop-Transcript | Out-Null
    }
}
Install-SgJoin
