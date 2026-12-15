#!/system/bin/sh
# usb-drive.sh: expose a disk image to the USB host as a mass storage drive.
#
#   usb-drive.sh on <image> [ro] [cdrom]   share <image> (adb stays up)
#   usb-drive.sh off                       eject and restore the normal USB mode
#   usb-drive.sh status                    show what is shared
#
# Needs root. The framework has no mass storage function, so this switches the
# gadget through the vendor init.qcom.usb.rc composition sys.usb.config=
# mass_storage,adb and puts the normal functions back with 'svc usb' on 'off'.
# Use an image under /data (for example /data/local/tmp or /data/media/0), not
# the /sdcard FUSE view, and do not mount the same image on the phone meanwhile.

G=${USB_GADGET:-/config/usb_gadget/g1}
F=$G/functions/mass_storage.0
L=$F/lun.0
STATE=${USB_DRIVE_STATE:-/data/local/tmp/usb-drive.state}

die() { echo "usb-drive: $*" >&2; exit 1; }
note() { echo "usb-drive: $*"; }

need_root() {
	[ "$(id -u)" = "0" ] || die "run as root (su -c $0 ...)"
	[ -d "$L" ] || die "$L not found (no configfs mass storage function)"
}

# wait_state VALUE SECONDS: wait until sys.usb.state is VALUE
wait_state() {
	n=0
	while [ "$n" -lt "$2" ]; do
		[ "$(getprop sys.usb.state)" = "$1" ] && return 0
		sleep 1
		n=$((n + 1))
	done
	return 1
}

eject() {
	echo "" > "$L/file" 2>/dev/null || true
	[ -z "$(cat "$L/file" 2>/dev/null)" ] || die "could not eject $(cat "$L/file") (host still using it?)"
}

functions_now() {
	# 'svc usb getFunctions' lists the framework functions (adb is separate)
	svc usb getFunctions 2>/dev/null | tr -d '\r' | tr ',' '\n' | grep -v -e '^adb$' -e '^$' | tr '\n' ',' | sed 's/,$//'
}

cmd_on() {
	img="$1"
	shift
	[ -n "$img" ] || die "usage: $0 on <image> [ro] [cdrom]"
	[ -f "$img" ] || die "$img: no such file"
	ro=0
	cdrom=0
	for opt in "$@"; do
		case "$opt" in
		ro) ro=1 ;;
		cdrom) cdrom=1; ro=1 ;;
		*) die "unknown option: $opt" ;;
		esac
	done

	cfg="$(getprop sys.usb.config)"
	case "$cfg" in
	mass_storage*) ;;	# already on: keep the state saved the first time
	*) { echo "config=$cfg"; echo "functions=$(functions_now)"; } > "$STATE" ;;
	esac

	eject
	# ro and cdrom can only change while no file is attached
	echo "$ro" > "$L/ro" || die "cannot set ro"
	echo "$cdrom" > "$L/cdrom" || die "cannot set cdrom"
	echo 1 > "$L/removable" 2>/dev/null
	echo "$img" > "$L/file" || die "cannot attach $img"

	case "$cfg" in
	*adb*|"") want=mass_storage,adb ;;
	*) want=mass_storage ;;
	esac
	if [ "$cfg" != "$want" ]; then
		setprop sys.usb.config "$want"
		wait_state "$want" 10 || die "gadget did not switch to $want (sys.usb.state=$(getprop sys.usb.state)); run '$0 off'"
	fi
	note "sharing $img (ro=$ro cdrom=$cdrom) as $want"
	note "if the drive goes away after a replug or a USB mode change, run 'on' again"
}

cmd_off() {
	eject
	cfg=adb
	funcs=
	if [ -f "$STATE" ]; then
		cfg="$(sed -n 's/^config=//p' "$STATE")"
		funcs="$(sed -n 's/^functions=//p' "$STATE")"
	fi
	[ -n "$cfg" ] || cfg=adb
	case "$(getprop sys.usb.config)" in
	mass_storage*)
		setprop sys.usb.config "$cfg"
		wait_state "$cfg" 10 || note "sys.usb.state is $(getprop sys.usb.state), expected $cfg"
		;;
	esac
	# let the framework and the gadget HAL put the normal functions back
	case "$funcs" in
	""|none) svc usb setFunctions >/dev/null 2>&1 ;;
	*) svc usb setFunctions "$funcs" >/dev/null 2>&1 ;;
	esac
	rm -f "$STATE"
	note "ejected; USB back to config=$cfg functions=${funcs:-default}"
}

cmd_status() {
	echo "sys.usb.config=$(getprop sys.usb.config) sys.usb.state=$(getprop sys.usb.state)"
	echo "UDC=$(cat $G/UDC 2>/dev/null)"
	echo "file=$(cat $L/file 2>/dev/null) ro=$(cat $L/ro 2>/dev/null) cdrom=$(cat $L/cdrom 2>/dev/null) removable=$(cat $L/removable 2>/dev/null)"
	[ -f "$STATE" ] && echo "saved: $(tr '\n' ' ' < "$STATE")"
	return 0
}

case "$1" in
on) need_root; shift; cmd_on "$@" ;;
off) need_root; cmd_off ;;
status) need_root; cmd_status ;;
*) echo "usage: $0 on <image> [ro] [cdrom] | off | status" >&2; exit 2 ;;
esac
