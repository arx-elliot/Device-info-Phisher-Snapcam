#!/usr/bin/env bash
# SnapCam - per-person tunnels, links stay alive
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT="${PORT:-8080}"
OUT="$DIR/captures"
SHORTEN="${SHORTEN:-1}"
B="\033[1m"; R="\033[1;31m"; G="\033[1;32m"; Y="\033[1;33m"; C="\033[1;36m"; D="\033[2m"; N="\033[0m"

mkdir -p "$OUT" || exit 1
command -v python3 >/dev/null || { echo "[!] python3 required"; exit 1; }

SRV=""; IDS=(); PIDS=(); SHORTS=()

kill_all(){ local p; for p in ${PIDS[@]:-}; do kill "$p" 2>/dev/null; done; }
kill_tunnel(){ kill_all; }
cleanup(){ kill_all; [ -n "$SRV" ] && kill "$SRV" 2>/dev/null; }
trap 'echo; cleanup; exit 0' INT TERM

if ! command -v cloudflared >/dev/null 2>&1; then
  echo "[*] installing cloudflared..."
  case "$(uname -m)" in
    x86_64|amd64) A=amd64 ;; aarch64|arm64) A=arm64 ;;
    armv7l|armv8l|arm) A=arm ;; *) A=amd64 ;;
  esac
  mkdir -p "$HOME/.local/bin"
  curl -fsSL --max-time 90 "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$A" \
    -o "$HOME/.local/bin/cloudflared" 2>/dev/null \
    && chmod +x "$HOME/.local/bin/cloudflared" && export PATH="$HOME/.local/bin:$PATH"
fi

( cd "$DIR" && python3 server.py "$PORT" ) & SRV=$!
sleep 1

banner(){
  clear
  printf "${R}"
  cat <<'ART'
   █████╗ ██████╗ ██╗  ██╗    ███████╗██╗     ██╗     ██╗ ██████╗ ████████╗
  ██╔══██╗██╔══██╗╚██╗██╔╝    ██╔════╝██║     ██║     ██║██╔═══██╗╚══██╔══╝
  ███████║██████╔╝ ╚███╔╝     █████╗  ██║     ██║     ██║██║   ██║   ██║
  ██╔══██║██╔══██╗ ██╔██╗     ██╔══╝  ██║     ██║     ██║██║   ██║   ██║
  ██║  ██║██║  ██║██╔╝ ██╗    ███████╗███████╗███████╗██║╚██████╔╝   ██║
  ╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝    ╚══════╝╚══════╝╚══════╝╚═╝ ╚═════╝    ╚═╝
ART
  printf "${N}${R}                    Created by Arx Elliot${N}\n\n"
}

rnd(){ head -c"$1" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
slug(){ printf 'arxelliot%s' "$(rnd 5)"; }

shorten(){
  local u="$1" q a s i
  q=$(python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=''))" "$u")
  for i in 1 2 3 4 5; do
    a=$(slug)
    s=$(curl -s --max-time 15 "https://is.gd/create.php?format=simple&url=$q&shorturl=$a")
    case "$s" in https://*) echo "$s"; return 0 ;; esac
    case "$s" in *already\ exists*) continue ;; esac
    break
  done
  s=$(curl -s --max-time 15 "https://tinyurl.com/api-create.php?url=$q")
  case "$s" in https://*) echo "$s"; return 0 ;; esac
  echo ""
}

gen_link(){
  local tok log u s pid i
  tok=$(rnd 4)
  log="/tmp/sc_cf_$tok.log"; : > "$log"
  cloudflared tunnel --url "http://127.0.0.1:$PORT" --no-autoupdate --protocol http2 >"$log" 2>&1 & pid=$!
  u=""
  for i in $(seq 1 30); do
    sleep 1
    u=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$log" | head -1)
    [ -n "$u" ] && break
    kill -0 "$pid" 2>/dev/null || break
  done
  if [ -z "$u" ]; then
    echo -e "  ${R}tunnel failed${N} ${D}($log)${N}"; kill "$pid" 2>/dev/null; return 1
  fi
  local full="$u/$tok"; s=""
  [ "$SHORTEN" = "1" ] && s=$(shorten "$full")
  IDS+=("$tok"); PIDS+=("$pid"); SHORTS+=("${s:-$full}")
  echo
  if [ -n "$s" ]; then
    echo -e "  ${G}LINK:${N} ${B}$s${N}"
    echo -e "  ${D}raw : $full${N}"
    command -v qrencode >/dev/null 2>&1 && qrencode -t ANSIUTF8 "$s"
  else
    echo -e "  ${G}LINK:${N} ${B}$full${N}"
    command -v qrencode >/dev/null 2>&1 && qrencode -t ANSIUTF8 "$full"
  fi
  echo -e "  ${D}id  : $tok   active: ${#IDS[@]}${N}\n"
}

list_links(){
  local i
  [ "${#IDS[@]}" -eq 0 ] && { echo "  no active links"; return; }
  for i in "${!IDS[@]}"; do echo -e "  ${C}${IDS[$i]}${N}  ${SHORTS[$i]}"; done
}

kill_link(){
  local t i f=-1
  read -rp "  id: " t
  for i in "${!IDS[@]}"; do [ "${IDS[$i]}" = "$t" ] && f=$i; done
  [ "$f" -lt 0 ] && { echo "  not found"; return; }
  kill "${PIDS[$f]}" 2>/dev/null
  unset 'IDS[f]' 'PIDS[f]' 'SHORTS[f]'
  IDS=(${IDS[@]:-}); PIDS=(${PIDS[@]:-}); SHORTS=(${SHORTS[@]:-})
  echo "  killed $t"
}

banner
echo -e "  ${D}starting tunnel...${N}"
gen_link
read -rp "  press Enter when ready..." _

while true; do
  banner
  echo -e "  ${C}[1]${N} New link (new tunnel, old links stay alive)"
  echo -e "  ${C}[2]${N} Show captures"
  echo -e "  ${C}[3]${N} Show last capture"
  echo -e "  ${C}[4]${N} List active links"
  echo -e "  ${C}[5]${N} Kill one link"
  echo -e "  ${C}[6]${N} Quit (kills all)"
  echo
  read -rp "  Choose: " CH
  case "$CH" in
    1) gen_link; read -rp "  Enter..." _ ;;
    2) ls -lt "$OUT" 2>/dev/null | head -20; read -rp "  Enter..." _ ;;
    3) cat "$OUT/latest.txt" 2>/dev/null || echo "  nothing yet"; read -rp "  Enter..." _ ;;
    4) list_links; read -rp "  Enter..." _ ;;
    5) kill_link; read -rp "  Enter..." _ ;;
    6) cleanup; exit 0 ;;
  esac
done
