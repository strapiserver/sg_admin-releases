#!/bin/bash
# sg_admin: join this Mac to the Sport & Gadgets tailnet as a staff machine (tag:sg-staff)
# and enable key-only SSH for the admins. Run in Terminal as a normal admin user (it asks for the password once):
#   curl -fsSL https://raw.githubusercontent.com/strapiserver/sg_admin-releases/main/join.sh | bash
# Without a key it shows a QR code / login link: open it on the admin phone signed in as the tailnet admin.
# With a key: SG_TS_KEY=tskey-auth-... bash join.sh     Optional: SG_NAME=sg-anna (tailnet machine name)
# Log: ~/Library/Logs/sg_admin-join.log
set -u

ADMIN_KEYS='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII5EXpoXq++vq4r0jPAZxf/1GqM8hN6VP8cK/d33s0m8 arthurs-macbook-air
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK6Z+U75WFmcOnB4j19UJ+xbEWTjai4HNKYOAqHkhIzn sg-admin-red
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP2juMgCJoRyUnSXRKJ6D9RQfpGfNMXSGhGTzzfQWqgJ sg-admin-msi
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII4t19cX0UPDr/PzL92OvZVDpkB5ONsoTggzqPUzvTKi sg-mac-mini-admin'

LOG="$HOME/Library/Logs/sg_admin-join.log"
mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1

say()  { printf '\033[36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[31mОшибка: %s\033[0m\nЛог: %s\n' "$*" "$LOG"; exit 1; }

[ "$(uname -s)" = Darwin ] || die "скрипт только для macOS"
[ "$(id -u)" -ne 0 ] || die "запусти от обычного пользователя-админа, не через sudo"
osmaj="$(sw_vers -productVersion | cut -d. -f1)"
[ "$osmaj" -ge 11 ] || die "Tailscale требует macOS 11 или новее, здесь $(sw_vers -productVersion)"
TTY=/dev/tty

mkqr() { # $1 = text, $2 = output PNG; built-in CoreImage via JXA: no python, nothing leaves the Mac
  osascript -l JavaScript - "$1" "$2" >/dev/null <<'JS'
ObjC.import('CoreImage'); ObjC.import('AppKit'); ObjC.import('CoreGraphics');
function run(argv) {
  var f = $.CIFilter.filterWithName('CIQRCodeGenerator');
  f.setValueForKey($(argv[0]).dataUsingEncoding($.NSUTF8StringEncoding), 'inputMessage');
  f.setValueForKey($('M'), 'inputCorrectionLevel');
  var qr = f.outputImage, n = qr.extent.size.width, k = Math.max(8, Math.floor(600 / n)), pad = 4 * k;
  var big = qr.imageByApplyingTransform($.CGAffineTransformMakeScale(k, k));
  var side = n * k + 2 * pad;
  var bg = $.CIImage.imageWithColor($.CIColor.colorWithRedGreenBlue(1, 1, 1)).imageByCroppingToRect($.CGRectMake(-pad, -pad, side, side));
  var rep = $.NSBitmapImageRep.alloc.initWithCIImage(big.imageByCompositingOverImage(bg));
  var png = rep.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $());
  if (!png.writeToFileAtomically(argv[1], true)) throw new Error('write failed');
}
JS
}

# --- machine name in the tailnet ---
name="${SG_NAME:-}"
if [ -z "$name" ]; then
  def="sg-$(scutil --get LocalHostName 2>/dev/null || hostname -s)"
  printf 'Имя машины в tailnet, латиницей (Enter = %s): ' "$def" >"$TTY"
  read -r name <"$TTY" || true
  [ -n "$name" ] || name="$def"
fi
name="$(printf '%s' "$name" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9-]/-/g; s/^-*//; s/-*$//')"

say "Нужен пароль администратора (один раз)"
sudo -v <"$TTY" || die "sudo не получил пароль"
( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) >/dev/null 2>&1 &
KA=$!; trap 'kill $KA 2>/dev/null' EXIT   # keep sudo alive while the QR is being scanned

# --- Tailscale (standalone app: no App Store, no Apple ID) ---
APP=/Applications/Tailscale.app
TS="$APP/Contents/MacOS/Tailscale"
if [ ! -x "$TS" ]; then
  say "Скачиваю Tailscale"
  tmpd="$(mktemp -d "${TMPDIR:-/tmp}/sg_admin.XXXXXX")" || die "не создалась временная папка"
  pkg="$tmpd/Tailscale.pkg"   # installer rejects files without the .pkg extension
  curl -fSL --progress-bar -o "$pkg" https://pkgs.tailscale.com/stable/Tailscale-latest-macos.pkg || die "не скачался Tailscale"
  pkgutil --check-signature "$pkg" 2>/dev/null | grep -q 'Tailscale Inc. (W5364U7YZB)' || die "пакет Tailscale без подписи Tailscale Inc., не ставлю"
  say "Ставлю Tailscale"
  if ! sudo installer -pkg "$pkg" -target / ; then
    warn "Последние строки /var/log/install.log:"
    grep -iE 'error|fail|tailscale' /var/log/install.log 2>/dev/null | tail -15
    die "installer не справился (macOS $(sw_vers -productVersion), $(uname -m))"
  fi
  rm -rf "$tmpd"
fi
open -a Tailscale

jfield() { "$TS" status --json 2>/dev/null | sed -n "s/^ *\"$1\": *\"\([^\"]*\)\".*/\1/p" | head -1; }
status() { jfield BackendState; }

st="$(status)"
if [ "$st" = Running ]; then
  say "Tailscale уже подключён (сеть: $(jfield Name)), пропускаю вход"
else
  warn "Открылось окно Tailscale: пройди его кнопками (Continue / Install / Allow)."
  warn "Когда macOS спросит про VPN-конфигурацию или системное расширение: «Разрешить»"
  warn "(если окна нет: Системные настройки -> Конфиденциальность и безопасность -> «Разрешить» внизу)."
  warn "Входить в Tailscale в его окне НЕ нужно, вход будет по QR ниже. Жду до 5 минут."
  ok=no
  for _ in $(seq 1 150); do
    st="$(status)"; case "$st" in NeedsLogin|Stopped|Running|Starting) ok=yes; break ;; esac; sleep 2
  done
  [ "$ok" = yes ] || die "Tailscale не готов (состояние: ${st:-нет ответа}). Разреши VPN/расширение и запусти команду ещё раз"
  up=(up --advertise-tags=tag:sg-staff "--hostname=$name")   # --unattended is Windows-only
  if [ -n "${SG_TS_KEY:-}" ]; then
    up+=("--auth-key=$SG_TS_KEY"); say "Подключаю по ключу"
    "$TS" "${up[@]}" || die "tailscale up не прошёл"
  else
    # The text QR in Terminal is often unreadable: catch the login URL and show it as a PNG in Preview.
    qdir="$(mktemp -d "${TMPDIR:-/tmp}/sg_qr.XXXXXX")" || die "не создалась временная папка"
    "$TS" "${up[@]}" >"$qdir/up.log" 2>&1 &
    uppid=$!
    url=""
    for _ in $(seq 1 60); do
      url="$(grep -Eo 'https://login\.tailscale\.com/[A-Za-z0-9/._?=&-]+' "$qdir/up.log" | head -1)"
      [ -n "$url" ] && break
      kill -0 "$uppid" 2>/dev/null || break
      sleep 1
    done
    if [ -n "$url" ]; then
      if mkqr "$url" "$qdir/tailscale-login.png" && open -a Preview "$qdir/tailscale-login.png"; then
        say "QR открыт картинкой в Просмотре: отсканируй телефоном и войди админом tailnet"
      else
        warn "Картинку QR сделать не удалось: открываю ссылку в браузере, войди там админом tailnet"
        open "$url" 2>/dev/null || true
      fi
      say "Или открой ссылку: $url"
      say "Жду входа..."
    else
      cat "$qdir/up.log"
    fi
    wait "$uppid"; rc=$?
    osascript -e 'tell application "Preview" to close (every window whose name contains "tailscale-login")' >/dev/null 2>&1 || true
    [ "$rc" -eq 0 ] || { [ -n "$url" ] && cat "$qdir/up.log"; die "tailscale up не прошёл"; }
    rm -rf "$qdir"
  fi
fi
ip="$("$TS" ip -4 2>/dev/null | head -1)"

# --- SSH: admin keys, key-only login ---
say "Настраиваю SSH"
mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
touch "$HOME/.ssh/authorized_keys"; chmod 600 "$HOME/.ssh/authorized_keys"
printf '%s\n' "$ADMIN_KEYS" | while IFS= read -r k; do
  grep -qF "$k" "$HOME/.ssh/authorized_keys" || printf '%s\n' "$k" >>"$HOME/.ssh/authorized_keys"
done
# key-only login for sshd (macOS 13+ reads sshd_config.d)
if [ -d /etc/ssh/sshd_config.d ] || sudo mkdir -p /etc/ssh/sshd_config.d; then
  printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' | sudo tee /etc/ssh/sshd_config.d/050-sg_admin.conf >/dev/null
fi
sudo systemsetup -setremotelogin on >/dev/null 2>&1 || true   # may need Full Disk Access; fallback below
if ! nc -z 127.0.0.1 22 2>/dev/null; then
  sudo launchctl enable system/com.openssh.sshd 2>/dev/null
  sudo launchctl load -w /System/Library/LaunchDaemons/ssh.plist 2>/dev/null
fi
if nc -z 127.0.0.1 22 2>/dev/null; then
  sshok=yes
else
  sshok=no
  open "x-apple.systempreferences:com.apple.Sharing-Settings.extension" 2>/dev/null || true
  warn "SSH не включился сам. Включи вручную: Системные настройки -> Основные -> Общий доступ -> «Удалённый вход» (Remote Login) -> вкл."
fi

echo
printf '\033[32mГотово: %s  %s  (macOS %s, %s)\033[0m\n' "$name" "${ip:-нет IP}" "$(sw_vers -productVersion)" "$(uname -m)"
printf '\033[32mSSH: ssh %s@%s   (порт 22 открыт: %s)\033[0m\n' "$USER" "${ip:-?}" "$sshok"
