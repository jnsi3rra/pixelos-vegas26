#!/usr/bin/env bash
#
# flash-vegas26.sh - install this PixelOS build on a moto g power - 2026
# (XT2617V, codename vegas26), slot A, with optional backup and Magisk.
#
# Usage: ./flash-vegas26.sh            (interactive: asks every question)
#        ./flash-vegas26.sh --help     (all options)
#
# USE AT YOUR OWN RISK. Flashing can make the phone unusable and erases data
# when asked to. Read README.md first.

set -uo pipefail

# --- constants for this device and build --------------------------------------
readonly SKU=XT2617V
readonly PRODUCT=vegas
readonly FIRMWARE=W1WEOS36.48-22-3-3-4-3      # stock firmware the build is made for
readonly OUR_PRODUCT_NAME=custom_vegas26      # ro.product.name of this build
readonly MIN_BATTERY=50
# Signing certificate of the official Magisk APK (topjohnwu, "CN=John Wu").
readonly MAGISK_CERT_SHA256=b4cb83b4dad99f997dbe872f013aa16c14eec41d167021f371f7e1330f273ee6
readonly MAGISK_RELEASES=https://api.github.com/repos/topjohnwu/Magisk/releases/latest

# The bootloader accepts all of these: dtbo/vbmeta/vbmeta_system directly, and
# boot/init_boot/vendor_boot once this build's vbmeta is in place (their hashes
# then match, so bootloader preflash validation passes). init_boot is NOT exposed
# by the stock fastbootd, so it must be written here, not in fastbootd.
readonly LK_IMAGES="dtbo vbmeta vbmeta_system"
readonly BOOT_IMAGES="boot init_boot vendor_boot"
readonly LOGICAL="system system_ext product vendor vendor_dlkm"
readonly MARKER=logs/.flash-in-progress      # exists while a flash is unfinished

FASTBOOT=${FASTBOOT:-fastboot}
ADB=${ADB:-adb}

# --- options ------------------------------------------------------------------
WIPE= MAGISK= BACKUP= SERIAL= ASSUME_YES=0 MAGISK_APK=
usage() {
    cat <<'EOF'
Usage: ./flash-vegas26.sh [options]

Without options every choice is asked interactively.

  --wipe              erase all data (required when coming from stock or another ROM)
  --keep-data         keep data (only when updating an install of this build)
  --magisk            root the build with Magisk after installing it
  --no-magisk         do not install Magisk
  --magisk-apk FILE   use this Magisk APK instead of downloading the latest release
  --backup MODE       none | files | partitions   (see README.md, "Backups")
  -s SERIAL           phone to use when several are connected
  --yes               do not ask for confirmations (for automation; dangerous)
  -h, --help          this text

Environment: FASTBOOT and ADB select other binaries.
EOF
}
while [ $# -gt 0 ]; do
    case "$1" in
        --wipe) WIPE=yes ;;
        --keep-data) WIPE=no ;;
        --magisk) MAGISK=yes ;;
        --no-magisk) MAGISK=no ;;
        --magisk-apk) MAGISK_APK=$(readlink -f -- "${2:-}") && [ -n "${2:-}" ] && [ -f "$MAGISK_APK" ] \
                          || { echo "--magisk-apk: file '${2:-}' not found"; exit 2; }
                      MAGISK=yes; shift ;;
        --backup) BACKUP=${2:-}; [ $# -ge 2 ] && shift
                  case "$BACKUP" in none|files|partitions) ;; *) echo "--backup: none, files or partitions"; exit 2;; esac ;;
        -s) [ -n "${2:-}" ] || { echo "-s needs a serial number"; exit 2; }
            SERIAL=$2; shift ;;
        --yes) ASSUME_YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1"; usage; exit 2 ;;
    esac
    shift
done

if [ $ASSUME_YES = 1 ] && [ -z "$WIPE" ]; then
    echo "--yes needs an explicit --wipe or --keep-data"; exit 2
fi
if [ $ASSUME_YES = 1 ] && [ -z "$MAGISK" ]; then MAGISK=no; fi

cd "$(dirname "$(readlink -f "$0")")" || exit 1
WORKDIR=$(pwd)
STAMP=$(date +%Y%m%d-%H%M%S)
mkdir -p logs
LOG="$WORKDIR/logs/flash-$STAMP.log"
if [ -t 1 ]; then B=$'\e[1m' R=$'\e[31m' G=$'\e[32m' Y=$'\e[33m' N=$'\e[0m'; else B= R= G= Y= N=; fi
# tee ignores Ctrl+C and hang-up so output and log survive during flashing.
exec > >(trap '' INT TERM HUP PIPE
         exec tee >(sed -u 's/\x1b\[[0-9;]*m//g; s/\r/\n/g' >> "$LOG")) 2>&1

# --- output helpers ---------------------------------------------------------
say()  { printf '\n%s== %s%s\n' "$B" "$*" "$N"; }
info() { printf '   %s\n' "$*"; }
ok()   { printf '   %s%s%s\n' "$G" "$*" "$N"; }
warn() { printf '   %sWARNING: %s%s\n' "$Y" "$*" "$N"; }
die()  {
    printf '\n%sSTOPPED: %s%s\n' "$R" "$*" "$N"
    if [ "${CRITICAL:-0}" = 1 ]; then
        printf '%s%s%s\n' "$R" "The phone was stopped in the middle of flashing. Do not reboot it into Android." "$N"
        printf '%s\n' "Keep it connected, fix the cause, and run this script again: every step is safe to repeat." \
                      "If it is not in fastboot mode any more: hold Power + Volume Down until the fastboot screen appears."
    fi
    printf 'Log: %s\n' "$LOG"
    exit 1
}
ask_yn() {   # ask_yn "question" default(y|n) -> 0 for yes
    local a d=$2
    [ $ASSUME_YES = 1 ] && [ "$d" = y ] && return 0
    [ $ASSUME_YES = 1 ] && return 1
    while :; do
        read -r -p "   $1 [$( [ "$d" = y ] && echo Y/n || echo y/N )] " a </dev/tty || die "no answer"
        a=${a:-$d}
        case "$a" in y|Y|yes|YES) return 0 ;; n|N|no|NO) return 1 ;; esac
    done
}
confirm_word() {   # confirm_word WORD "text"
    [ $ASSUME_YES = 1 ] && return 0
    local a
    read -r -p "   $2 Type $1 to continue: " a </dev/tty || die "no answer"
    [ "$a" = "$1" ] || die "cancelled by the user, nothing was changed on the phone"
}
need() { command -v "$1" >/dev/null 2>&1 || die "'$1' is not installed. $2"; }

# --- device helpers ---------------------------------------------------------
# fastboot output is always read to the end: cutting it (for example with
# "| head") can hang the bootloader until it is rebooted with the buttons.
fb() { "$FASTBOOT" ${SERIAL:+-s "$SERIAL"} "$@"; }
ad() { "$ADB" ${SERIAL:+-s "$SERIAL"} "$@"; }
getvar() {
    local out
    out=$(timeout 20 "$FASTBOOT" ${SERIAL:+-s "$SERIAL"} getvar "$1" 2>&1) || true
    printf '%s\n' "$out" | tr -d '\r' | sed -n "s/^\(([a-z]*) \)\{0,1\}$1: *//p" | head -n 1
}
fbrun() {   # run a fastboot command; any failure stops the script
    local out rc
    out=$(fb "$@" 2>&1); rc=$?
    printf '%s\n' "$out" | grep -E 'OKAY|FAILED|error|Preflash|Resizing' | sed 's/^/   /'
    if [ $rc -ne 0 ] || printf '%s' "$out" | grep -q -E 'FAILED|Preflash validation failed'; then
        die "'fastboot $*' failed (see above)"
    fi
}
adb_state() {   # device | unauthorized | recovery | sideload | (empty)
    "$ADB" devices 2>/dev/null | tr -d '\r' | awk -v s="$SERIAL" 'NR > 1 && NF >= 2 && (s == "" || $1 == s) {print $2; exit}'
}
fb_present() {
    [ -n "$("$FASTBOOT" devices 2>/dev/null | tr -d '\r' | awk -v s="$SERIAL" 'NF && (s == "" || $1 == s)')" ]
}
prop() { ad shell getprop "$1" 2>/dev/null | tr -d '\r'; }
has_root() { [ "$(timeout 20 "$ADB" ${SERIAL:+-s "$SERIAL"} shell 'su -c id -u' 2>/dev/null | tr -d '\r')" = 0 ]; }
rsh() { ad shell "su -c '$1'" 2>/dev/null | tr -d '\r'; }   # root shell, simple commands only

wait_fastboot_mode() {   # wait_fastboot_mode yes|no seconds (yes = fastbootd)
    local i
    for ((i = 0; i < $2; i += 2)); do
        fb_present && [ "$(getvar is-userspace)" = "$1" ] && return 0
        sleep 2
    done
    return 1
}
wait_android() {   # wait_android seconds -> 0 when booted and adb authorized
    local i st shown=0
    for ((i = 0; i < $1; i += 5)); do
        st=$(adb_state)
        if [ "$st" = device ] && [ "$(prop sys.boot_completed)" = 1 ]; then return 0; fi
        if [ "$st" = unauthorized ] && [ $shown = 0 ]; then
            warn "On the phone: unlock it and tap Allow on 'Allow USB debugging?' (tick 'Always allow')."
            shown=1
        fi
        if [ $i -ge 30 ] && fb_present; then return 2; fi
        sleep 5
    done
    return 1
}
progress() {   # progress done total label
    local pct=0 w=30 f
    [ "$2" -gt 0 ] && pct=$(( $1 * 100 / $2 ))
    f=$(( pct * w / 100 ))
    printf '\r   [%-*s] %3d%%  %s' "$w" "$(printf '%*s' "$f" '' | tr ' ' '#')" "$pct" "$3"
}

# =============================================================================
cat <<EOF
${B}PixelOS installer for the moto g power - 2026 (XT2617V, vegas26)${N}

${R}USE AT YOUR OWN RISK.${N} Flashing a custom ROM can make the phone unusable, and it
can erase everything on it. You are responsible for your device and your data.
This script only works on an XT2617V with an unlocked bootloader on stock
firmware $FIRMWARE.
Log of this run: $LOG
EOF
if [ $ASSUME_YES = 0 ]; then
    confirm_word AGREE "I understand the risk and want to continue."
fi

# --- 1. computer ------------------------------------------------------------
say "Checking this computer"
[ "${BASH_VERSINFO[0]}" -ge 4 ] || die "bash 4 or newer is required"
need "$FASTBOOT" "Install Android platform-tools: https://developer.android.com/tools/releases/platform-tools"
need "$ADB" "Install Android platform-tools: https://developer.android.com/tools/releases/platform-tools"
need sha256sum "Install coreutils."
need timeout "Install coreutils."
fbver=$("$FASTBOOT" --version 2>/dev/null | sed -n 's/^fastboot version \([0-9]*\).*/\1/p' | head -n 1)
[ -n "$fbver" ] && [ "$fbver" -ge 33 ] || die "fastboot ${fbver:-?} is too old; version 33 or newer is required (Android platform-tools)"
ok "fastboot $("$FASTBOOT" --version | head -n 1 | awk '{print $3}'), adb found"

for f in $LK_IMAGES $BOOT_IMAGES $LOGICAL super_empty; do
    if [ ! -s "$f.img" ] && [ -s "$f.img.xz" ]; then
        need xz "Install xz-utils to unpack $f.img.xz."
        info "Unpacking $f.img.xz"
        xz -dk "$f.img.xz" || die "could not unpack $f.img.xz (disk full, or less than 1 GB of free RAM?)"
    fi
    [ -s "$f.img" ] || die "$f.img is missing next to this script"
done
if [ -f SHA256SUMS ]; then
    info "Verifying image checksums (takes a minute)"
    sha256sum -c --quiet --ignore-missing SHA256SUMS || die "the images are damaged or incomplete; download them again"
    ok "Images are intact"
else
    warn "SHA256SUMS not found: images cannot be verified"
fi

# --- 2. phone ---------------------------------------------------------------
say "Looking for the phone"
if [ -z "$SERIAL" ]; then
    n=$( { "$FASTBOOT" devices 2>/dev/null; "$ADB" devices 2>/dev/null | awk 'NR > 1'; } | awk 'NF' | wc -l)
    [ "$n" -le 1 ] || die "more than one phone is connected. Disconnect the others or use -s SERIAL"
fi
MODE=none
for ((i = 0; i < 300; i += 3)); do
    st=$(adb_state)
    if [ "$st" = device ]; then MODE=android; break; fi
    if fb_present; then MODE=fastboot; break; fi
    if [ $i = 0 ]; then
        info "Connect the phone by USB. Either boot it with USB debugging enabled"
        info "(Settings > System > Developer options), or power it off and hold"
        info "Power + Volume Down until the fastboot screen appears."
    fi
    [ "$st" = unauthorized ] && [ $((i % 30)) = 0 ] && warn "Tap Allow on 'Allow USB debugging?' on the phone."
    sleep 3
done
if [ $MODE = none ]; then
    [ "$(adb_state)" = unauthorized ] && die "the phone did not allow USB debugging: tap Allow on the phone and run again"
    die "no phone found after 5 minutes"
fi

CURRENT=unknown ROOT=no
if [ $MODE = android ]; then
    [ "$(prop ro.boot.hardware.sku)" = "$SKU" ] || die "this phone is not an $SKU (it reports '$(prop ro.boot.hardware.sku)')"
    [ "$(prop ro.product.device)" = "$PRODUCT" ] || die "this phone is not a $PRODUCT"
    case "$(prop ro.boot.bootloader)" in *"$FIRMWARE"*) ;; *) die "bootloader is not from stock firmware $FIRMWARE";; esac
    [ "$(prop ro.boot.slot_suffix)" = _a ] || die "the phone runs from slot B; this script supports slot A only"
    level=$(ad shell dumpsys battery 2>/dev/null | tr -d '\r' | awk -F': ' '/ level:/{print $2; exit}')
    if [ -n "$level" ] && [ "$level" -lt "$MIN_BATTERY" ]; then
        die "battery is at ${level}%. Charge it to at least ${MIN_BATTERY}% first"
    fi
    [ "$(prop ro.product.name)" = "$OUR_PRODUCT_NAME" ] && CURRENT=ours || CURRENT=other
    has_root && ROOT=yes
    ok "$SKU found in Android, battery ${level:-?}%, running $( [ $CURRENT = ours ] && echo 'this ROM' || echo 'stock or another ROM'), root: $ROOT"
else
    ok "Phone found in fastboot mode"
    warn "Battery level cannot be read in fastboot mode: make sure it is charged to at least ${MIN_BATTERY}%."
fi

# --- 3. choices -------------------------------------------------------------
say "Choices"
if [ -z "$BACKUP" ]; then
    if [ $MODE != android ]; then
        BACKUP=none
        info "Backup: not possible from fastboot mode (boot the phone into Android for a backup)."
        [ $ASSUME_YES = 1 ] || ask_yn "Continue without a backup?" n || die "cancelled; boot the phone with USB debugging and run again"
    else
        echo "   Backup before flashing:"
        echo "     1) none"
        echo "     2) files: photos, downloads and other internal storage, plus the app list"
        if [ $ROOT = yes ]; then
            echo "     3) partitions: firmware partitions incl. IMEI/modem calibration, boot images (root, ~2 GB)"
        else
            echo "     3) partitions: not available, needs root on the current system"
        fi
        BACKUP=none
        if [ $ASSUME_YES = 0 ]; then
            while :; do
                read -r -p "   Choose 1, 2 or 3: " a </dev/tty || die "no answer"
                case "$a" in
                    1) BACKUP=none; break ;;
                    2) BACKUP=files; break ;;
                    3) [ $ROOT = yes ] && { BACKUP=partitions; break; }; echo "   Needs root." ;;
                esac
            done
        fi
    fi
fi
if [ "$BACKUP" != none ] && [ $MODE != android ]; then die "a backup needs the phone booted into Android with USB debugging"; fi
if [ "$BACKUP" = partitions ] && [ $ROOT != yes ]; then die "a partition backup needs root on the current system"; fi

if [ $CURRENT = other ]; then
    [ "$WIPE" = no ] && die "the phone runs stock or another ROM: --keep-data is not possible, data must be erased"
    WIPE=yes
    info "Data: will be ERASED (required when coming from stock or another ROM)."
elif [ -z "$WIPE" ]; then
    if [ $CURRENT = unknown ]; then
        info "The installed system is unknown (phone is in fastboot mode)."
        info "Coming from stock or another ROM, data MUST be erased or the phone will not start."
    fi
    if ask_yn "Erase all data on the phone?" "$( [ $CURRENT = ours ] && echo n || echo y )"; then WIPE=yes; else WIPE=no; fi
fi

if [ -z "$MAGISK" ]; then
    if ask_yn "Install Magisk (root)?" n; then MAGISK=yes; else MAGISK=no; fi
fi
if [ $MAGISK = yes ]; then
    need unzip "Install unzip (needed to unpack the Magisk APK)."
    if [ -z "$MAGISK_APK" ]; then
        need curl "Install curl, or pass a Magisk APK with --magisk-apk FILE."
        info "Downloading the latest Magisk release from github.com/topjohnwu/Magisk"
        url=$(curl -fsSL "$MAGISK_RELEASES" | grep -o '"browser_download_url": *"[^"]*/Magisk-v[0-9.]*\.apk"' \
              | head -n 1 | sed 's/.*"\(https[^"]*\)"/\1/')
        [ -n "$url" ] || die "could not find the Magisk release (no internet?). Pass a downloaded APK with --magisk-apk"
        mkdir -p magisk
        MAGISK_APK="magisk/$(basename "$url")"
        curl -fsSL -o "$MAGISK_APK" "$url" || die "Magisk download failed"
    fi
    [ -s "$MAGISK_APK" ] || die "Magisk APK not found: $MAGISK_APK"
    need apksigner "Install apksigner (Ubuntu/Debian package 'apksigner'): it verifies the Magisk APK."
    apksigner verify "$MAGISK_APK" >/dev/null 2>&1 || die "the Magisk APK signature is invalid: $MAGISK_APK"
    cert=$(apksigner verify --print-certs "$MAGISK_APK" 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')
    nsig=$(apksigner verify --print-certs "$MAGISK_APK" 2>/dev/null | grep -c '^Signer #[0-9]* certificate SHA-256')
    [ "$nsig" = 1 ] && [ "$cert" = "$MAGISK_CERT_SHA256" ] || die "$MAGISK_APK is not signed by the Magisk developer. Use the official APK only"
    ok "Magisk APK verified: $(basename "$MAGISK_APK")"
fi

say "Summary"
info "Backup:  $BACKUP"
info "Data:    $( [ $WIPE = yes ] && echo "${R}ERASE EVERYTHING${N}" || echo keep )"
info "Magisk:  $MAGISK"
info "Flashes: dtbo, vbmeta, vbmeta_system, boot, init_boot, vendor_boot, system,"
info "         system_ext, product, vendor, vendor_dlkm (slot A). Firmware partitions"
info "         (preloader, lk, modem, nvram, persist, ...) are never touched."
if [ $WIPE = yes ]; then
    confirm_word ERASE "All apps, photos and accounts on the phone will be lost."
else
    ask_yn "Start?" y || die "cancelled by the user, nothing was changed on the phone"
fi

# --- 4. backup --------------------------------------------------------------
if [ "$BACKUP" != none ]; then
    serial=$(prop ro.serialno)
    BDIR="$WORKDIR/backups/$PRODUCT-$serial-$STAMP"
    mkdir -p "$BDIR"
    say "Backup to $BDIR"
    ad shell pm list packages -3 2>/dev/null | tr -d '\r' | sed 's/^package://' | sort > "$BDIR/apps.txt"
    info "Installed apps listed in apps.txt ($(wc -l < "$BDIR/apps.txt")). Apps and their data are not backed up."
    if true; then   # internal storage is part of both backup modes
        used=$(ad shell du -sk /sdcard/ 2>/dev/null | tr -d '\r' | awk '{print $1}')
        avail=$(df -Pk "$BDIR" | awk 'NR == 2 {print $4}')
        [ -n "$used" ] && [ "$used" -lt "$avail" ] || die "not enough free space for internal storage (${used:-?} KB needed)"
        info "Copying internal storage ($((${used:-0} / 1024)) MB)"
        ad pull -a /sdcard/ "$BDIR/internal-storage" >"$BDIR/.pull.log" 2>&1 &
        pid=$!
        while kill -0 $pid 2>/dev/null; do
            got=$(du -sk "$BDIR/internal-storage" 2>/dev/null | awk '{print $1}')
            progress "${got:-0}" "${used:-1}" "internal storage"
            sleep 1
        done
        wait $pid || { echo; cat "$BDIR/.pull.log"; die "copying internal storage failed"; }
        progress 1 1 "internal storage"; echo
        rm -f "$BDIR/.pull.log"
        ok "Internal storage copied"
    fi
    if [ "$BACKUP" = partitions ]; then
        info "Reading the partition list"
        mapfile -t parts < <(rsh 'cd /dev/block/by-name && for p in *; do echo "$p $(blockdev --getsize64 $(readlink -f $p))"; done')
        sel=() total=0
        for line in "${parts[@]}"; do
            n=${line% *}; s=${line##* }
            case "$n" in userdata|metadata|super) continue ;; esac
            [ -n "$s" ] && [ "$s" -gt 0 ] && [ "$s" -le 2147483648 ] || continue   # skips whole-disk nodes
            sel+=("$n $s"); total=$((total + s))
        done
        [ ${#sel[@]} -gt 0 ] || die "no partitions found"
        avail=$(df -Pk "$BDIR" | awk 'NR == 2 {print $4}')
        [ $((total / 1024)) -lt "$avail" ] || die "not enough free space for $((total / 1048576)) MB of partitions"
        info "${#sel[@]} partitions, $((total / 1048576)) MB (userdata and super are not included)"
        mkdir -p "$BDIR/partitions"
        # partitions mounted read-write change while Android runs: their hash may differ
        rwdev=" $(rsh 'for d in $(awk "\$4 ~ /^rw/ {print \$1}" /proc/mounts); do readlink -f $d; done' | tr '\n' ' ') "
        done_bytes=0 failed=() live=()
        for line in "${sel[@]}"; do
            n=${line% *}; s=${line##* }; out="$BDIR/partitions/$n.img"
            good=0
            for try in 1 2 3; do
                ad exec-out "su -c 'dd if=/dev/block/by-name/$n bs=4194304 2>/dev/null'" > "$out" &
                pid=$!
                while kill -0 $pid 2>/dev/null; do
                    cur=$(stat -c %s "$out" 2>/dev/null || echo 0)
                    progress $((done_bytes + cur)) "$total" "$n                    "
                    sleep 0.5
                done
                wait $pid
                h=$(sha256sum "$out" | cut -d' ' -f1)
                d=$(rsh "sha256sum /dev/block/by-name/$n" | cut -d' ' -f1)
                if [ "$(stat -c %s "$out")" = "$s" ] && [ "$h" = "$d" ]; then good=1; break; fi
            done
            done_bytes=$((done_bytes + s))
            if [ $good = 1 ]; then
                echo "$h  $n.img" >> "$BDIR/partitions/SHA256SUMS"
            elif [ "$(stat -c %s "$out")" = "$s" ] && \
                 case "$rwdev" in *" $(rsh "readlink -f /dev/block/by-name/$n") "*) true ;; *) false ;; esac; then
                live+=("$n")   # complete read of a partition in use; hash cannot match a moving target
                echo "$h  $n.img" >> "$BDIR/partitions/SHA256SUMS"
            else
                failed+=("$n")
            fi
        done
        progress "$total" "$total" "done                                   "; echo
        [ ${#failed[@]} = 0 ] || die "partitions not read correctly: ${failed[*]}. Nothing was flashed"
        ok "${#sel[@]} partitions saved; $(( ${#sel[@]} - ${#live[@]} )) verified against the phone"
        if [ ${#live[@]} -gt 0 ]; then
            warn "in use by Android while read (saved, cannot be verified): ${live[*]}"
            printf '%s\n' "${live[@]}" > "$BDIR/partitions/UNVERIFIED-live.txt"
        fi
    fi
    info "Keep this backup somewhere safe. It holds your IMEI and personal files: do not share it."
fi

# --- 5. bootloader ----------------------------------------------------------
say "Rebooting to the bootloader"
if [ $MODE = android ]; then ad reboot bootloader >/dev/null 2>&1 || die "could not reboot to the bootloader"; fi
for ((i = 0; i < 90; i++)); do fb_present && break; sleep 2; done
fb_present || die "the phone did not enter fastboot mode. Hold Power + Volume Down and run again"
if [ "$(getvar is-userspace)" = yes ]; then
    # An interrupted run may leave the phone in fastbootd. Every image is written
    # from the bootloader below and is safe to repeat, so just go back there.
    fbrun reboot bootloader
fi
wait_fastboot_mode no 120 || die "the bootloader did not answer"
[ -n "$SERIAL" ] || SERIAL=$(getvar serialno)

sku=$(getvar sku); slot=$(getvar current-slot); state=$(getvar securestate); prod=$(getvar product)
bl=$(fb getvar version-bootloader 2>&1 | tr -d '\r' | sed -n 's/^(bootloader) version-bootloader\(\[[0-9]*\]\)\{0,1\}: *//p' | tr -d '\n')
[ "$sku" = "$SKU" ] || die "not an $SKU (bootloader reports '$sku')"
[ "$prod" = "$PRODUCT" ] || die "not a $PRODUCT (bootloader reports '$prod')"
case "$state" in flashing_unlocked|unlocked) ;; *) die "the bootloader is LOCKED ('$state'). Unlock it first; this script cannot";; esac
[ "$slot" = a ] || die "the phone is on slot '$slot'; this script supports slot A only"
case "$bl" in *"$FIRMWARE"*) ;; *) die "bootloader is not from stock firmware $FIRMWARE ('$bl')";; esac
ok "Bootloader unlocked, slot A, firmware $FIRMWARE"

# --- 6. flashing (critical) -------------------------------------------------
CRITICAL=1
trap '' INT TERM HUP PIPE   # ignored by this script and by fastboot: an interrupted write is the real danger
date > "$MARKER"
cat <<EOF

${R}${B}  DO NOT DISCONNECT THE PHONE, DO NOT PRESS ITS BUTTONS, DO NOT CLOSE THIS WINDOW
  until the script says it is safe. This takes about 5 minutes.
  Ctrl+C is ignored until then.${N}
EOF

say "Bootloader: dtbo, vbmeta, vbmeta_system"
fbrun flash dtbo_a dtbo.img
fbrun flash vbmeta_a vbmeta.img
fbrun flash vbmeta_system_a vbmeta_system.img

# Reload the bootloader so its preflash check reads the vbmeta just written; it
# then accepts this build's boot images, whose hashes match that vbmeta.
say "Reloading the bootloader"
fbrun reboot bootloader
wait_fastboot_mode no 180 || die "the bootloader did not answer after reloading"
[ "$(getvar current-slot)" = a ] || die "the bootloader left slot A"

say "Bootloader: boot, init_boot, vendor_boot"
for p in $BOOT_IMAGES; do fbrun flash "${p}_a" "$p.img"; done

say "Switching to fastbootd"
fbrun reboot fastboot
wait_fastboot_mode yes 180 || die "fastbootd did not start"
[ "$(getvar current-slot)" = a ] || die "fastbootd is not on slot A"

say "fastbootd: system partitions"
fbrun wipe-super super_empty.img
for p in $LOGICAL; do
    info "$p ($(( $(stat -c %s "$p.img") / 1048576 )) MB)"
    fbrun flash "${p}_a" "$p.img"
done

if [ $WIPE = yes ]; then
    say "fastbootd: erasing data"
    fbrun erase userdata
    fbrun erase metadata
fi

say "Starting Android"
rm -f "$MARKER"
fbrun reboot
CRITICAL=0
trap - INT TERM HUP PIPE
ok "Flashing finished. It is safe to touch the phone again; keep it connected."
if [ $WIPE = yes ]; then
    info "The first start prepares and encrypts the storage: about 5 minutes on the"
    info "Motorola logo and the boot animation. This is normal."
fi
info "Waiting for Android to start..."
wait_android 900; rc=$?
if [ $rc = 2 ]; then die "the phone returned to fastboot mode instead of starting Android. Run the script again with data erase"; fi
if [ $rc != 0 ]; then
    if [ $MAGISK = yes ]; then
        die "Android did not answer over USB within 15 minutes. If the phone shows the setup screen, enable USB debugging, then run: ./flash-vegas26.sh --keep-data --magisk"
    fi
    warn "No answer over USB (USB debugging may be off). If the phone shows the setup screen, everything is fine."
    exit 0
fi
ok "Android started ($(prop ro.product.name), build $(prop ro.build.version.incremental))"

# --- 7. Magisk --------------------------------------------------------------
if [ $MAGISK = yes ]; then
    say "Installing Magisk"
    ad install -r "$MAGISK_APK" >/dev/null 2>&1 || die "installing the Magisk app failed"
    ok "Magisk app installed"
    tmp=$(mktemp -d) || die "mktemp failed"
    unzip -q -o "$MAGISK_APK" 'assets/boot_patch.sh' 'assets/util_functions.sh' 'lib/arm64-v8a/*' -d "$tmp" || die "unpacking the Magisk APK failed"
    mkdir -p "$tmp/push"
    cp "$tmp/assets/boot_patch.sh" "$tmp/assets/util_functions.sh" "$tmp/push/"
    for l in magiskboot magisk magiskinit init-ld busybox magiskpolicy; do
        cp "$tmp/lib/arm64-v8a/lib$l.so" "$tmp/push/$l" || die "the Magisk APK lacks lib$l.so"
    done
    cp init_boot.img "$tmp/push/init_boot.img"
    dev=/data/local/tmp/magisk-patch
    ad shell rm -rf "$dev" >/dev/null 2>&1
    ad push "$tmp/push" "$dev" >/dev/null || die "copying Magisk to the phone failed"
    info "Patching init_boot on the phone (official Magisk boot_patch.sh)"
    ad shell "cd $dev && chmod 755 * && KEEPVERITY=true KEEPFORCEENCRYPT=true PATCHVBMETAFLAG=false RECOVERYMODE=false ./busybox sh boot_patch.sh $dev/init_boot.img" \
        > "$tmp/patch.log" 2>&1 || { cat "$tmp/patch.log"; die "Magisk patching failed"; }
    mkdir -p magisk
    ad pull "$dev/new-boot.img" "magisk/init_boot-magisk.img" >/dev/null 2>&1 || die "could not copy the patched init_boot"
    ad shell rm -rf "$dev" >/dev/null 2>&1
    grep -q 'Repack to boot image' "$tmp/patch.log" || { cat "$tmp/patch.log"; die "Magisk did not produce a patched image"; }
    rm -rf "$tmp"
    [ "$(stat -c %s magisk/init_boot-magisk.img)" = "$(stat -c %s init_boot.img)" ] || die "the patched init_boot has a wrong size"
    cmp -s magisk/init_boot-magisk.img init_boot.img && die "the patched init_boot is identical to the original"
    ok "init_boot patched: magisk/init_boot-magisk.img"

    say "Flashing the patched init_boot from fastbootd"
    ad reboot fastboot >/dev/null 2>&1 || die "could not reboot to fastbootd"
    wait_fastboot_mode yes 180 || die "fastbootd did not start"
    [ "$(getvar current-slot)" = a ] || die "fastbootd is not on slot A"
    CRITICAL=1
    trap '' INT TERM HUP PIPE
    printf '\n%s%s  DO NOT DISCONNECT THE PHONE (a few seconds).%s\n' "$R" "$B" "$N"
    fbrun flash init_boot_a magisk/init_boot-magisk.img
    fbrun reboot
    CRITICAL=0
    trap - INT TERM HUP PIPE
    ok "Safe to touch the phone again."
    info "Waiting for Android to start..."
    wait_android 600; rc=$?
    if [ $rc = 2 ]; then
        die "the phone returned to fastboot mode. Remove Magisk: in fastbootd run 'fastboot flash init_boot_a init_boot.img'"
    fi
    [ $rc = 0 ] || die "Android did not start within 10 minutes after rooting"
    if [ -n "$(ad shell pidof magiskd 2>/dev/null | tr -d '\r')" ]; then
        ok "Magisk is running"
    else
        die "Magisk is not running after the reboot"
    fi
    cat <<EOF

   Last step, on the phone: open the Magisk app once. It finishes its setup and
   reboots the phone by itself. Root requests then appear as pop-ups.
EOF
fi

say "Done"
ok "PixelOS is installed$( [ $MAGISK = yes ] && echo ' with Magisk' )."
[ "$BACKUP" != none ] && info "Backup: $BDIR"
info "Log: $LOG"
